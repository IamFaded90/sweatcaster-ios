// Chat model routing, composer controls and the PC outbox interface.

import Foundation
import SwiftUI
import UIKit
import PhotosUI
import CoreMLLLM

// Per ChatView only. Never cache user text, route choices or the result of a
// send. A non-publishing reference avoids mutating SwiftUI state during body.
@MainActor final class ChatCatalogSnapshot<Value> {
    struct Key: Equatable {
        let selected, favorites: String
        let ggufRevision: Int
        let ggufBusy, coreBusy, appleReady, lite: Bool
        let preparing, direct: String?
    }
    private var entry: (Key, ContinuousClock.Instant, Value)?

    func invalidate() { entry = nil }

    func read(_ key: Key, now: ContinuousClock.Instant = .now, load: () -> Value) -> Value {
        if let (prior, expires, value) = entry, prior == key, now < expires { return value }
        let value = load()
        entry = (key, now.advanced(by: .seconds(2)), value)
        return value
    }
}

extension ChatView {
    func goBack() {
        composerFocused = false
        stop()
        if let onBack { onBack() }
        else { dismiss() }
    }

    func goToPrivateStudio() {
        guard task == nil else { return }
        dictation.stop()
        composerFocused = false
        openPrivateStudio?()
    }

    var sourcePicker: some View {
        HStack(spacing: 0) {
            ForEach(ChatComputeLocation.allCases, id: \.self) { location in
                locationChoice(location)
            }
        }
        .padding(.horizontal, 3)
        .background {
            if palette.theme == .faded {
                Capsule().fill(.ultraThinMaterial)
                    .overlay { Capsule().strokeBorder(palette.border) }
            } else {
                Color.clear.fadedGlassSurface(radius: 24, border: palette.border)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hvor skal svaret laves?")
        .accessibilityIdentifier("chat-compute-location")
        .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: routeChoice.location)
        .disabled(task != nil)
    }

    private func locationChoice(_ location: ChatComputeLocation) -> some View {
        let selected = routeChoice.location == location
        let title = !chatTypeSize.isAccessibilitySize && location == .pc && (api == nil || pcEngineOffline) ? "PC · offline" : location.rawValue
        return Button {
            changeLocation(location)
        } label: {
            HStack(spacing: 5) {
                if chatTypeSize.isAccessibilitySize {
                    EmptyView()
                } else if location == .phone {
                    Image(systemName: "iphone")
                } else if location == .pc && (palette.theme == .faded || pcReadyForText) {
                    Image(systemName: "desktopcomputer")
                } else if location == .cloud {
                    Image(systemName: "cloud")
                }
                Text(palette.theme == .faded ? location.rawValue : title)
                if palette.theme == .faded && location == .pc && pcReadyForText {
                    Circle().fill(Color.green).frame(width: 7, height: 7).accessibilityHidden(true)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            .font(.subheadline.weight(selected ? .bold : .medium))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(selected ? (palette.theme == .faded ? Color.white : palette.onIris) : palette.text)
            .background {
                if selected && palette.theme == .faded {
                    Capsule().fill(LinearGradient(colors: [Color.blue.opacity(0.75), palette.cyan.opacity(0.46)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay { Capsule().strokeBorder(palette.cyan.opacity(0.46)) }
                        .padding(.vertical, 3)
                } else if selected {
                    ChatLocationHighlight()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(location == .pc ? pcSegmentTitle : location.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var pcSegmentTitle: String {
        if api == nil || pcEngineOffline { return "PC · offline" }
        return pcReadyForText ? "PC · klar" : "PC"
    }

    private var usesAutomaticRouting: Bool { routeChoice.usesAuto && !demo }
    private var pcReadyForText: Bool {
        !demo && api is LiveAPI && !modelsLoading && !pcEngineOffline && (legacyChat || !models.isEmpty)
    }

    var pcEngineOfflineMessage: String {
        "PC’ens chatmotor svarer ikke. Start FadedAI på PC’en, og prøv igen."
    }

    private var automaticSelection: ModelRouter.Selection? {
        if let inFlightAutoRoute { return inFlightAutoRoute }
        guard usesAutomaticRouting else { return nil }
        if routeChoice.location == .pc {
            return ModelRouter.choose(text: draft, candidates: pcRoutingCandidates)
        }
        let readyPhones = phoneRoutingCandidates
        if PhoneModels.shouldUseLiteModel,
           let lite = readyPhones.first(where: { $0.defaultChoice }) {
            return ModelRouter.Selection(candidate: lite, reason: "Lavt batteri. Bruger den lette telefonmodel.")
        }
        return ModelRouter.choose(text: draft, candidates: readyPhones)
    }

    var resolvedRoute: ResolvedRoute {
        if let automaticSelection {
            return ResolvedRoute(source: routeChoice.location == .pc ? .pc : .phone,
                                 modelID: automaticSelection.candidate.id.isEmpty ? nil : automaticSelection.candidate.id,
                                 automatic: automaticSelection)
        }
        switch routeChoice.location {
        case .phone:
            return ResolvedRoute(source: .phone, modelID: routeChoice.phoneModelID ?? PhoneModels.effectiveModelID(phoneModel), automatic: nil)
        case .pc:
            return ResolvedRoute(source: .pc, modelID: routeChoice.pcModelID, automatic: nil)
        case .cloud:
            // No provider receives a message until the user chooses one in the Cloud picker.
            return ResolvedRoute(source: routeChoice.cloudSource ?? .openAI, modelID: routeChoice.cloudModelID, automatic: nil)
        }
    }

    // The destination is fixed before a specialist is selected. Checking it
    // while typing must not enumerate every installed model on each render.
    var effectiveReplySource: ReplySource {
        if usesAutomaticRouting { return routeChoice.location == .pc ? .pc : .phone }
        return resolvedRoute.source
    }

    var phoneRoutingCandidates: [ModelRouter.Candidate] {
        let files = GGUFModelDownloads.shared
        let core = PhoneModelDownloads.shared
        let key = ChatCatalogSnapshot<[ModelRouter.Candidate]>.Key(
            selected: phoneModel, favorites: phoneFavorites, ggufRevision: files.revision,
            ggufBusy: files.pending != nil, coreBusy: ModelDownloader.shared.isDownloading,
            appleReady: PhoneModels.appleAvailable, lite: PhoneModels.shouldUseLiteModel,
            preparing: core.preparingModelID, direct: core.directModelID)
        return phoneCatalog.read(key) { scanPhoneCandidates() }
    }

    private func scanPhoneCandidates() -> [ModelRouter.Candidate] {
        let favorites = PhoneModels.favoriteIDs(from: phoneFavorites)
        let preferred = PhoneModels.effectiveModelID(phoneModel)
        let entries = FadedModelRegistry.installedText
        let vision = Set(PhoneModels.readyVisionModelIDs)
        return entries.map { entry in
            let (id, name) = (entry.id, entry.name)
            return ModelRouter.candidate(id: id, name: name, location: .phone, ready: true,
                                         capabilities: PhoneModels.routingCapabilities(for: id),
                                         imageReady: vision.contains(id), favorite: favorites.contains(id), defaultChoice: id == preferred)
        }
    }

    private var pcRoutingCandidates: [ModelRouter.Candidate] {
        guard pcReadyForText, let live = api as? LiveAPI else { return [] }
        if legacyChat {
            return [.init(id: "", name: "PC’ens standardmodel (v1)", location: .pc, ready: true, defaultChoice: true)]
        }
        let favorite = PCModelSelection.saved(for: live)
        return FadedModelRegistry.unique(models).map { entry in
            ModelRouter.candidate(id: entry.id, name: entry.label, location: .pc, ready: PCModelSelection.usable(entry),
                                  capabilities: entry.capabilities, favorite: entry.id == favorite,
                                  defaultChoice: entry.id == pcDefaultModelID || entry.loaded)
        }
    }

    func changeLocation(_ location: ChatComputeLocation) {
        guard task == nil else { return }
        routeChoice.location = location
        if location == .phone { clearPCFallbackAction() }
        if location == .cloud && routeChoice.cloudSource == nil {
            composerFocused = false
            choosingChatModel = true
        }
        if loaded { save() }
    }

    func chooseChatModel(_ source: ReplySource, modelID: String? = nil) {
        guard task == nil else { return }
        if source == .phone { clearPCFallbackAction() }
        routeChoice.select(source, modelID: modelID)
        if source == .pc, let modelID, let live = api as? LiveAPI {
            PCModelSelection.set(modelID, for: live)
        }
        if loaded { save() }
    }

    func clearPCFallbackAction() {
        busyPCTurn = nil
    }

    func sourceColor(_ source: ReplySource) -> Color {
        switch source {
        case .phone: palette.green
        case .pc: palette.cyan
        case .grok, .composio, .nvidia, .openrouter, .openAI, .anthropic: palette.purple
        }
    }

    var sourceNote: String? {
        guard !demo else { return nil }
        if routeChoice.location == .cloud {
            guard let provider = routeChoice.cloudSource else { return "Vælg først en cloudmodel ved skrivefeltet." }
            guard canSend(to: resolvedRoute) else { return "Den valgte model er utilgængelig. Vælg en anden model, eller tjek forbindelsen til \(provider.rawValue)." }
            return "Når du sender, får \(provider.rawValue) din besked og relevant samtalehistorik."
        }
        if effectiveReplySource == .pc, api is LiveAPI {
            if modelsLoading { return "Tjekker PC’ens modeller…" }
            if pcEngineOffline { return pcEngineOfflineMessage }
            if !hasRequestedPCModel(resolvedRoute) {
                return modelsError ?? "Den valgte PC-model er ikke klar. Vælg en anden model for at sende."
            }
        }
        return switch effectiveReplySource {
        case .phone: nil
        case .pc:
            api != nil ? nil : canQueuePC
                ? "PC’en kan ikke nås. Vælg Send ventende i udbakken, når PC’en er tilbage."
                : "Forbind til PC’en for at sende."
        case .grok, .openrouter, .nvidia, .composio, .openAI, .anthropic: nil
        }
    }

    var canSendToSource: Bool { canSend(to: resolvedRoute) }

    func canSend(to route: ResolvedRoute, explicit: Bool = false) -> Bool {
        if demo { return true }
        if !explicit && routeChoice.location == .cloud && routeChoice.cloudSource?.location != .cloud { return false }
        if !explicit && usesAutomaticRouting && route.automatic == nil && !(route.source == .pc && canQueuePC) { return false }
        return switch route.source {
        case .phone: PhoneModels.isReady(route.modelID ?? phoneModel)
        case .pc: (api != nil && !modelsLoading && hasRequestedPCModel(route)) || canQueuePC
        case .grok: cloudKeyAvailable
        case .composio: route.modelID == "grok-4.7" ? composioCloud.allows("grok") : composioCloud.allows("deepseek")
        case .nvidia: nvidiaCloud.enabled && nvidiaCloud.models.contains(route.modelID ?? "")
        case .openrouter: openRouterCloud.enabled && openRouterCloud.models.contains(route.modelID ?? "")
        case .openAI: directCloud.models(for: .openAI).contains(route.modelID ?? "")
        case .anthropic: directCloud.models(for: .anthropic).contains(route.modelID ?? "")
        }
    }

    private func hasRequestedPCModel(_ route: ResolvedRoute) -> Bool {
        guard !pcEngineOffline else { return false }
        guard let id = route.modelID else { return legacyChat || !(api is LiveAPI) || !models.isEmpty }
        return models.contains { $0.id == id }
    }

    var canQueuePC: Bool {
        api == nil && !demo && pcTargetAddress != nil && pcQueueTargetID != nil
            && PCChatOutbox.confirmedOffline(pcConnectionError)
    }

    var outboxOwnerID: UUID? { ownerNeedsSelection ? nil : preferenceOwnerID }

    func activateOutboxOwner() {
        guard chatVisible, !demo, loaded else { return }
        outboxRetryID = nil
        PCChatOutbox().selectChatOwner(outboxOwnerID)
        reloadOutbox()
    }

    private func matchesQueueTarget(_ entry: PCChatOutbox.Entry) -> Bool {
        pcQueueTargetID != nil && entry.targetID == pcQueueTargetID
    }

    private enum OutboxStage: String, CaseIterable {
        case review = "Kræver gennemgang"
        case waiting = "Venter"
        case sending = "Sender"
    }

    private func outboxStage(_ entry: PCChatOutbox.Entry) -> OutboxStage {
        if activeOutboxIDs.contains(entry.id) { return .sending }
        if entry.state == .waiting && matchesQueueTarget(entry) { return .waiting }
        return .review
    }

    var outboxPanel: some View {
        let sections = Dictionary(grouping: outboxEntries) { outboxStage($0) }
        return FadedCard(accent: sections[.review] == nil ? palette.cyan : palette.coral) {
            VStack(alignment: .leading, spacing: 8) {
                FadedSectionLabel("Udbakke til PC")
                ForEach(OutboxStage.allCases, id: \.self) { stage in
                    if let entries = sections[stage] {
                        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                            Text("\(stage.rawValue) · \(entries.count)")
                                .font(.subheadline.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            ForEach(entries) { entry in
                                outboxRow(entry, sending: stage == .sending)
                            }
                        }
                    }
                }
                if api == nil, let reconnectPC {
                    FadedSecondaryButton("Tjek forbindelse", icon: "arrow.clockwise", action: reconnectPC)
                } else if let live = api as? LiveAPI, sections[.waiting] != nil {
                    FadedSecondaryButton("Send ventende", icon: "paperplane") {
                        guard let owner = outboxOwnerID else { return }
                        Task { await PCChatOutbox().deliverReady(using: live, requestedOwner: owner) }
                    }.disabled(!activeOutboxIDs.isEmpty || task != nil)
                }
            }
        }
        .confirmationDialog("Send PC-beskeden igen?", isPresented: Binding(
            get: { outboxRetryID != nil }, set: { if !$0 { outboxRetryID = nil } }
        ), presenting: outboxRetryID) { id in
            Button("Send igen") { retryOutbox(id) }
        } message: { _ in
            Text("PC’en kan allerede have modtaget beskeden. Et nyt forsøg kan udføre samme opgave igen.")
        }
    }

    private func outboxRow(_ entry: PCChatOutbox.Entry, sending: Bool) -> some View {
        HStack(spacing: FadedSpacing.s) {
            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                Text(entry.prompt).lineLimit(2)
                FadedDetailText(outboxStatus(entry, inFlight: sending))
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !sending {
                Menu {
                    Button("Kopiér besked", systemImage: "doc.on.doc") { copyText(entry.prompt) }
                    if entry.needsReview && matchesQueueTarget(entry) {
                        Button("Send igen", systemImage: "paperplane") { outboxRetryID = entry.id }
                    }
                    Button("Fjern fra udbakken", systemImage: "trash", role: .destructive) {
                        removeFromOutbox(entry)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }.accessibilityLabel("Udbakkehandlinger")
            }
        }.padding(.vertical, 3)
    }

    private func retryOutbox(_ id: UUID) {
        guard let owner = outboxOwnerID, let address = pcTargetAddress, let target = pcQueueTargetID,
              outboxEntries.contains(where: { $0.id == id && ($0.agentOwnerID ?? Self.mainPreferenceOwnerID) == owner })
        else { return }
        do {
            let outbox = PCChatOutbox()
            guard outbox.activeChatOwner == owner, try outbox.retry(id, for: address, targetID: target) else { reloadOutbox(); return }
            if let live = api as? LiveAPI, live.queueTargetID == target {
                Task { await outbox.deliverReady(using: live, requestedOwner: owner, retryID: id) }
            }
        } catch { AppDiagnostics.record(error); chatNotice = "Beskeden kunne ikke lægges tilbage i udbakken." }
    }

    private func outboxStatus(_ entry: PCChatOutbox.Entry, inFlight: Bool) -> String {
        if inFlight { return "PC-beskeden behandles…" }
        if !matchesQueueTarget(entry) { return "PC-forbindelsen er ændret. Beskeden sendes ikke." }
        if entry.state == .waiting { return api is LiveAPI ? "Klar til afsendelse." : "Venter på PC’en og dit tryk på Send ventende." }
        return "Kræver gennemgang. Vælg Send igen eller fjern beskeden."
    }

    func reloadOutbox() {
        let outbox = PCChatOutbox()
        guard !demo, let address = pcTargetAddress, let owner = outboxOwnerID, outbox.activeChatOwner == owner else {
            outboxEntries = []
            activeOutboxIDs = []
            return
        }
        do {
            let stored = try outbox.entries(for: address)
            outboxEntries = stored.filter { $0.state != .completed || !matchesQueueTarget($0) }
            activeOutboxIDs = Set(stored.map(\.id).filter { PCChatOutbox.isDelivering($0) })
            guard loaded, task == nil else { return }
            let completed = stored.filter { $0.state == .completed && matchesQueueTarget($0) && !PCChatOutbox.isDelivering($0.id) }
            var imported = Set<UUID>()
            var changed = false
            for entry in outboxEntries where entry.sessionID == sessionID {
                let status = entry.state == .waiting && matchesQueueTarget(entry)
                    ? "Venter på PC" : outboxStatus(entry, inFlight: activeOutboxIDs.contains(entry.id))
                let turn = entry.chatTurn(notice: status)
                if turns.first(where: { $0.id == entry.id })?.notice != status {
                    ChatTurn.upsertOutbox(turn, in: &turns)
                    changed = true
                }
            }
            for entry in completed {
                let reply = safeText(entry.reply ?? "", complete: true)
                let turn = entry.chatTurn(reply: reply,
                                          notice: reply.isEmpty ? "PC’en afsluttede beskeden uden svartekst." : nil)
                if entry.sessionID == sessionID {
                    guard ChatTurn.upsertOutbox(turn, in: &turns) else { continue }
                    changed = true
                    imported.insert(entry.id)
                } else if ChatArchive.appendOutboxTurn(turn, to: entry.sessionID) {
                    imported.insert(entry.id)
                }
            }
            if changed, !save() { return }
            try outbox.remove(imported, for: address)
            if !imported.isEmpty { refreshHistorySessions() }
        } catch {
            outboxEntries = []
            activeOutboxIDs = []
            AppDiagnostics.record(error)
            chatNotice = "Udbakken kunne ikke læses eller opdateres."
        }
    }

    private func removeFromOutbox(_ entry: PCChatOutbox.Entry) {
        let outbox = PCChatOutbox()
        guard let owner = outboxOwnerID, entry.address == pcTargetAddress,
              outbox.permitsDelivery(entry, requestedOwner: owner),
              !PCChatOutbox.isDelivering(entry.id) else { reloadOutbox(); return }
        do {
            let removedNotice = "Fjernet fra udbakken."
            if entry.sessionID != sessionID,
               let conversation = ChatArchive.sessions().first(where: { $0.id == entry.sessionID }),
               var turn = conversation.turns.first(where: { $0.id == entry.id }) {
                turn.notice = removedNotice
                guard ChatArchive.appendOutboxTurn(turn, to: entry.sessionID) else { throw APIError.storage }
            }
            try outbox.remove([entry.id], for: entry.address)
            if let index = turns.firstIndex(where: { $0.id == entry.id }), entry.sessionID == sessionID {
                turns[index].notice = removedNotice
                save()
            }
            refreshHistorySessions()
        }
        catch { AppDiagnostics.record(error); chatNotice = "Beskeden kunne ikke fjernes fra udbakken." }
    }

    var modelRoutingNotice: String? {
        if usesAutomaticRouting, routeChoice.location == .phone, inFlightAutoRoute == nil {
            // The input can still be a follow-up, document or image. Do not
            // name a preliminary text model as if it handled this request.
            return nil
        }
        if let automaticSelection {
            return "Auto-valgt: \(automaticSelection.candidate.name) - \(automaticSelection.reason)"
        }
        guard usesAutomaticRouting else { return nil }
        if ModelRouter.intent(for: draft) == .cardCollection { return "Kortsamlingen kræver en klar PC-forbindelse." }
        return "Auto fandt ingen klar model. Vælg en model i menuen ovenfor."
    }

    var composerToolsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if choosingNote {
                        noteChoices
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                PhotosPicker(selection: $pickedPhoto, matching: .images) {
                                    ChatAttachmentTile(title: "Billeder", icon: "photo")
                                }.buttonStyle(.plain).disabled(photoImportBusy)
                                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                    Button {
                                        pendingCamera = true; showComposerTools = false
                                    } label: { ChatAttachmentTile(title: "Kamera", icon: "camera") }
                                        .buttonStyle(.plain)
                                }
                                ForEach(recentPickedPhotos) { photo in
                                    Button { stagedPhoto = photo; showComposerTools = false } label: {
                                        Image(uiImage: photo.preview).resizable().scaledToFill()
                                            .frame(width: 88, height: 88).clipped().clipShape(.rect(cornerRadius: 20))
                                    }.accessibilityLabel("Vedhæft tidligere valgt foto")
                                }
                            }
                        }.task(id: pickedPhoto) { await pickChatPhoto(pickedPhoto) }
                        if photoImportBusy { ProgressView("Åbner billedet…") }
                        if let chatNotice { Text(chatNotice).font(.caption).foregroundStyle(palette.secondary) }
                        NavigationLink {
                            everydayTools(close: { showComposerTools = false })
                        } label: {
                            ChatToolRow(title: "Hjælp og research", detail: "Søg, planlæg og brug dine værktøjer", icon: "sparkle.magnifyingglass")
                        }.buttonStyle(.plain)
                        if !demo, effectiveReplySource == .phone, preferenceOwnerID != VillageBot.lumiID {
                            NavigationLink {
                                AgentRecipePicker(owner: preferenceOwnerID) { introduction in
                                    showComposerTools = false
                                    guard task == nil, !AgentSkillLibrary.Recipe.hasMarker(draft),
                                          !AgentSkillLibrary.firstLineIsInvocation(draft) else {
                                        chatNotice = "Afslut først opgaven eller fjern arbejdsmetoden i kladden."
                                        return
                                    }
                                    let merged = introduction + "\n" + draft
                                    guard merged.unicodeScalars.count <= 2_000 else {
                                        chatNotice = "Forkort kladden for at gøre plads til metoden."
                                        return
                                    }
                                    draft = merged
                                    savedDraft = merged
                                }
                            } label: {
                                ChatToolRow(title: "iPhone-metoder", detail: "Fra bilag til Page, tjek regningen eller find ledig tid", icon: "list.bullet.rectangle")
                            }.buttonStyle(.plain)
                        }
                        if openImageStudio != nil {
                            Button {
                                imageHandoff = draft
                                showComposerTools = false
                            } label: { ChatToolRow(title: "Opret billede", detail: "Skab eller redigér et motiv", icon: "photo.badge.plus") }
                                .buttonStyle(.plain)
                        }
                        if openDestination != nil {
                            Button {
                                pendingHubDestination = .video; showComposerTools = false
                            } label: { ChatToolRow(title: "Lav video", detail: "Giv din idé bevægelse", icon: "video") }
                                .buttonStyle(.plain)
                        }
                        Button { pendingMusic = true; showComposerTools = false } label: {
                            ChatToolRow(title: "Skab musik", detail: "En sang eller et remix · iPhone eller PC", icon: "music.note")
                        }.buttonStyle(.plain)
                        if openPrivateStudio != nil {
                            FadedSecondaryButton("Åbn privat chat", icon: "lock.shield") {
                                privateHandoff = true
                                showComposerTools = false
                            }
                        }
                        Button { importingChatDocument = true } label: {
                            ChatToolRow(title: "Filer", detail: "Vedhæft op til fire filer · læses på iPhone", icon: "doc.badge.plus")
                        }.buttonStyle(.plain).disabled(demo || documentImportTask != nil || effectiveReplySource == .pc || effectiveReplySource == .grok)
                        if documentImportTask != nil { ProgressView("Læser filen på iPhone…") }
                        Button { choosingNote = true } label: {
                            ChatToolRow(title: "Vedhæft note", detail: "Brug dine egne ord som kontekst", icon: "note.text")
                        }.buttonStyle(.plain)
                        NavigationLink {
                            ConnectionsView(onChooseNote: effectiveReplySource == .grok ? nil : { excerpt in
                                guard effectiveReplySource != .grok else { return }
                                attachedNote = excerpt
                                noteDestination = effectiveReplySource
                                showComposerTools = false
                            })
                        } label: {
                            ChatToolRow(title: "Dokumenter og forbindelser", detail: "Vælg indhold til samtalen", icon: "paperclip")
                        }
                            .buttonStyle(.plain)
                            .disabled(demo)
                        MusePanel("Flere chatværktøjer", icon: "dial.medium") {
                            additionalComposerControls
                            promptTemplates
                            Button("Vis nyeste besked", systemImage: "arrow.down") {
                                scrollRequest += 1
                                showComposerTools = false
                            }.frame(minHeight: 44)
                            Button("Ryd kladde", role: .destructive) {
                                draft = ""
                                attachedNote = nil
                                removeChatDocument()
                                attachedQuote = nil
                                showComposerTools = false
                            }.frame(minHeight: 44).disabled(draft.isEmpty && attachedNote == nil && attachedQuote == nil && attachedDocument == nil)
                        }
                    }
                }.padding(20)
            }
            .background { FadedBackground() }
            .navigationTitle(choosingNote ? "Vedhæft note" : "Hvad vil du tilføje?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { showComposerTools = false } }
        }
        .presentationDetents(choosingNote ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(palette.background)
        .fileImporter(isPresented: $importingChatDocument, allowedContentTypes: AgentDocumentIndex.localTypes) { result in
            importChatDocument(result)
        }
    }

    private var noteChoices: some View {
        let excerpts = notes.split(whereSeparator: \.isNewline).map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Vælg et uddrag. Det følger næste besked til \(effectiveReplySource.rawValue).").foregroundStyle(palette.secondary)
            if excerpts.isEmpty {
                FadedEmptyState(icon: "note.text", title: "Ingen noter", detail: "Tilføj en note i appen, og prøv igen.")
            } else {
                ForEach(Array(excerpts.prefix(30).enumerated()), id: \.offset) { item in
                    let excerpt = String(item.element.prefix(600))
                    Button {
                        attachedNote = excerpt
                        noteDestination = effectiveReplySource
                        showComposerTools = false
                    } label: {
                        Text(verbatim: excerpt).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.buttonStyle(FadedButtonStyle(kind: .secondary))
                }
            }
            MusePanel("Tilføj en lokal note", icon: "pencil.line") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Skriv en kort note…", text: $newNote, axis: .vertical)
                        .lineLimit(2...5).textFieldStyle(.fadedTask)
                    Button("Gem note på telefonen", action: saveNote)
                        .frame(minHeight: 44)
                        .disabled(newNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newNote.count > 600)
                }.padding(.top, 6)
            }
        }
    }

    private func saveNote() {
        let clean = newNote.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 600 else { return }
        do {
            try MigratedAppData.shared.saveNotes(notes.isEmpty ? clean : clean + "\n" + notes)
            newNote = ""
        } catch { AppDiagnostics.record(error); chatNotice = "Noten kunne ikke gemmes." }
    }

    func finishComposerTools() {
        newNote = ""
        if pendingCamera {
            pendingCamera = false; showChatCamera = true; return
        }
        if pendingMusic {
            pendingMusic = false; showSongStudio = true; return
        }
        if let destination = pendingHubDestination {
            pendingHubDestination = nil
            openDestination?(destination)
            return
        }
        if privateHandoff {
            privateHandoff = false
            goToPrivateStudio()
            return
        }
        guard let imageHandoff else { return }
        self.imageHandoff = nil
        dictation.stop()
        openImageStudio?(imageHandoff)
    }

    private var promptTemplates: some View {
        Menu("Skabeloner") {
            ForEach(PromptExample.examples) { example in
                Button(example.text) {
                    draft = example.text
                    showComposerTools = false
                }
            }
        }.frame(minHeight: 44)
    }

    @ViewBuilder var modelControls: some View {
        if modelsLoading { LoadingSkeleton(label: "Henter modeller…") }
        if let modelsError {
            if api == nil, let reconnectPC {
                FadedDetailText(modelsError)
                FadedSecondaryButton("Forbind til PC", icon: "desktopcomputer", action: reconnectPC)
            } else {
                RetryNotice(message: modelsError) { Task { await loadModels() } }
            }
        }
        if legacyChat { Text("Chat bruger PC’ens standardmodel via v1.").font(.caption) }
        if let live = api as? LiveAPI, !legacyChat {
            NavigationLink {
                PCModelsView(api: live)
                    .onDisappear { Task { await loadModels() } }
            } label: {
                Label("Se hele PC-kataloget", systemImage: "desktopcomputer")
                    .frame(minHeight: 44)
            }
            .disabled(task != nil)
        }
    }

    var aiBoostControls: some View {
        MusePanel("AI Boost · 30 forbedringer", icon: "cpu") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Tone", selection: $aiTone) {
                    ForEach(["Naturlig", "Varm", "Professionel", "Direkte", "Legende"], id: \.self) { Text($0) }
                }
                Picker("Svarlængde", selection: $aiLength) {
                    ForEach(["Meget kort", "Kort", "Mellem", "Grundig"], id: \.self) { Text($0) }
                }
                Picker("Sprog", selection: $aiLanguage) {
                    ForEach(["Dansk", "Engelsk", "Følg beskeden"], id: \.self) { Text($0) }
                }
                Picker("Kreativitet", selection: $aiCreativity) {
                    ForEach(["Præcis", "Balanceret", "Kreativ"], id: \.self) { Text($0) }
                }
                Toggle("Brug punktform", isOn: $aiBullets)
                Toggle("Giv eksempler", isOn: $aiExamples)
                Toggle("Start med et resumé", isOn: $aiSummary)
                Toggle("Slut med næste handling", isOn: $aiActions)
                Toggle("Spørg ved uklarhed", isOn: $aiClarify)
                Toggle("Brug enkelt sprog", isOn: $aiSimple)
                Toggle("Undgå fagsprog", isOn: $aiNoJargon)
                Toggle("Vis trin for trin", isOn: $aiSteps)
                Toggle("Brug tabel ved sammenligning", isOn: $aiTables)
                Toggle("Fortæl når noget er usikkert", isOn: $aiUncertainty)
                Toggle("Nævn et modargument", isOn: $aiCounterpoint)
                Toggle("Vis antagelser", isOn: $aiAssumptions)
                Toggle("Bed om kilder ved research", isOn: $aiSources)
                Toggle("Korte kodekommentarer", isOn: $aiCodeComments)
                Toggle("Bevar præcise navne", isOn: $aiPreserveNames)
                Toggle("Tillad få emojis", isOn: $aiEmojis)
                Toggle("Brug korte overskrifter", isOn: $aiHeadings)
                Toggle("Slut med kontrolspørgsmål", isOn: $aiRecapQuestion)
                Toggle("Foreslå relevante genveje", isOn: $aiSuggestions)
                Toggle("Fremhæv risici", isOn: $aiRisks)
                Toggle("Vis fordele og ulemper", isOn: $aiProsCons)
                Toggle("Lav tjekliste ved opgaver", isOn: $aiChecklist)
                Toggle("Vis klokkeslæt", isOn: $aiTimestamps)
                Toggle("Vis antal ord", isOn: $aiWordCount)
                Toggle("Vis værktøjsaktivitet", isOn: $aiShowTools)
            }.padding(.top, 8)
        }
    }

    func loadModels() async {
        modelsLoading = true
        defer { if !Task.isCancelled { modelsLoading = false } }
        modelsError = nil
        legacyChat = false
        pcEngineOffline = false
        guard let live = api as? LiveAPI else {
            models = []
            pcDefaultModelID = ""
            if !demo { modelsError = "Forbind til din PC i Indstillinger." }
            return
        }
        let target = live.queueTargetID
        do {
            let catalog = try await live.pairedChatCatalog()
            guard (api as? LiveAPI)?.queueTargetID == target else { return }
            guard !Task.isCancelled else { return }
            let available = PCModelSelection.installed(in: catalog).filter(PCModelSelection.usable)
            if !available.isEmpty {
                let hub = try? await live.v2Hub()
                guard !Task.isCancelled, (api as? LiveAPI)?.queueTargetID == target else { return }
                pcEngineOffline = hub?.agents.first(where: { $0.id == "manager" })?.status == .offline
            }
            models = available
            pcDefaultModelID = catalog.default_model_id
            if available.isEmpty { modelsError = "PC’en har ingen tilgængelige chatmodeller." }
        } catch {
            guard !Task.isCancelled, (api as? LiveAPI)?.queueTargetID == target else { return }
            models = []
            pcDefaultModelID = ""
            if let failure = error as? V2Failure, case .http(status: 404, code: _, message: _) = failure {
                legacyChat = true // The API already recorded the original failure.
            } else {
                AppDiagnostics.record(error)
                modelsError = error is V2Failure ? AppErrorPresentation(error).title : "Kunne ikke hente modeller. Tjek forbindelsen til PC’en."
            }
        }
    }
}
