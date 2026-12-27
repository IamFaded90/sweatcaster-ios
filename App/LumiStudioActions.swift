import Foundation
import AVKit
import AVFAudio
import PhotosUI
import SwiftUI

struct LumiChatImageRequest {
    let prompt: String
    let isSelfPortrait: Bool

    static func parse(_ message: String) -> Self? {
        let danish = #"^(?:hej lumi[,! ]+|lumi[,!: ]+)?(?:(?:kan|vil|kunne|gider) du (?:ikke )?(?:lave|generere|sende|tegne|vise|tage)|lav|generér|generer|send|tegn|vis|tag|(?:kan|må) jeg få|jeg vil gerne (?:have|se))?(?: (?:lige|gerne|mig|også))*\s*(?:et |en |det )?(?:billede?|foto|selfie)(?=$|[\s.!?:])"#
        let english = #"^(?:lumi[,!: ]+)?(?:(?:can|could|would) you )?(?:make|generate|create|draw|send|show|take)(?: me)? (?:a |an )?(?:picture|image|photo|selfie)(?=$|[\s.!?:])"#
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        guard let range = message.range(of: danish, options: options)
                ?? message.range(of: english, options: options) else { return nil }
        let punctuation = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "!?.:,"))
        let suffix = String(message[range.upperBound...])
        let description = suffix
            .replacingOccurrences(of: #"^\s*(?:af\s+|med\s+|of\s+|with\s+|:)"#, with: "", options: options)
            .trimmingCharacters(in: punctuation)
        let person = #"^(?:dig(?: selv)?|lumi|yourself|you)(?=$|[\s,!?.])"#
        let subject = description.range(of: person, options: options)
        let otherSubject = suffix.range(of: #"^\s*(?:af|of)\s+"#, options: options) != nil
        let selfie = message[range].lowercased().hasSuffix("selfie") && !otherSubject
        guard subject != nil || selfie else { return Self(prompt: description, isSelfPortrait: false) }
        let detail = subject.map { String(description[$0.upperBound...]).trimmingCharacters(in: punctuation) } ?? description
        let identity = Self.portraitPrompt
        return Self(prompt: detail.isEmpty ? identity : identity + " Composition and setting: " + detail, isSelfPortrait: true)
    }

    static let portraitPrompt = "Create a self-portrait of Lumi, the fictional character in the supplied portrait. Preserve her facial features, hair, and identity."

    static func referencePortrait() -> Data? {
        guard let url = VillageProductionArt.url("portrait-lumi"),
              let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
              let data = StudioPhotoInput.downsample(bytes),
              (1...1_000_000).contains(data.count) else { return nil }
        return data
    }
}

/// Scratch files never become library entries until the user saves a public storyboard.
struct LumiVideoClip: Identifiable, Sendable {
    let id: UUID
    let prompt: String
    let file: URL
}

/// One ordered public storyboard, shared with the video library. The manifest is
/// committed last, so readers never see an incomplete batch. No private uploads.
enum LumiVideoLibrary {
    static var folder: URL { URL.applicationSupportDirectory.appendingPathComponent("LumiStoryboard", isDirectory: true) }
    private static let lock = NSLock()
    private struct Entry: Codable {
        let id: UUID
        let prompt: String
        var file: URL { LumiVideoLibrary.folder.appendingPathComponent("Lumi-" + id.uuidString.lowercased() + ".mp4") }
    }
    private static var manifest: URL { folder.appendingPathComponent("storyboard.json") }
    private static var store: LocalFileStore { LocalFileStore(root: folder) }

    private static func records() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: manifest.path) else { return [] }
        return try store.read([Entry].self, from: manifest)
    }

    static func clips() -> [LumiVideoClip] {
        lock.lock(); defer { lock.unlock() }
        return ((try? records()) ?? []).compactMap { entry in
            guard store.exists(entry.file) else { return nil }
            return LumiVideoClip(id: entry.id, prompt: entry.prompt, file: entry.file)
        }
    }

    static func save(_ items: [LumiVideoClip], privateSession: Bool) throws {
        guard !privateSession, !items.isEmpty else { throw LocalFileStore.Failure.invalidPath }
        lock.lock(); defer { lock.unlock() }
        var root = folder
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        var entries = try records()
        var copied = [URL]()
        do {
            for clip in items {
                let entry = Entry(id: clip.id, prompt: clip.prompt)
                if entries.contains(where: { $0.id == clip.id }), store.exists(entry.file) { continue }
                try LocalFileStore.copyProtectedFile(from: clip.file, to: entry.file, within: root, maximumBytes: 40_000_000)
                copied.append(entry.file)
                entries.removeAll { $0.id == clip.id }
                entries.append(entry)
            }
            try store.write(entries, to: manifest)
        } catch {
            for file in copied { try? store.delete(file) }
            throw error
        }
    }

    static func remove(_ file: URL) throws {
        lock.lock(); defer { lock.unlock() }
        var entries = try records()
        guard let index = entries.firstIndex(where: { $0.file.standardizedFileURL == file.standardizedFileURL }) else {
            throw LocalFileStore.Failure.invalidPath
        }
        let entry = entries.remove(at: index)
        try store.delete(entry.file)
        try store.write(entries, to: manifest)
    }
}

