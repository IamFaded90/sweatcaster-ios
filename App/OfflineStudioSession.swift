// Håndterer Offline Studios sessioner, lokal indlæsning og indstillinger.

import AVFAudio
import LocalAuthentication
import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension OfflineStudio {
    var keepsPrivateSession: Bool { privateSession && !imageOnly && !privateAutoClear }

    var privateRetentionHint: String {
        keepsPrivateSession
            ? "Lås op igen for at fortsætte med samtalen, kladder, scene, note og billeder på denne iPhone."
            : "Samtale, kladder, note, scene og billeder ryddes ved lukning. Dine modeller bliver på iPhone."
    }

    func restorePrivateContinuation() {
        guard keepsPrivateSession, loaded, sessionUnlocked else { return }
        do {
            guard let (snapshot, bytes) = try PrivateStudioArchive().load() else { return }
            privateImageIDs = snapshot.images
            privatePhotoIDs = snapshot.photos
            for (name, id) in snapshot.images {
                let url = privateImageFolder.appendingPathComponent(name)
                privateImages[url] = bytes[id]
                transientDetails[url] = snapshot.details[name]
            }
            for (turn, id) in snapshot.photos { sentChatPhotos[turn] = bytes[id] }
            turns = snapshot.turns
            privateReplyIssues = snapshot.issues
            prompt = snapshot.draft
            sessionNote = snapshot.note
            sessionScene = snapshot.scene?.cleaned
            imagePrompt = snapshot.imageDraft
            negativeImagePrompt = snapshot.negative
            sessionPreferences.idleMinutes = min(15, max(1, snapshot.idleMinutes))
            if let model = installedPrivateTextModel(snapshot.model) { sessionPreferences.textModel = model }
            if let image = FadedModelRegistry.chatImage(preferred: snapshot.imageModel), image.id == snapshot.imageModel {
                sessionPreferences.imageModel = image.id
            }
            // Running jobs and permission to send photos to a PC never resume.
            rebuildGalleryCache()
            resetIdleTimer()
        } catch {
            privateArchiveBlocked = true
            privateArchiveIssue = "Den gemte kopi kunne ikke åbnes. Den er bevaret. Luk og prøv igen, eller vælg Ryd session for at slette den."
        }
    }

    @discardableResult
    func savePrivateContinuation(enabling: Bool = false) -> Bool {
        guard privateSession, !imageOnly, loaded, sessionUnlocked, enabling || keepsPrivateSession else { return true }
        guard !privateArchiveBlocked else { return false }
        let completedTurns = turns.filter { $0.id != chatImageTurn }
        var snapshot = PrivateStudioArchive.Snapshot(turns: completedTurns, issues: privateReplyIssues,
            draft: prompt, note: sessionNote, scene: sessionScene?.cleaned, imageDraft: imagePrompt,
            negative: negativeImagePrompt, model: sessionPreferences.textModel,
            imageModel: sessionPreferences.imageModel, idleMinutes: sessionPreferences.idleMinutes)
        if let id = chatWorkID { snapshot.issues[id] = "Svaret blev afbrudt. Send beskeden igen, hvis du vil prøve på ny." }
        var bytes = [UUID: Data]()
        for (file, data) in privateImages {
            let name = file.lastPathComponent
            let id = privateImageIDs[name] ?? UUID()
            snapshot.images[name] = id
            snapshot.details[name] = transientDetails[file]
            bytes[id] = data
        }
        for turn in completedTurns {
            guard let data = sentChatPhotos[turn.id] else { continue }
            let id = privatePhotoIDs[turn.id] ?? UUID()
            snapshot.photos[turn.id] = id
            bytes[id] = data
        }
        do {
            try PrivateStudioArchive().save(snapshot, bytes: bytes)
            privateImageIDs = snapshot.images
            privatePhotoIDs = snapshot.photos
            privateArchiveIssue = nil
            return true
        } catch {
            privateArchiveIssue = "Ændringerne kunne ikke gemmes på iPhone. Kontrollér ledig plads og prøv igen."
            return false
        }
    }

    func schedulePrivateSave() {
        guard keepsPrivateSession, loaded, sessionUnlocked, !privateArchiveBlocked else { return }
        privateSaveRevision = UUID()
    }

    @discardableResult
    func discardPrivateContinuation() -> Bool {
        guard privateSession, !imageOnly else { return true }
        do { try PrivateStudioArchive().clear() }
        catch {
            privateArchiveIssue = "Den gemte kopi kunne ikke slettes. Prøv igen, mens iPhone er låst op."
            return false
        }
        privateImageIDs = [:]
        privatePhotoIDs = [:]
        privateArchiveBlocked = false
        privateArchiveIssue = nil
        return true
    }

    var canShowStudio: Bool {
        guard sessionUnlocked, studioPhase == .active else { return false }
        return !privateSession || !sessionExpired
    }

    var privateChatReadinessTitle: String {
        if privateModelDownload != nil && !textReady { return "Henter lokal model" }
        if chatWorkID != nil { return loadingModel ? "Klargør modellen" : "Lokal AI arbejder" }
        if !textReady { return "Vælg en lokal model" }
        if LocalCompute.isRunning { return "iPhone arbejder allerede" }
        if !privateChatFitsMemory { return "Begrænset ledig RAM" }
        return "Klar på iPhone"
    }

    var privateChatReadinessDetail: String? {
        guard textReady, task == nil, !LocalCompute.isRunning, !privateChatFitsMemory else { return nil }
        return "Vælg en mindre model, hvis svaret har svært ved at starte."
    }

    private var privateChatFitsMemory: Bool {
        LocalComputeQueue.fits(requiredMiB: PhoneModels.minimumMemory(for: effectiveTextModel), availableBytes: LocalCompute.headroom)
    }

    func stopPrivateChatReply() {
        if privateSession { stopStudioSpeech() }
        guard chatWorkID != nil else { return }
        task?.cancel()
        status = "Stopper svaret…"
    }

    func copyStudioReply(_ text: String) {
        guard canShowStudio else { return }
        if privateSession {
            UIPasteboard.general.setItems([[UTType.plainText.identifier: text]],
                options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)])
        } else {
            UIPasteboard.general.string = text
        }
    }

    func resetIdleTimer(extendPrivacy: Bool = true) {
        idleAsleep = false
        idleRevision = UUID()
        guard extendPrivacy, privateSession, loaded, sessionUnlocked, studioPhase == .active else { return }
        guard !sessionExpired else { wipeExpiredPrivateSession(); return }
        privateDeadline = ContinuousClock.now.advanced(by: .seconds(Int(sessionPreferences.idleMinutes * 60)))
    }

    func awaitPrivateExpiry() async {
        guard let deadline = privateDeadline else { return }
        do { try await ContinuousClock().sleep(until: deadline) } catch { return }
        guard privateSession, loaded, sessionUnlocked, deadline == privateDeadline else { return }
        wipeExpiredPrivateSession()
    }

    func sleepStudioWhenIdle() async {
        guard sessionUnlocked, studioPhase == .active, task == nil else { return }
        let setting = privateSession ? sessionPreferences.modelTimeoutMinutes : autoSleepMinutes
        let minutes = min(30, max(1, Int(setting)))
        do { try await Task.sleep(for: .seconds(minutes * 60)) } catch { return }
        guard sessionUnlocked, studioPhase == .active, task == nil else { return }
        stopStudioSpeech()
        idleAsleep = true
    }

    func handleStudioPhase(_ phase: ScenePhase) {
        if phase != .active {
            if keepsPrivateSession { savePrivateContinuation() }
            if lumiQuickSpeech { lumiQuickSpeech = false; stopStudioSpeech() }
            lumiReplyTiming = nil
            conversationSearch.close()
        }
        if phase == .background {
            if authenticating {
                studioAuthentication?.invalidate()
                studioAuthentication = nil
                authenticating = false
            }
            dictation.stop()
            stopStudioSpeech()
            if privateSession, loaded, sessionUnlocked {
                stopPrivateChatReply()
                let backgroundLimit = ContinuousClock.now.advanced(by: .seconds(300))
                privateDeadline = min(privateDeadline ?? backgroundLimit, backgroundLimit)
            }
        } else if phase == .active && privateSession {
            if sessionExpired { wipeExpiredPrivateSession(); return }
            if privateDeadline == nil { resetIdleTimer(); return }
        }
        resetIdleTimer(extendPrivacy: false)
    }

    private func wipeExpiredPrivateSession(discard: Bool = false) {
        if discard && !discardPrivateContinuation() { return }
        stopStudioImageQueue()
        importPromptFile = false
        importChatText = false
        showPromptEditor = false
        showSessionNote = false
        studioShareSheet = nil
        closeChatSession(save: !discard)
        sessionUnlocked = false
        status = privateArchiveIssue ?? (keepsPrivateSession && !discard ? "Privat studie er låst." : "Privat session er ryddet.")
    }

    func clearStudioContent(includingModels: Bool) {
        // A private session can never delete the shared model libraries,
        // even if an old confirmation state is present.
        if privateSession || !includingModels {
            panicDeletesDownloads = false
            wipeExpiredPrivateSession(discard: true)
            return
        }
        guard !imageOnly else { return }
        guard task == nil, !LocalCompute.isRunning, !DolphinPhoneRuntime.isInstalling else {
            status = "Vent til den lokale opgave er færdig, før du rydder studiet."
            return
        }
        LocalCompute.suspend()
        defer { LocalCompute.resume() }
        PhoneModelDownloads.shared.cancel()
        StudioImageDownloads.shared.cancel()
        GGUFModelDownloads.shared.cancel()
        closeChatSession()
        loraPreviewSelection = nil
        removeTemporaryStudioImages()
        var finished = true
        do { try MigratedAppData.shared.clearRegularStudio() }
        catch { AppDiagnostics.record(error); finished = false }

        let previews = URL.applicationSupportDirectory.appending(path: "StudioLoRAPreviews", directoryHint: .isDirectory)
        for directory in [historyFolder, previews, PhoneModels.importedFolder, PhoneModels.downloadedRoot,
                          DolphinPhoneRuntime.storageRoot, GGUFPhoneModel.root] {
            do { try FileManager.default.removeItem(at: directory) }
            catch let error where LocalFileStore.isMissing(error) { continue }
            catch { AppDiagnostics.record(error); finished = false }
        }
        GGUFModelDownloads.shared.notifyCatalogChange()
        promptHistoryData = Data()
        imageFavoritesData = Data()
        loraLabelsData = Data()
        loraName = ""
        useLoRA = false
        textModel = "apple"
        resetPublicGallery()
        imageURL = nil
        batchImageURLs = []
        currentImageResults.removeAll()
        studioShareSheet = nil
        sessionUnlocked = false
        status = finished ? "Studiets samtaler, billeder og downloadede modeller er slettet."
            : "Oprydningen blev ikke færdig. Lås op igen for at prøve på ny."
    }

    func activateChatIfNeeded() {
        guard sessionUnlocked, !loaded else { return }
        loaded = true
        if privateSession { AssistantContextStore.shared.clear(); configureSessionPreferences() }
        else if !imageOnly { enabled = true }
        UIDevice.current.isBatteryMonitoringEnabled = true
        privateBatteryLevel = UIDevice.current.batteryLevel
        guard !imageOnly else { return }
        if !ephemeralOnly, let id = pendingBotID, privateBots.contains(where: { $0.id == id }) { privateBotID = id.uuidString }
        pendingBotID = nil
        loadPrivateConversation()
        restorePrivateContinuation()
        if !ephemeralOnly, privateBotID.isEmpty { privateBotID = privateBots.first?.id.uuidString ?? "" }
    }

    private func configureSessionPreferences() {
        var preferences = StudioSessionPreferences()
        preferences.textModel = privateDefaultTextModel
        preferences.imageModel = FadedModelRegistry.chatImage(preferred: savedImageModel)?.id ?? savedImageModel
        sessionPreferences = preferences
        privateDeadline = nil
        resetIdleTimer()
    }

    var privateDefaultTextModel: String {
        if let bot = configuredPrivateBot,
           let preference = installedPrivateTextModel(UserDefaults.standard.string(forKey: PhoneModels.agentModelKey(bot.id))) {
            return preference
        }
        if DolphinPhoneRuntime.isInstalled { return DolphinPhoneRuntime.modelID }
        if let configured = installedPrivateTextModel(textModel) { return configured }
        return PhoneModels.textOptions.first { installedPrivateTextModel($0.id) != nil }?.id ?? DolphinPhoneRuntime.modelID
    }

    private func installedPrivateTextModel(_ selection: String?) -> String? {
        guard let selection else { return nil }
        let model = PhoneModels.selectionID(for: selection)
        return model != "apple" && PhoneModels.isReady(model) ? model : nil
    }

    private func loadPrivateConversation() {
        guard !privateSession, !imageOnly else { return }
        turns = MigratedAppData.shared.regularStudioTurns()
        prompt = MigratedAppData.shared.regularStudioDraft()
    }

    func savePrivateConversation() {
        if keepsPrivateSession { savePrivateContinuation(); return }
        guard !privateSession, !imageOnly, loaded else { return }
        do { try MigratedAppData.shared.saveRegularStudioTurns(turns) }
        catch { AppDiagnostics.record(error); status = "Samtalen kunne ikke gemmes." }
    }

    func newPrivateConversation() {
        guard task == nil, !privateArchiveBlocked else { return }
        if privateSession && !discardPrivateContinuation() { return }
        privateTextPC = nil
        lumiReplyTiming = nil
        conversationSearch.close()
        privateScrollState = ChatFollowState(); privateSearchJump = nil
        stopStudioSpeech()
        imageComparisonSource = nil
        if privateSession {
            removeTemporaryStudioImages()
            imagePrompt = ""
            homeReferenceItem = nil; loadingHomeReference = false; importReferenceFile = false
            customStyleName = ""; customStyleAddition = ""; builderMotif = ""; builderLight = ""; builderAngle = ""
            sentChatPhotos.removeAll()
            imageRevision = nil
            attachedChatPhoto = nil
            secondChatPhoto = nil
            loadingSecondChatPhoto = false
            secondBaseImage = nil
            sessionNote = ""
            sessionScene = nil
            showRoleplayEditor = false
            turns = []
            privateReplyIssues.removeAll()
        } else {
            let remaining = turns.filter { !belongsToCurrentBot($0) }
            turns = remaining
            savePrivateConversation()
            do { try MigratedAppData.shared.clearRegularStudioDraft() }
            catch { AppDiagnostics.record(error) }
        }
        prompt = ""; answer = ""; status = ""
    }

    var hasConversationToClear: Bool {
        !currentBotTurns.isEmpty || !prompt.isEmpty || attachedChatPhoto != nil || imageRevision != nil
            || (privateSession && (!history.isEmpty || !sessionNote.isEmpty || sessionScene != nil
                || !imagePrompt.isEmpty || !negativeImagePrompt.isEmpty || privateArchiveBlocked))
    }

    func closeChatSession(save: Bool = true) {
        privateTextPC = nil
        choosingPrivatePC = false
        cancelChatImage()
        if save && keepsPrivateSession { savePrivateContinuation() }
        lumiQuickSpeech = false
        privateTextPC = nil
        lumiReplyTiming = nil
        conversationSearch.close()
        showStudioSettings = false; confirmNewConversation = false
        privateScrollTask?.cancel(); privateScrollTask = nil; privateScrollID = nil
        privateScrollState = ChatFollowState(); privateSearchJump = nil
        if !privateSession { StudioGalleryThumbnailCache.shared.clear() }
        imageComparisonSource = nil
        studioAuthentication?.invalidate()
        studioAuthentication = nil
        authenticating = false
        dictation.stop()
        stopStudioSpeech()
        task?.cancel()
        if chatWorkID != nil {
            chatWorkID = nil
            task = nil
        }
        let wasPrivate = privateSession && loaded
        if privateSession {
            showPrivateVideo = false
            privateVideoSource = nil
            privateVideoChatInput = nil
            sentChatPhotos.removeAll()
            imageRevision = nil
            attachedChatPhoto = nil
            secondChatPhoto = nil
            loadingSecondChatPhoto = false
            privateModelDownload?.cancel()
            privateModelProblem = nil
            removeTemporaryStudioImages()
            basePhoto = nil
            setReferenceImage(nil)
            privateDeadline = nil
            sessionPreferences = StudioSessionPreferences()
            privateImageIDs = [:]
            privatePhotoIDs = [:]
            privateArchiveBlocked = false
            sessionNote = ""
            sessionScene = nil
            showRoleplayEditor = false
        } else if loaded && !imageOnly {
            savePrivateConversation()
            do { try MigratedAppData.shared.saveRegularStudioDraft(prompt) }
            catch { AppDiagnostics.record(error) }
        }
        loaded = false
        turns = []
        privateReplyIssues.removeAll()
        prompt = ""
        imagePrompt = ""
        homeReferenceItem = nil; loadingHomeReference = false; importReferenceFile = false
        customStyleName = ""; customStyleAddition = ""; builderMotif = ""; builderLight = ""; builderAngle = ""
        negativeImagePrompt = ""
        answer = ""
        status = ""
        if ephemeralOnly { sessionUnlocked = false }
        if wasPrivate { onPrivateSessionEnded() }
    }

    func authenticate() {
        guard !imageOnly, !sessionUnlocked, !authenticating, studioPhase == .active else { return }
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            status = "Indstil en kode på din iPhone for at åbne studiet."
            return
        }
        authenticating = true
        studioAuthentication = context
        Task {
            defer {
                if studioAuthentication === context {
                    studioAuthentication = nil
                    authenticating = false
                }
            }
            do {
                let accepted = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                                localizedReason: "Lås FadedAI-studiet op")
                guard studioAuthentication === context else { return }
                sessionUnlocked = accepted
                if !privateSession { enabled = accepted }
                status = accepted ? "" : "Studiet er låst."
            } catch {
                AppDiagnostics.record(error)
                if studioAuthentication === context { status = "Studiet er låst. Prøv igen." }
            }
        }
    }

    func offlineSuccessHaptic() {
        if studioHaptics && studioPhase == .active {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    func run(_ message: String, work: @escaping @MainActor () async throws -> Void) {
        guard canShowStudio, studioEnabled, task == nil else { return }
        let sessionID = privateSession ? temporaryImagesID : nil
        status = message
        task = Task {
            defer { task = nil }
            do { try await work() }
            catch {
                AppDiagnostics.record(error)
                if sessionID.map(isCurrentPrivateSession) == false { return }
                switch error {
                case is CancellationError:
                    status = "Stoppet."
                case LocalComputeError.busy:
                    status = "Telefonen kører allerede en lokal AI-opgave. Prøv igen om lidt."
                case LocalComputeError.lowMemory:
                    status = "Telefonen har for lidt ledig hukommelse til denne model lige nu."
                case let V2Failure.http(statusCode, _, _) where statusCode == 503:
                    status = "PC’en har travlt eller skifter model. Prøv igen om lidt."
                default:
                    status = privateSession ? "Billedet kunne ikke laves. Tjek pladsen og den lokale model."
                                             : "Billedet kunne ikke laves. Tjek plads på telefonen og forbindelsen til PC’en."
                }
            }
        }
    }
}

extension OfflineStudio {
    var privateSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Kun for voksne. Den valgte lokale models egne begrænsninger gælder stadig.")
                .font(.caption).foregroundStyle(.secondary)
            if !privateBots.isEmpty {
                Picker("Samtalepartner", selection: $privateBotID) {
                    ForEach(privateBots) { bot in Text(bot.name).tag(bot.id.uuidString) }
                }
            }
            Button { showBotBuilder = true } label: {
                LumiStudioTile(title: "Opret eller redigér botprofil", symbol: "person.crop.circle.badge.plus",
                               picture: MuseTool.garden.artwork, height: 92)
            }.buttonStyle(MusePress())
            Button("Lokale modeller", systemImage: "cpu") { showModels = true }.frame(minHeight: 44).disabled(task != nil)
            Text(textReady ? "Tekstmodellen er klar." : "Vælg en downloadet Core ML-model til privat chat.")
                .font(.caption)
            Text("Stil i svarene").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: studioTypeSize.isAccessibilitySize ? 220 : 124))]) {
                replyStyleTile("bot", "Bottens egen", .office)
                replyStyleTile("calm", "Kort og rolig", .lofi)
                replyStyleTile("creative", "Kreativ og legende", .pop)
                replyStyleTile("direct", "Direkte og konkret", .feather)
            }.disabled(task != nil)
            ColorPicker("Chatbaggrund", selection: Binding(get: { chatBackdrop }, set: { setChatBackdrop($0) }),
                        supportsOpacity: false)
            if !backdropData.isEmpty {
                Button("Brug standardbaggrund") { backdropData = Data() }.frame(minHeight: 44)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Aflast studiet efter \(Int(autoSleepMinutes)) min uden aktivitet")
                Slider(value: $autoSleepMinutes, in: 1...30, step: 1)
                    .accessibilityLabel("Minutter til studiets dvale")
                    .onChange(of: autoSleepMinutes) { _, value in
                        if studioHaptics && (value == 1 || value == 30) { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
                    }
                Text("Modeller frigives efter hver opgave. Dvale skjuler også forhåndsvisningen og stopper oplæsning.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !privateSession {
                ShareLink(item: privateConversationText) {
                    Label("Eksportér samtale", systemImage: "square.and.arrow.up")
                        .frame(minHeight: 44)
                }.disabled(currentBotTurns.isEmpty)
            }
            Text(textReady && imageReady ? "Klar på iPhone · Chat og billeder"
                 : textReady ? "Klar på iPhone · Chat"
                 : imageReady ? "Klar på iPhone · Billeder" : "Lokale modeller mangler")
                .font(.caption.bold())
        }
    }

    var sessionChatSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Lokal chatmodel", selection: $sessionPreferences.textModel) {
                Text(DolphinPhoneRuntime.modelName).tag(DolphinPhoneRuntime.modelID)
                ForEach(PhoneModels.textOptions.filter { $0.id != "apple" && $0.id != DolphinPhoneRuntime.modelID && PhoneModels.isReady($0.id) }) { model in
                    Text(model.name).tag(model.id)
                }
            }
            .disabled(task != nil || privateModelDownload != nil)
            .onChange(of: sessionPreferences.textModel) { _, model in
                textContextLimit = contextWindow(for: model)
            }
            Button("Hent flere lokale modeller", systemImage: "arrow.down.circle") { showModels = true }
                .frame(minHeight: 44).disabled(task != nil)
            Text("Den private tekstchat kører på iPhone.")
                .font(.caption).foregroundStyle(palette.secondary)
            privateTextModelSetup
            Link("Built with Llama · Model og licens", destination: DolphinPhoneRuntime.modelCardURL)
                .font(.footnote).frame(minHeight: 44, alignment: .leading)
            if usesLumiReplyLanguage {
                Picker("Svar på", selection: $lumiReplyLanguage) {
                    Text("Dansk").tag("da-DK")
                    Text("Engelsk (USA)").tag("en-US")
                }
            }
            ColorPicker("Chatbaggrund", selection: Binding(get: { chatBackdrop }, set: { setChatBackdrop($0) }),
                        supportsOpacity: false)
            if !sessionPreferences.backdrop.isEmpty {
                Button("Brug standardbaggrund") { sessionPreferences.backdrop = Data() }.frame(minHeight: 44)
            }
            Stepper("\(keepsPrivateSession ? "Lås" : "Ryd") efter \(Int(sessionPreferences.idleMinutes)) min uden aktivitet", value: $sessionPreferences.idleMinutes,
                    in: 1...15, step: 1)
            VStack(alignment: .leading, spacing: 4) {
                Text("Modeldvale efter \(Int(sessionPreferences.modelTimeoutMinutes)) min")
                Slider(value: $sessionPreferences.modelTimeoutMinutes, in: 1...15, step: 1)
                    .accessibilityLabel("Minutter til studiets dvale")
                    .onChange(of: sessionPreferences.modelTimeoutMinutes) { _, value in
                        if studioHaptics && (value == 1 || value == 15) {
                            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                        }
                    }
            }
            Text("Modeller frigives efter hver opgave. Dvale stopper oplæsning og skjuler forhåndsvisningen.")
                .font(.caption).foregroundStyle(palette.secondary)
        }
    }

    var privateTextModelSetup: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            Label(DolphinPhoneRuntime.modelName, systemImage: "iphone")
                .font(.caption.weight(.semibold)).foregroundStyle(palette.secondary)
            if privateModelDownload != nil {
                ProgressView(value: privateModelProgress) {
                    Text(privateModelProgress < 0.97 ? "Henter modellen…" : "Gør modellen klar på iPhone…")
                }
                Button("Stop hentning", role: .cancel) { privateModelDownload?.cancel() }.frame(minHeight: 44)
            } else if !DolphinPhoneRuntime.isInstalled {
                FadedDetailText(privateModelProblem ?? "Hent modellen én gang med internet. Derefter kan du chatte offline.")
                FadedSecondaryButton(privateModelProblem == nil ? "Hent Dolphin · ca. 1,8 GB" : "Prøv at hente igen",
                                     icon: "arrow.down.circle", action: downloadPrivateTextModel)
            } else {
                FadedDetailText("Klar til lokal chat.")
            }
            if privateModelDownload == nil, DolphinPhoneRuntime.hasLocalFiles {
                FadedSecondaryButton("Slet Dolphin fra telefonen", icon: "trash", role: .destructive) {
                    confirmPrivateModelRemoval = true
                }.disabled(task != nil)
            }
        }
        .confirmationDialog("Slet Dolphin?", isPresented: $confirmPrivateModelRemoval) {
            Button("Slet modellen", role: .destructive) {
                do {
                    try DolphinPhoneRuntime.removeLocalFiles()
                    privateModelProblem = nil
                    privateModelProgress = 0
                    status = "Dolphin er slettet fra telefonen."
                } catch LocalComputeError.busy {
                    status = "Vent til den lokale opgave eller hentning er færdig."
                } catch {
                    AppDiagnostics.record(error)
                    status = "Dolphin kunne ikke slettes."
                }
            }
        } message: {
            Text("Lokale modelfiler fjernes fra telefonen.")
        }
    }

    private func downloadPrivateTextModel() {
        guard privateSession, sessionUnlocked, privateModelDownload == nil, !DolphinPhoneRuntime.isInstalled else { return }
        guard PhoneModels.hasDownloadSpace(bytes: DolphinPhoneRuntime.minimumFreeBytes) else {
            privateModelProblem = "Frigør mindst 5 GB på iPhone, og prøv at hente Dolphin igen."
            return
        }
        promptFocused = false
        privateModelProblem = nil
        privateModelProgress = 0
        resetIdleTimer()
        privateModelDownload = Task { @MainActor in
            defer { privateModelDownload = nil }
            do {
                try await DolphinPhoneRuntime.install { value in
                    guard sessionUnlocked, !Task.isCancelled, value > privateModelProgress else { return }
                    guard value - privateModelProgress >= 0.01 || value >= 0.97 else { return }
                    privateModelProgress = value
                    resetIdleTimer()
                }
            } catch is CancellationError {
                return
            } catch PhoneModelError.downloadBusy {
                privateModelProblem = "Telefonen afslutter en anden hentning. Prøv igen om lidt."
            } catch {
                guard !Task.isCancelled else { return }
                AppDiagnostics.record(error)
                privateModelProblem = "Dolphin kunne ikke hentes. Tjek internetforbindelsen og at der er mindst 5 GB ledig plads."
            }
        }
    }

    var chatBackdrop: Color {
        let data = privateSession ? sessionPreferences.backdrop : backdropData
        guard let components = try? JSONDecoder().decode([Double].self, from: data), components.count == 3 else { return .clear }
        return Color(red: components[0], green: components[1], blue: components[2])
    }

    private func setChatBackdrop(_ color: Color) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha),
              let data = try? JSONEncoder().encode([Double(red), Double(green), Double(blue)]) else { return }
        if privateSession { sessionPreferences.backdrop = data }
        else { backdropData = data }
    }

    private func replyStyleTile(_ id: String, _ title: String, _ tool: MuseTool) -> some View {
        Button { personalityPreset = id } label: {
            LumiStudioTile(title: title, symbol: "text.bubble", picture: tool.artwork, height: 100,
                           selected: personalityPreset == id)
        }.buttonStyle(MusePress())
    }

    private var previewVoiceName: String {
        switch studioVoiceChoice(for: studioSpeaker()) {
        case .pc(let voice): return voice.name + " · PC"
        case .phone(let id):
            let name = DownloadedAgentVoice.selected(id)?.name ??
                AgentVoiceSelection.resolve(identifier: id, language: studioSpeechLanguage)?.name
            return name.map { $0 + " · iPhone" } ?? "Vælg en tilgængelig stemme"
        }
    }

    var studioVoiceSettings: some View {
        let language = privateSession ? $sessionPreferences.voiceLanguage : $previewLanguage
        let danish = privateSession ? $sessionPreferences.danishVoice : $danishVoiceID
        let english = privateSession ? $sessionPreferences.englishVoice : $englishVoiceID
        let previewing = isStudioReading(.preview)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Oplæsningssprog").font(.headline)
            let layout = studioTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                ForEach(["da-DK", "en-US"], id: \.self) { code in
                    let chosen = language.wrappedValue == code
                    Button {
                        stopStudioSpeech()
                        language.wrappedValue = code
                    } label: {
                        Text(code == "da-DK" ? "Dansk" : "Engelsk (USA)")
                            .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(chosen ? palette.onIris : palette.text)
                            .background(chosen ? palette.iris : palette.raised, in: RoundedRectangle(cornerRadius: 13))
                    }.buttonStyle(MusePress()).accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            studioVoicePicker(language: language.wrappedValue,
                              saved: language.wrappedValue == "da-DK" ? danish : english)
            Button(action: previewStudioVoice) {
                LumiStudioTile(title: studioVoicePreviewTitle, symbol: studioVoicePreviewIcon,
                               picture: MuseTool.headphones.artwork, subtitle: previewVoiceName, height: 126,
                               selected: previewing)
            }
            .buttonStyle(MusePress()).disabled(!previewing && task != nil)
            if studioPCSpeech.loading, studioPCSlot == .preview { ProgressView("Gør stemmen klar…") }
            if let notice = studioPCSpeech.notice { FadedDetailText(notice) }
            if case .pc = studioVoiceChoice(for: studioSpeaker()), (privateSession ? privateImagePC : api) == nil {
                FadedDetailText("Forbind PC’en, eller vælg en stemme på iPhone.")
            }
        }
    }

    private var studioVoicePreviewTitle: String {
        if isStudioReading(.preview) { return "Stop stemmeprøve" }
        if case .pc(let voice) = studioVoiceChoice(for: studioSpeaker()) { return "Hør " + voice.name + " på PC" }
        return "Prøv stemmen"
    }
    private var studioVoicePreviewIcon: String { isStudioReading(.preview) ? "stop.circle" : "play.circle" }

    private func previewStudioVoice() {
        playStudioSpeech(text: nil, bot: studioSpeaker(), slot: .preview)
    }

    private func studioVoicePicker(language: String, saved: Binding<String>) -> some View {
        let available = studioVoiceOptions(language: language)
        let bot = studioSpeaker()
        return VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            Picker("Oplæsningsstemme", selection: saved) {
                Text(bot.map { "Brug stemmen fra " + $0.name } ?? "Automatisk").tag("")
                Text("Automatisk iPhone-stemme").tag("auto")
                DownloadedVoiceOptions(selection: saved.wrappedValue)
                if !saved.wrappedValue.isEmpty, saved.wrappedValue != "auto", DownloadedAgentVoice.selected(saved.wrappedValue) == nil,
                   !available.contains(where: { $0.identifier == saved.wrappedValue }) {
                    Text(AgentVoiceSelection.resolve(identifier: saved.wrappedValue, language: language)?.name ?? "Valgt stemme utilgængelig")
                        .tag(saved.wrappedValue)
                }
                ForEach(available, id: \.identifier) { voice in
                    Text(LocalSpeechVoice.label(voice)).tag(voice.identifier)
                }
            }
            .onChange(of: saved.wrappedValue) { stopStudioSpeech() }
            if case .pc(let voice) = studioVoiceChoice(for: bot) {
                FadedDetailText("Når du trykker Læs med " + voice.name + " på PC, sendes svarets tekst til din parrede PC.")
            }
            if !available.contains(where: { $0.quality != .default }) {
                DisclosureGroup("Hent flere stemmer") { FadedDetailText(LocalSpeechVoice.downloadHint) }
            }
        }
    }

    private func studioVoiceOptions(language: String) -> [AVSpeechSynthesisVoice] {
        let base = language.split(separator: "-").first
        return LocalSpeechVoice.options(language: language, includePersonalVoices: true)
            .filter { $0.language.split(separator: "-").first == base }
    }

    func studioEditorButton(forImage: Bool) -> some View {
        Button {
            editingImagePrompt = forImage
            showPromptEditor = true
        } label: {
            Image(systemName: "square.and.pencil").frame(width: 44, height: 44)
        }.accessibilityLabel("Åbn prompteditor").disabled(task != nil)
    }

    var studioPromptEditor: some View {
        let text = editingImagePrompt ? $imagePrompt : $prompt
        return NavigationStack {
            Group {
                if canShowStudio {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            TextEditor(text: text).frame(minHeight: 240)
                                .accessibilityLabel("Prompt som Markdown")
                            DisclosureGroup("Forhåndsvis Markdown") {
                                let preview = String(text.wrappedValue.prefix(12_000))
                                if let rendered = try? AttributedString(markdown: preview) {
                                    Text(rendered).environment(\.openURL, OpenURLAction { _ in
                                        privateSession ? .discarded : .systemAction
                                    })
                                }
                                else { Text(verbatim: preview) }
                            }
                        }.padding(16)
                    }
                } else { Text("Studiet er låst.") }
            }
            .musePageSurface()
            .navigationTitle("Prompteditor")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Importér .txt") { importPromptFile = true }.disabled(!canShowStudio)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Færdig") { showPromptEditor = false }
                }
            }
            .fileImporter(isPresented: $importPromptFile, allowedContentTypes: [.plainText]) { result in
                if case .success(let url) = result { loadPromptFile(url, intoImages: editingImagePrompt) }
            }
        }
    }

    func loadPromptFile(_ url: URL, intoImages: Bool) {
        guard sessionUnlocked, !sessionExpired else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            if privateSession, try url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem == true {
                status = "Vælg en tekstfil, der ligger på din iPhone."
                return
            }
            let data = try LocalFileStore.readBytes(from: url, maximumBytes: 96_000)
            guard let text = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            let content = text.first == "\u{FEFF}" ? String(text.dropFirst()) : text
            if intoImages { imagePrompt = content }
            else { prompt = content }
            resetIdleTimer()
            status = "Tekst importeret."
        } catch { AppDiagnostics.record(error); status = "Brug en UTF-8-tekstfil på højst 96 KB." }
    }
}