struct LumiStoryRecord: Decodable, Identifiable, Sendable {
    let id: UUID
    let prompt: String
}

private extension LiveAPI {
    var storyPath: String { "lumi/" + VillageBot.lumiID.uuidString.lowercased() + "/storyboard" }

    func storyRecords() async throws -> [LumiStoryRecord] {
        struct Story: Decodable { let clips: [LumiStoryRecord] }
        let result: Story = try await moduleJSON(storyPath)
        guard result.clips.count <= 200 else { throw APIError.malformed }
        return result.clips
    }

    func changeStory(_ id: UUID, remove: Bool) async throws {
        struct Receipt: Decodable { let ok: Bool }
        let route = storyPath + "/" + id.uuidString.lowercased() + (remove ? "/remove" : "")
        let result: Receipt = try await moduleJSON(route, upload: Data("{}".utf8), timeout: 45)
        guard result.ok else { throw APIError.malformed }
    }

    func storyFile(_ id: UUID) async throws -> Data {
        guard let url = URL(string: server.origin.absoluteString + "/api/modules/v1/" +
                            storyPath + "/" + id.uuidString.lowercased() + "/file") else { throw APIError.input }
        var endpoint = request(url)
        endpoint.timeoutInterval = 90
        let (data, response) = try await loggedData(for: endpoint)
        try checked(response, expected: 200, data: data)
        guard (8...40_000_000).contains(data.count), data[4..<8] == Data("ftyp".utf8) else { throw APIError.malformed }
        return data
    }
}

extension LumiStudio {
    var pcStoryControls: some View {
        DisclosureGroup("Storyboard på PC") {
            VStack(alignment: .leading, spacing: 10) {
                if let id = videoResultID {
                    Button("Gem seneste klip og beskrivelse på PC", systemImage: "desktopcomputer") {
                        updatePCStoryboard(save: id)
                    }
                }
                Button("Se gemte PC-klip", systemImage: "arrow.clockwise") { updatePCStoryboard() }
                if pcStoryTarget == api?.queueTargetID, pcStoryTarget != nil {
                    if pcStoryboard.isEmpty {
                        Text("Ingen gemte klip på PC’en.").font(.caption)
                    } else {
                        Button("Hent til iPhone · \(pcStoryboard.count) klip", systemImage: "arrow.down.circle") {
                            restorePCStoryboard()
                        }
                        ForEach(pcStoryboard) { item in
                            HStack {
                                Text(item.prompt).font(.subheadline).lineLimit(2)
                                Spacer()
                                Button(role: .destructive) { pcStoryDeletion = item } label: {
                                    Image(systemName: "trash").frame(width: 44, height: 44)
                                }.accessibilityLabel("Slet PC-kopi af " + item.prompt)
                            }
                        }
                    }
                }
            }.disabled(busy)
        }
        .confirmationDialog("Slet klippet fra PC-storyboardet?", isPresented: Binding(
            get: { pcStoryDeletion != nil }, set: { if !$0 { pcStoryDeletion = nil } }),
            presenting: pcStoryDeletion) { item in
                Button("Slet PC-kopi", role: .destructive) {
                    if pcStoryTarget == api?.queueTargetID { updatePCStoryboard(remove: item.id) }
                }
            } message: { item in Text(item.prompt) }
    }

    private func updatePCStoryboard(save: UUID? = nil, remove: UUID? = nil) {
        guard let api, !videoOnly, !busy else { return }
        busy = true
        let revision = studioRevision
        Task {
            defer { busy = false }
            do {
                if let save { try await api.changeStory(save, remove: false) }
                if let remove { try await api.changeStory(remove, remove: true) }
                let records = try await api.storyRecords()
                guard studioRevision == revision, self.api?.queueTargetID == api.queueTargetID else { return }
                pcStoryboard = records
                pcStoryTarget = api.queueTargetID
                if let save {
                    notice = records.contains { $0.id == save } ? "Klippet er gemt på PC’en." : "Kontrollér PC-kopien."
                } else if remove != nil { notice = "PC-listen er opdateret." }
            } catch {
                if revision == studioRevision { notice = "Kunne ikke bekræfte PC-listen. Tjek forbindelsen og PC-broens version." }
            }
        }
    }

    private func restorePCStoryboard() {
        guard let api, !videoOnly, !busy, api.queueTargetID == pcStoryTarget else { return }
        busy = true
        let revision = studioRevision
        let records = pcStoryboard
        let existing = Set(LumiVideoLibrary.clips().map { $0.id })
        Task {
            defer { busy = false }
            do {
                for item in records where !existing.contains(item.id) {
                    try Task.checkCancellation()
                    guard revision == studioRevision else { return }
                    let data = try await api.storyFile(item.id)
                    guard revision == studioRevision, self.api?.queueTargetID == api.queueTargetID else { return }
                    let temp = try writeStudioMedia(data, filename: "restore-" + UUID().uuidString + ".mp4")
                    defer { try? FileManager.default.removeItem(at: temp) }
                    let clip = LumiVideoClip(id: item.id, prompt: item.prompt, file: temp)
                    try await Task.detached(priority: .userInitiated) {
                        try LumiVideoLibrary.save([clip], privateSession: false)
                    }.value
                }
                guard revision == studioRevision else { return }
                savedStoryboard = LumiVideoLibrary.clips()
                notice = "Klip fra PC’en er klar i Videostudiet."
            } catch {
                guard revision == studioRevision else { return }
                savedStoryboard = LumiVideoLibrary.clips()
                notice = "Overførslen stoppede. Hent igen for at fortsætte med de manglende klip."
            }
        }
    }

    func saveStoryboard() {
        guard !videoOnly, !busy, !videoChain.isEmpty else { return }
        busy = true
        let snapshot = videoChain
        let revision = studioRevision
        Task {
            defer { busy = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try LumiVideoLibrary.save(snapshot, privateSession: false)
                }.value
                guard revision == studioRevision else { return }
                savedStoryboard = LumiVideoLibrary.clips()
                notice = "Storyboard gemt i Videostudiet på iPhone."
            } catch {
                guard revision == studioRevision else { return }
                notice = "Kunne ikke gemme storyboardet. Tjek ledig plads på iPhone."
            }
        }
    }
    var sceneControls: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(sceneCard?.title ?? "Lumi · privat 18+")
                    .font(FadedTypography.action)
                if let sceneCard {
                    FadedDetailText(sceneCard.mood.title)
                }
                if lumiTextSize.isAccessibilitySize {
                    initiativePicker.pickerStyle(.menu)
                } else {
                    initiativePicker.pickerStyle(.segmented)
                }
                Toggle("Lumi må selv sende et portræt", isOn: Binding(get: { portraits.enabled }, set: portraits.setEnabled))
                    .font(.subheadline)
                if portraits.enabled {
                    FadedDetailText(portraits.isPreparing ? "Din PC laver Lumis portræt. Slå valget fra for at stoppe."
                                    : "Højst ét portræt i denne samtale. Lumi bruger sit eget billede på din PC.")
                }
                let layout = lumiTextSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    leadButton
                    libraryButton
                }
                HStack {
                    Button("Gem scenen", systemImage: "bookmark") {
                        if let sceneCard { saveScene(sceneCard) }
                        else { sceneSheet = .saveAs }
                    }
                    .frame(minHeight: 44)
                    .disabled(sceneCard == nil && messages.isEmpty && draft.isEmpty)
                    Spacer()
                    if sceneCard != nil {
                        Button("Redigér scenekort", systemImage: "pencil") { sceneSheet = .edit }
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
                Toggle("Slet næste gemning efter 5 min.", isOn: $saveSceneTemporarily)
                    .font(.footnote)
            }
        }
        .disabled(busy || dictation.active)
    }

    private var initiativePicker: some View {
        Picker("Initiativ", selection: $initiative) {
            ForEach(LumiInitiative.allCases) { kind in Text(kind.title).tag(kind) }
        }
    }

    var leadButton: some View {
        Button { send(opening: true) } label: {
            LumiStudioTile(title: "Tag føringen", symbol: "sparkles",
                           picture: (sceneCard?.mood.illustration ?? MuseTool.dawn).artwork, height: 104)
        }
        .buttonStyle(MusePress())
        .accessibilityHint("Bed Lumi om at starte scenen på din PC")
        .disabled(api == nil)
    }

    var libraryButton: some View {
        Button {
            loadScenes()
            sceneSheet = .library
        } label: {
            LumiStudioTile(title: "Scener", symbol: "books.vertical",
                           picture: MuseTool.feather.artwork, height: 104)
        }.buttonStyle(MusePress()).accessibilityLabel("Scenebibliotek")
    }

    @ViewBuilder func sceneSheetContent(_ sheet: SceneSheet) -> some View {
        switch sheet {
        case .library:
            LumiSceneLibraryView(scenes: scenes, notice: libraryNotice, onOpen: { pendingScene = $0 },
                                 onRemove: removeScene, onNew: { nextSceneSheet = .new })
        case .new:
            LumiSceneCardEditor(card: LumiSceneCard(), actionTitle: "Start scenen") { card in
                pendingScene = .snapshot(card: card, initiative: .together, language: language, messages: [], draft: "")
            }
        case .edit:
            if let sceneCard {
                LumiSceneCardEditor(card: sceneCard, actionTitle: "Brug scenekort") { card in
                    guard self.sceneCard?.id == sceneCard.id, !clearExpiredOpenedScene() else { return }
                    self.sceneCard = card
                }
            }
        case .saveAs:
            LumiSceneCardEditor(card: LumiSceneCard(), actionTitle: "Gem scenen") { saveScene($0) }
        }
    }

    func finishSceneSheet() {
        if let nextSceneSheet {
            self.nextSceneSheet = nil
            sceneSheet = nextSceneSheet
            return
        }
        guard let pendingScene else { return }
        if sceneHasEdits {
            confirmSceneSwitch = true
        } else {
            openScene(pendingScene)
        }
    }

    var sceneHasEdits: Bool {
        if attachedPhoto != nil || secondChatPhoto != nil { return true }
        guard let sceneCard else { return !messages.isEmpty || !draft.isEmpty }
        guard let saved = scenes.first(where: { $0.id == sceneCard.id }) else { return true }
        return !saved.matches(sceneSnapshot(sceneCard))
    }

    func sceneSnapshot(_ card: LumiSceneCard) -> LumiSavedScene {
        .snapshot(card: card, initiative: initiative, language: language, messages: messages, draft: draft)
    }

    func openScene(_ scene: LumiSavedScene) {
        guard !scene.isExpired(at: .now) else {
            pendingScene = nil
            notice = "Den midlertidige scene er udløbet."
            loadScenes()
            return
        }
        resetSceneInput()
        sceneCard = scene.card
        initiative = scene.initiative
        language = scene.language == "en-US" ? "en-US" : "da-DK"
        messages = scene.messages
        draft = scene.draft
        openedSceneExpiry = scene.expiresAt
        saveSceneTemporarily = scene.expiresAt != nil
        pendingScene = nil
        notice = nil
        pruneSceneMedia()
    }

    func loadScenes() {
        let now = Date.now
        clearExpiredOpenedScene(now: now)
        do {
            scenes = try LumiSceneLibrary.load(now: now)
            pruneSceneMedia(now: now)
            libraryNotice = nil
        } catch {
            scenes = []
            libraryNotice = "Scenebiblioteket kunne ikke læses. Lås iPhone op, og prøv igen."
        }
    }

    @discardableResult
    func clearExpiredOpenedScene(now: Date = .now) -> Bool {
        guard let expiry = openedSceneExpiry, expiry <= now else { return false }
        resetSceneInput()
        openedSceneExpiry = nil
        sceneCard = nil
        messages = []
        draft = ""
        pruneSceneMedia(now: now)
        initiative = .together
        saveSceneTemporarily = false
        if sceneSheet == .edit || sceneSheet == .saveAs { sceneSheet = nil }
        notice = "Den midlertidige scene er udløbet."
        return true
    }

    private func resetSceneInput() {
        portraits.endSession()
        sceneRevision = UUID()
        stopAudio()
        dictation.clearReview()
        attachedPhoto = nil
        secondChatPhoto = nil
        loadingChatPhoto = false
        loadingSecondChat = false
    }

    func saveScene(_ card: LumiSceneCard) {
        guard !clearExpiredOpenedScene() else { return }
        do {
            let current = try LumiSceneLibrary.load()
            guard current.count < LumiSceneLibrary.maximumScenes || current.contains(where: { $0.id == card.id }) else {
                notice = "Scenebiblioteket er fuldt. Fjern en gammel scene, før du gemmer en ny."
                return
            }
            let saved = LumiSavedScene.snapshot(card: card, initiative: initiative, language: language,
                                                messages: messages, draft: draft, temporarily: saveSceneTemporarily)
            let updated = [saved] + current.filter { $0.id != card.id }
            try LumiSceneLibrary.save(updated)
            scenes = updated
            sceneCard = card
            openedSceneExpiry = saved.expiresAt
            notice = saveSceneTemporarily ? "Scenen er gemt i 5 minutter." : "Scenen er gemt på denne iPhone."
        } catch {
            notice = "Scenen kunne ikke gemmes. Lås iPhone op, og prøv igen."
        }
    }

    func removeScene(_ id: UUID) {
        do {
            let updated = try LumiSceneLibrary.load().filter { $0.id != id }
            try LumiSceneLibrary.save(updated)
            scenes = updated
            libraryNotice = nil
            pruneSceneMedia()
        } catch {
            libraryNotice = "Scenen kunne ikke slettes. Prøv igen."
        }
    }

    func promptDraft(for mode: Int) -> Binding<String> {
        switch mode {
        case 1: $imageDraft
        case 2: $videoDraft
        default: $draft
        }
    }

    func isValidPrompt(_ prompt: String, for mode: Int) -> Bool {
        (1...(mode == 0 ? 4_000 : 1_000)).contains(prompt.unicodeScalars.count)
    }

    func send(opening: Bool = false) {
        guard let api, !busy, !dictation.active, mode != 0 || (!loadingChatPhoto && !loadingSecondChat) else { return }
        guard !opening || mode == 0 else { return }
        if mode == 0, clearExpiredOpenedScene() { return }
        portraits.interrupt()
        let portraitTurn = portraits.revision
        let selectedDraft = promptDraft(for: mode)
        let originalInput = opening ? (language == "da-DK" ? "Tag føringen" : "Take the lead")
            : selectedDraft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pair = mode == 0 && !opening ? secondChatPhoto : mode == 1 ? secondImageReference : nil
        let chatPhoto = mode == 0 && !opening ? attachedPhoto : nil
        let parsed = chatPhoto == nil ? LumiChatImageRequest.parse(originalInput) : LumiChatImageRequest.requestedWithPhoto(originalInput)
        let imageFromChat = mode == 0 && !opening ? (parsed
            ?? pair.map { _ in LumiChatImageRequest(prompt: originalInput, isSelfPortrait: false) }) : nil
        if let chatPhoto, imageFromChat == nil { sendChatPhoto(chatPhoto, via: api); return }
        let selectedMode = imageFromChat == nil ? mode : 1
        let input = imageFromChat?.prompt ?? originalInput
        if imageFromChat?.prompt.isEmpty == true {
            notice = "Hvad skal der være på billedet? Skriv fx »Lav et billede af en solnedgang ved havet«."
            return
        }
        if imageFromChat != nil && !isValidPrompt(input, for: 1) {
            notice = "Forkort billedbeskrivelsen til højst 1.000 tegn."
            return
        }
        guard isValidPrompt(input, for: selectedMode) else { return }
        let imageInput = selectedMode == 1 && useImageTaste
            ? AgentImageTasteStyle.selected(for: VillageBot.lumiID)?.applying(to: input) ?? input : input
        if selectedMode == 1 && !isValidPrompt(imageInput, for: 1) {
            notice = "Forkort beskrivelsen, eller slå billedstilen fra."
            return
        }
        let selectedImageModel = pair != nil && mode == 0 ? (pcImageCatalog.pairModel(preferred: pcImageModel) ?? pcImageModel) : pcImageModel
        if pair != nil && !selectedImageModel.isFlux { notice = "Vælg FLUX 2 på PC for at bruge begge fotos."; return }
        if selectedMode == 1 {
            if let blocker = pcImageCatalog.blocker(for: selectedImageModel) {
                notice = blocker
                return
            }
            guard imageFromChat != nil || (!loadingReference && !loadingSecondImage) else { return }
        }
        if selectedMode == 2 && loadingVideoReference { return }
        composerFocused = false
        let wantsSelfPortrait = imageFromChat?.isSelfPortrait == true
        let reference = pair != nil ? (mode == 0 ? attachedPhoto : imageReference) : wantsSelfPortrait ? LumiChatImageRequest.referencePortrait()
            : selectedMode == 1 ? (imageFromChat == nil ? imageReference : chatPhoto) : nil
        if wantsSelfPortrait && reference == nil {
            notice = "Lumis portræt kunne ikke åbnes. Prøv at lukke og åbne chatten igen."
            return
        }
        let selectedVideoReference = selectedMode == 2 ? videoReference : nil
        let replyLanguage = language
        let selectedScene = sceneCard
        let selectedSceneRevision = sceneRevision
        let selectedStudioRevision = studioRevision
        let selectedInitiative: LumiInitiative = opening ? .lumi : initiative
        dictation.clearReview()
        let previous = modelHistory
        if !opening { selectedDraft.wrappedValue = "" }
        notice = nil
        busy = true
        chatImagePending = imageFromChat != nil
        Task {
            defer { busy = false; chatImagePending = false }
            do {
                if selectedMode == 0 {
                    let reply = try await api.lumiChat(message: input, history: previous, language: replyLanguage,
                                                      scene: selectedScene, initiative: selectedInitiative, opening: opening)
                    guard studioRevision == selectedStudioRevision, !clearExpiredOpenedScene(),
                          sceneRevision == selectedSceneRevision else { return }
                    if opening { initiative = .lumi }
                    messages.append(LumiSceneMessage(role: .user, text: input, language: replyLanguage))
                    messages.append(LumiSceneMessage(role: .assistant, text: String(reply.unicodeScalars.prefix(4_000)),
                                                     language: replyLanguage))
                    if !opening { offerLumiPortrait(after: portraitTurn, api: api, language: replyLanguage) }
                } else if selectedMode == 1 {
                    let data = try await renderLumiPicture(api: api, model: selectedImageModel, prompt: imageInput,
                                                           reference: reference, pair: pair)
                    guard studioRevision == selectedStudioRevision else { return }
                    if imageFromChat != nil, clearExpiredOpenedScene() || sceneRevision != selectedSceneRevision { return }
                    if imageFromChat != nil {
                        let result = try chatPicture(data, caption: replyLanguage == "en-US" ? "Image ready." : "Billedet er klar.",
                                                     language: replyLanguage)
                        if let chatPhoto, reference == chatPhoto, attachedPhoto == chatPhoto, secondChatPhoto == pair {
                            attachedPhoto = nil; secondChatPhoto = nil
                        }
                        messages.append(LumiSceneMessage(role: .user, text: originalInput, language: replyLanguage))
                        messages.append(result)
                    } else {
                        let file = try writeStudioMedia(data, filename: "Lumi.png")
                        picture = data
                        pictureFile = file
                        pictureReference = reference
                        // Plan 11 Runde 04 (B): husk den prompt og model,
                        // billedet faktisk blev lavet med, til galleri-metadata.
                        picturePrompt = imageInput
                        pictureModelTitle = selectedImageModel.title
                        pictureSavedToGallery = false
                    }
                } else {
                    let receipt: LumiVideoJob
                    do {
                        receipt = try await api.lumiStartVideo(prompt: input, reference: selectedVideoReference,
                                                               privateSession: videoOnly)
                    } catch let failure as APIError {
                        if (videoOnly || selectedVideoReference != nil), case .http(404, _) = failure {
                            throw LumiJobFailure(message: "Opdatér FadedAI på PC’en for at bruge denne videofunktion.")
                        }
                        throw failure
                    }
                    guard let id = UUID(uuidString: receipt.id) else { throw APIError.malformed }
                    if videoOnly && studioRevision != selectedStudioRevision {
                        try await api.lumiRemoveVideo(id: id)
                        return
                    }
                    pendingVideoJobID = id.uuidString
                    try await finishVideo(id: id, api: api, revision: selectedStudioRevision, prompt: input)
                }
            } catch {
                guard !Task.isCancelled, studioRevision == selectedStudioRevision else { return }
                if (selectedMode == 0 || imageFromChat != nil), clearExpiredOpenedScene() || sceneRevision != selectedSceneRevision { return }
                AppDiagnostics.record(error)
                if !opening && selectedDraft.wrappedValue.isEmpty && (selectedMode != 2 || pendingVideoJobID.isEmpty) {
                    selectedDraft.wrappedValue = originalInput
                }
                if selectedMode == 0, selectedScene != nil || selectedInitiative != .together || opening,
                   let apiError = error as? APIError, case .http(404, _) = apiError {
                    notice = "Opdatér FadedAI på PC’en for at bruge scenekort og initiativ."
                } else {
                    show(error)
                }
            }
        }
    }

    private func sendChatPhoto(_ photo: Data, via api: LiveAPI) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 1_200 else { return }
        let replyLanguage = language
        let question = text.isEmpty ? (replyLanguage == "en-US" ? "Describe the photo." : "Beskriv billedet.") : text
        let user = LumiSceneMessage(role: .user, text: question, language: replyLanguage)
        let revision = studioRevision
        let scene = sceneRevision
        messages.append(user)
        sceneMedia.sentPhotos[user.id] = photo
        attachedPhoto = nil
        draft = ""
        composerFocused = false
        notice = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await AgentChatPhotoReply.answer(photo, question: question, agent: "Lumi",
                                                                  language: replyLanguage, pc: api)
                guard studioRevision == revision, !clearExpiredOpenedScene(), sceneRevision == scene else { return }
                messages.append(LumiSceneMessage(role: .assistant, text: String(result.text.prefix(4_000)),
                                                 language: replyLanguage))
            } catch {
                guard studioRevision == revision, !clearExpiredOpenedScene(), sceneRevision == scene else { return }
                sceneMedia.sentPhotos[user.id] = nil
                messages.removeAll { $0.id == user.id }
                attachedPhoto = photo
                if draft.isEmpty { draft = text }
                show(error)
            }
        }
    }

    var modelHistory: [[String: String]] {
        LumiSceneMessage.chatHistory(messages)
    }

    func resumeVideoIfNeeded() async {
        guard !pendingVideoJobID.isEmpty else { return }
        guard let id = UUID(uuidString: pendingVideoJobID) else {
            pendingVideoJobID = ""
            return
        }
        guard let api, !busy else { return }
        mode = 2
        busy = true
        let selectedStudioRevision = studioRevision
        defer { busy = false }
        do { try await finishVideo(id: id, api: api, revision: selectedStudioRevision) }
        catch {
            guard !Task.isCancelled, studioRevision == selectedStudioRevision else { return }
            AppDiagnostics.record(error)
            if let apiError = error as? APIError, case .http(404, _) = apiError {
                pendingVideoJobID = ""
            }
            show(error)
        }
    }

    func finishVideo(id: UUID, api: LiveAPI, revision: UUID, prompt: String = "") async throws {
        guard studioRevision == revision else { return }
        var status = try await api.lumiVideoStatus(id: id)
        while status.status == "working" {
            guard studioRevision == revision else { return }
            if videoOnly && phase == .active { onVideoActivity() }
            try await Task.sleep(for: .seconds(12))
            guard studioRevision == revision else { return }
            status = try await api.lumiVideoStatus(id: id)
        }
        guard studioRevision == revision else { return }
        guard status.status == "ready" else {
            pendingVideoJobID = ""
            throw LumiJobFailure(message: status.message ?? "Videoen fejlede på PC’en.")
        }
        let data = try await api.lumiVideoFile(id: id)
        try Task.checkCancellation()
        guard studioRevision == revision else { return }
        // Unique name per job: the session chain keeps one file per clip, so a
        // later (merged) result must not overwrite an earlier clip's file.
        let file = try writeStudioMedia(data, filename: "Lumi-\(id.uuidString.lowercased()).mp4")
        videoFile = file
        videoPlayer = AVPlayer(url: file)
        videoResultID = status.removable == true ? id : nil
        pendingVideoJobID = ""
        videoChain.removeAll { $0.id == id }
        videoChain.append(LumiVideoClip(id: id, prompt: prompt, file: file))
    }

    /// Use separate public and private routes. Never retry a private request on the public route.
    func continueVideo() {
        guard let api, !busy, let previous = videoResultID else { return }
        let input = continueDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidPrompt(input, for: 2) else { return }
        composerFocused = false
        let selectedStudioRevision = studioRevision
        continueDraft = ""
        notice = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let receipt: LumiVideoJob
                do {
                    receipt = try await api.lumiContinueVideo(previous: previous, prompt: input, privateSession: videoOnly)
                } catch let failure as APIError {
                    if case .http(404, _) = failure {
                        throw LumiJobFailure(message: "Klippet er udløbet, eller PC’en skal opdateres. Din beskrivelse er bevaret.")
                    }
                    if case .http(409, _) = failure {
                        throw LumiJobFailure(message: "Der kører allerede en video på PC’en. Vent, til den er færdig.")
                    }
                    throw failure
                }
                guard let id = UUID(uuidString: receipt.id) else { throw APIError.malformed }
                if studioRevision != selectedStudioRevision {
                    try await api.lumiRemoveVideo(id: id)
                    return
                }
                pendingVideoJobID = id.uuidString
                try await finishVideo(id: id, api: api, revision: selectedStudioRevision, prompt: input)
            } catch {
                guard !Task.isCancelled, studioRevision == selectedStudioRevision else { return }
                AppDiagnostics.record(error)
                if continueDraft.isEmpty && pendingVideoJobID.isEmpty { continueDraft = input }
                show(error)
            }
        }
    }

    var scratchDirectory: URL {
        FileManager.default.temporaryDirectory.appending(path: StudioScratch.prefix + scratchID.uuidString, directoryHint: .isDirectory)
    }

    func writeStudioMedia(_ data: Data, filename: String) throws -> URL {
        StudioScratch.purgeOnceAtLaunch()
        let directory = scratchDirectory
        let file = directory.appending(path: filename)
        try LocalFileStore.writeBytes(data, to: file, within: directory)
        return file
    }

    func deletePreview(isVideo: Bool) {
        guard !busy, let file = isVideo ? videoFile : pictureFile else { return }
        if isVideo { videoPlayer?.pause() }
        do {
            try LocalFileStore(root: scratchDirectory).delete(file)
            if isVideo {
                videoPlayer = nil
                videoFile = nil
                videoChain.removeAll { $0.file == file }
            } else {
                picture = nil
                pictureFile = nil
                pictureReference = nil
                picturePrompt = ""
                pictureModelTitle = ""
                pictureSavedToGallery = false
            }
            notice = isVideo ? "Videoen er slettet fra iPhone." : "Billedet er slettet fra iPhone."
        } catch {
            AppDiagnostics.record(error)
            notice = "Filen kunne ikke slettes. Prøv igen, mens iPhone er låst op."
        }
    }

    /// Plan 11 Runde 04 (B): "Gem i galleri" for Lumi-billeder (mode 1).
    /// Skriver billeddata til det samme StudioImages-bibliotek, som
    /// galleriet læser, via StudioImageFiles, og lægger sidecar-metadata
    /// (samme StudioImageDetails-format og samme .json-sidecar som
    /// galleriets egen storeImageDetails skriver) med prompt og modelnavn
    /// fra det valgte StudioPCImageModel. Scratch-flowet er uændret:
    /// forhåndsvisningen her slettes stadig ved sessionsluk, men kopien i
    /// galleriet bliver, til brugeren sletter den i galleriet.
    func saveLumiPictureToGallery() {
        guard !busy, let picture else { return }
        do {
            try StudioImageFiles.prepare(StudioImageFiles.library)
            let file = try LocalFileStore.safeWriteURL(StudioImageFiles.destination(in: StudioImageFiles.library),
                                                       within: StudioImageFiles.library)
            try LocalFileStore.writeBytes(picture, to: file, within: StudioImageFiles.library)
            let details = StudioImageDetails(prompt: picturePrompt.isEmpty ? nil : picturePrompt,
                                             model: pictureModelTitle.isEmpty ? nil : pictureModelTitle,
                                             tags: ["Lumi"])
            let bytes = try JSONEncoder().encode(details)
            guard bytes.count <= 32_768 else { throw LocalFileStore.Failure.tooLarge }
            try LocalFileStore.writeBytes(bytes, to: file.appendingPathExtension("json"),
                                          within: StudioImageFiles.library)
            pictureSavedToGallery = true
            notice = "Billedet er gemt i galleriet. Scratch-kopien slettes stadig, når Lumi lukkes."
        } catch {
            AppDiagnostics.record(error)
            notice = "Billedet kunne ikke gemmes i galleriet. Prøv igen, mens iPhone er låst op."
        }
    }

    func deleteChatPicture(_ id: UUID) {
        guard !busy, let file = sceneMedia.pictures[id] else { return }
        do {
            try LocalFileStore(root: scratchDirectory).delete(file)
            sceneMedia.pictures[id] = nil
            messages.removeAll { $0.id == id }
        } catch {
            AppDiagnostics.record(error)
            notice = "Billedet kunne ikke slettes. Prøv igen."
        }
    }

    func deleteVideoResult() {
        guard !busy, let api, let id = videoResultID else { return }
        let revision = studioRevision
        busy = true
        Task {
            defer { busy = false }
            do {
                try await api.lumiRemoveVideo(id: id)
                guard studioRevision == revision else { return }
                videoResultID = nil
                videoChain.removeAll { $0.id == id }
                if let videoFile {
                    videoPlayer?.pause()
                    try LocalFileStore(root: scratchDirectory).delete(videoFile)
                    videoPlayer = nil
                    self.videoFile = nil
                }
                notice = "Videoen er slettet fra PC og iPhone."
            } catch {
                guard studioRevision == revision else { return }
                AppDiagnostics.record(error)
                if videoResultID == nil {
                    notice = "Videoen er slettet på PC’en. Prøv igen at slette kopien på iPhone."
                } else { show(error) }
            }
        }
    }

    func discardStudioSession() {
        portraits.endSession()
        sceneRevision = UUID()
        studioRevision = UUID()
        if videoOnly {
            let id = UUID(uuidString: pendingVideoJobID) ?? videoResultID
            pendingVideoJobID = ""
            if let api, let id {
                Task {
                    do { try await api.lumiRemoveVideo(id: id) }
                    catch { AppDiagnostics.record(error) }
                }
            }
        }
        stopAudio()
        videoPlayer?.pause()
        videoPlayer = nil
        videoFile = nil
        videoResultID = nil
        videoChain = []
        savedStoryboard = []
        pcStoryboard = []; pcStoryTarget = nil; pcStoryDeletion = nil
        storyboardPreview = nil
        continueDraft = ""
        picture = nil
        pictureFile = nil
        pictureReference = nil
        picturePrompt = ""
        pictureModelTitle = ""
        pictureSavedToGallery = false
        sceneMedia = LumiSceneMedia()
        attachedPhoto = nil
        imageReference = nil
        secondChatPhoto = nil
        loadingSecondChat = false
        secondImageReference = nil
        loadingSecondImage = false
        videoReference = nil
        let directory = scratchDirectory
        do { try FileManager.default.removeItem(at: directory) }
        catch let error where LocalFileStore.isMissing(error) {}
        catch { AppDiagnostics.record(error) }
    }

    func show(_ error: Error) {
        if let failure = error as? LumiJobFailure { notice = failure.message }
        else if let apiError = error as? APIError,
                case let .http(_, problem) = apiError,
                let message = problem?.message { notice = message }
        else { notice = AppErrorPresentation(error).title }
    }
}

struct LumiJobFailure: Error {
    let message: String
}
