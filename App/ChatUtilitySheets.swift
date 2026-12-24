import SwiftUI
import PhoneAgentCore
import UIKit

// Use exactly the agent chat's intent grammar. A mention, a question or a
// quotation is not permission to move content between two conversations.
enum ChatInstagramPolicy {
    static func request(_ prompt: String) -> AgentChatAction.Kind? {
        guard prompt.localizedCaseInsensitiveContains("instagram") else { return nil }
        return AgentInstagramIntent.match(AgentActionIntent.normalize(prompt))
    }

    static func refusal(_ kind: AgentChatAction.Kind, prompt: String, demo: Bool, privateChat: Bool,
                        photo: Bool, otherAttachment: Bool) -> String? {
        guard !demo, !privateChat else { return "Brug en almindelig chat uden for demoen til Instagram." }
        guard !AssistantPreferenceSemantics.sensitive(prompt) else {
            return "Fjern koder og private loginoplysninger, før du deler med en AI."
        }
        guard prompt.count <= 1_200 else { return "Forkort beskeden til højst 1.200 tegn. Kladden er bevaret." }
        guard !otherAttachment else { return "Brug kun din besked og eventuelt ét foto til Instagram. Kladden er bevaret." }
        if photo, case .instagramPost = kind { return nil }
        return photo ? "Fjern fotoet først. Det kan kun bruges til et opslag." : nil
    }

    static func eligible(_ roster: [VillageBot], main: UUID) -> [VillageBot] {
        let groups = Dictionary(grouping: roster, by: \.id)
        return roster.filter { $0.id != VillageBot.lumiID && $0.id != main && groups[$0.id]?.count == 1 }
    }
}

struct ChatInstagramHandoff: Identifiable {
    let id = UUID()
    let session: UUID
    let owner: UUID
    let prompt: String
    let photo: ChatView.DroppedPhoto?
}

@MainActor private struct ChatInstagramChooser: View {
    let request: ChatInstagramHandoff
    let api: LiveAPI?
    let stillCurrent: () -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [VillageBot] = []
    @State private var selected: VillageBot?
    @State private var confirmed: VillageBot?
    @State private var problem: String?

    var body: some View {
        if let confirmed {
            AgentPhoneChat(bot: confirmed, api: api, startsOnPhone: true,
                           instagramPrompt: request.prompt, instagramPhoto: request.photo?.data)
                .id(confirmed.id)
        } else {
            NavigationStack {
                List {
                    Section("Din besked") {
                        Text(request.prompt)
                        if let photo = request.photo {
                            Image(uiImage: photo.preview).resizable().scaledToFit()
                                .frame(maxHeight: 180).accessibilityLabel("Foto til opslaget")
                        }
                        FadedDetailText("Kun det viste indhold kopieres til den valgte AI på iPhone. Din samtale bliver her. Udgivelse og planlægning kræver en separat godkendelse.")
                    }
                    Section("Vælg en AI") {
                        if choices.isEmpty, problem == nil {
                            FadedDetailText("Opret en AI under Agenter først. Din kladde bliver her.")
                        }
                        ForEach(choices) { bot in
                            Button {
                                selected = bot
                                problem = nil
                            } label: {
                                HStack {
                                    Image(systemName: selected?.id == bot.id ? "checkmark.circle.fill" : "circle")
                                    Text(bot.name)
                                    Spacer()
                                    Text(String(bot.id.uuidString.prefix(8))).font(.caption.monospaced())
                                }.frame(minHeight: 44)
                            }
                            .accessibilityAddTraits(selected?.id == bot.id ? .isSelected : [])
                        }
                        if let problem { Text(problem) }
                    }
                    if let selected {
                        Button {
                            confirm(selected)
                        } label: {
                            Label(request.photo == nil ? "Kopiér besked til \(selected.name)" :
                                    "Kopiér besked og foto til \(selected.name)", systemImage: "iphone")
                                .frame(minHeight: 44)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background { FadedBackground() }
                .navigationTitle("Instagram")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } } }
            }
            .onAppear { reload() }
        }
    }

    private func reload() {
        do {
            choices = ChatInstagramPolicy.eligible(try MigratedAppData.shared.loadBots().get(), main: ChatView.mainPreferenceOwnerID)
            problem = nil
        } catch {
            choices = []
            problem = "AI’erne kunne ikke hentes. Luk og prøv igen. Kladden er bevaret."
        }
    }

    private func confirm(_ candidate: VillageBot) {
        guard stillCurrent() else {
            selected = nil
            choices = []
            problem = "Samtalen eller kladden er ændret. Luk og prøv igen."
            return
        }
        reload()
        guard let bot = choices.first(where: { $0.id == candidate.id && $0.name == candidate.name }) else {
            selected = nil
            if problem == nil { problem = "AI’en er ændret eller fjernet. Vælg igen." }
            return
        }
        confirmed = bot
    }
}

extension ChatView {
    private var hasOtherInstagramInput: Bool {
        attachedDocument != nil || imageRevision != nil || attachedNote != nil || attachedQuote != nil
    }

    func presentInstagramHandoffIfNeeded(_ message: String) -> Bool {
        guard let kind = ChatInstagramPolicy.request(message) else { return false }
        guard task == nil, !photoImportBusy, !dictation.active else {
            chatNotice = "Vent til den aktuelle opgave er klar."
            return true
        }
        if let warning = ChatInstagramPolicy.refusal(kind, prompt: message, demo: demo,
                                                    privateChat: preferenceOwnerID == VillageBot.lumiID,
                                                    photo: stagedPhoto != nil, otherAttachment: hasOtherInstagramInput) {
            chatNotice = warning
            return true
        }
        composerFocused = false
        instagramRequest = .init(session: sessionID, owner: preferenceOwnerID, prompt: message, photo: stagedPhoto)
        return true
    }

    func instagramHandoff(_ request: ChatInstagramHandoff) -> some View {
        ChatInstagramChooser(request: request, api: api as? LiveAPI) {
            !demo && !ownerNeedsSelection && !hasOtherInstagramInput && !photoImportBusy &&
            task == nil && documentImportTask == nil && instagramRequest?.id == request.id &&
            sessionID == request.session && preferenceOwnerID == request.owner &&
            stagedPhoto?.id == request.photo?.id && draft.trimmingCharacters(in: .whitespacesAndNewlines) == request.prompt
        }
    }

    func importChatDocument(_ result: Result<URL, any Error>) {
        guard task == nil, documentImportTask == nil else { return }
        let destination = effectiveReplySource, owner = preferenceOwnerID, session = sessionID
        documentImportTask = Task {
            defer { documentImportTask = nil }
            do {
                let url = try result.get()
                let worker = Task.detached(priority: .userInitiated) { try AgentDocumentIndex.ingest(url, resumeDocumentFor: owner) }
                let document = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard sessionID == session, preferenceOwnerID == owner, task == nil else { throw CancellationError() }
                if attachedDocument != nil, documentDestination != destination || documentOwnerID != owner {
                    throw PhoneAgentError.invalid("Fjern den vedhæftede fil før du skifter AI eller forbindelse til nye filer.")
                }
                let combined = try AgentDocument.chatAttachment(adding: [document], to: attachedDocument)
                attachedDocument = combined
                attachedDocumentCount = combined.chatFileCount ?? 1
                documentDestination = destination; documentOwnerID = owner
                AssistantContextStore.shared.clear() // The explicit new material replaces a stale media-selection hint, not its saved work.
                chatNotice = combined.readingNotice; showComposerTools = false
            } catch is CancellationError { }
            catch let error as CocoaError where error.code == .userCancelled { }
            catch { chatNotice = error.localizedDescription }
        }
    }

    func removeChatDocument() {
        attachedDocument = nil; attachedDocumentCount = 0; documentDestination = nil; documentOwnerID = nil
    }

    func everydayTools(close: @escaping () -> Void) -> some View {
        EverydayToolsView(api: demo ? nil : api as? LiveAPI, showAppleApps: !demo, draftTitle: "Brug i chat") { text in
            let existing = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            let contextSize = transportMessage.unicodeScalars.count - existing.unicodeScalars.count
            guard task == nil, !dictation.active,
                  let updated = EverydayDraft.appending(text, to: draft, limit: 2_000 - contextSize) else { return false }
            draft = updated
            close()
            return true
        }
    }

    func agentHandoff(_ input: AgentTaskDraft) -> some View {
        let bots = VillageBot.list(from: MigratedAppData.shared.villageBots)
        let excerpt = String(input.text.unicodeScalars.prefix(2_000))
        return NavigationStack {
            List {
                Section("Teksten der kan deles") {
                    Text(verbatim: excerpt).textSelection(.enabled)
                    if input.text.unicodeScalars.count > 2_000 {
                        FadedDetailText("De første 2.000 tegn følger med. Hele svaret er stadig i Chat.")
                    }
                    FadedDetailText("Kun denne tekst følger med. Ingen filer, tilladelser, tidligere beskeder eller opgaver deles.")
                }
                Section("Vælg modtager") {
                    if bots.isEmpty { FadedDetailText("Opret en agent under fanen Agenter først.") }
                    ForEach(bots) { bot in
                        let label = bots.contains(where: { $0.id != bot.id && $0.name == bot.name }) ?
                            bot.name + " · " + String(bot.id.uuidString.prefix(6)) : bot.name
                        NavigationLink {
                            List {
                                Section("Kladde til \(label)") {
                                    Text(verbatim: excerpt).textSelection(.enabled)
                                    FadedDetailText("Du kan rette kladden i arbejdsrummet, før du selv sender den.")
                                }.museRowSurface()
                                Section {
                                    NavigationLink {
                                        let current = VillageBot.list(from: MigratedAppData.shared.villageBots)
                                        if !demo, sessionID == input.session, preferenceOwnerID == input.owner,
                                           !ownerNeedsSelection, agentScopedTurns.contains(where: { $0.id == input.turn }),
                                           let target = current.first(where: { $0.id == bot.id && $0.name == bot.name }) {
                                            BotComputerView(bot: target, roster: current, api: api as? LiveAPI,
                                                            initialPrompt: excerpt, demo: false, startsOnPhone: true)
                                        } else {
                                            FadedDetailText("Samtalen eller modtageren er ændret. Vælg svaret og modtageren igen.")
                                        }
                                    } label: {
                                        Label("Del som kladde med \(label)", systemImage: "checkmark.circle")
                                            .frame(minHeight: 44)
                                    }
                                }.museRowSurface()
                            }.musePageSurface()
                            .navigationTitle("Bekræft deling")
                        } label: {
                            Label(label, systemImage: "person.crop.circle")
                        }.frame(minHeight: 44)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { FadedBackground() }
            .navigationTitle("Opgave til agent")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { agentTaskDraft = nil } }
            }
        }
    }

    func headerButton(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(label, systemImage: icon, action: action)
            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            .help(label)
    }

    func openComposerSettings() {
        composerFocused = false
        showChatSettings = true
    }

    // Kilde/SwiftUI/ContextMeter.swift. Reuse the real, destination-scoped history
    // builder only while this sheet is open, never on a keystroke in the composer.
    var historyBudgetSheet: some View {
        let prompt = transportMessage(for: .phone)
        let scoped = permittedHistory(for: .phone)
        let history = phoneHistory(for: prompt, from: scoped, local: true)
        let cost = history.reduce(0) { $0 + $1.prompt.unicodeScalars.count + $1.reply.unicodeScalars.count + 24 }
        let usage = ChatHistoryBudget(message: prompt.unicodeScalars.count, history: cost, capacity: 3_000)
        return NavigationStack {
            List {
                Section("Tekst til den lokale model") {
                    LabeledContent("Anslået andel", value: usage.share.formatted(.percent.precision(.fractionLength(0))))
                    ProgressView(value: usage.share).tint(usage.warning ? palette.coralText : palette.iris)
                    LabeledContent("Besked og citater", value: usage.message.formatted())
                    LabeledContent("Historik med adskillelser", value: usage.history.formatted())
                    LabeledContent("Ledig plads", value: max(0, usage.capacity - usage.history - usage.message).formatted())
                    Text("Estimat i tegn før afsendelse. Rammen på 3.000 tegn gælder tidligere chat og din besked. Filer, opgaver og modelinstruktioner behandles særskilt.")
                        .font(.footnote).foregroundStyle(palette.secondary)
                }
                Section("Historik · \(history.count) tidligere svar med") {
                    Toggle("Kun de to seneste svar", isOn: $compactLocalHistory)
                        .disabled(task != nil)
                    Text("Telefonen forkorter lange svar automatisk. Dit valg gælder her, til du skifter samtale eller AI. Beskeder og gemte opgaver bevares.")
                        .font(.footnote).foregroundStyle(palette.secondary)
                }
            }
            .scrollContentBackground(.hidden).background { FadedBackground() }
            .navigationTitle("Samtalens kontekst").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { showContextBudget = false } } }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: compactLocalHistory) { phonePromptCache = PhonePromptCache() }
    }

    var chatSettingsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.m) {
                    if !demo {
                        chatModelSelectionButton
                        AssistantJobsView(owner: preferenceOwnerID, api: api as? LiveAPI,
                                          taskID: activePhoneTaskID ?? agentScopedTurns.last?.phoneTaskID)
                        AssistantContextBadge(context: workingContext(for: effectiveReplySource))
                    }
                    StatsBar(turns: turns.count, streaming: task != nil)
                    if effectiveReplySource == .pc { modelControls }
                    if !demo {
                        NavigationLink { MobileCloudConnections(api: api as? LiveAPI) } label: {
                            Label("Administrer Cloud-tjenester", systemImage: "cloud").frame(minHeight: 44)
                        }
                    }
                    voiceControls
                    aiBoostControls
                    if demo { Text("Demotilstand · Ingen rigtige job").font(.headline) }
                    if let pc = api as? LiveAPI, !demo {
                        NavigationLink {
                            PCServiceLookupView(api: pc, service: .web, onUse: nil)
                        } label: {
                            Label("Søg på nettet via PC’en", systemImage: "magnifyingglass")
                                .frame(minHeight: 44)
                        }
                    }
                    Toggle("Vis kun favoritter", isOn: $favoritesOnly)
                    ShareLink(item: conversationText) {
                        Label("Eksportér samtale", systemImage: "square.and.arrow.up")
                            .frame(minHeight: 44)
                    }.disabled(turns.isEmpty)
                }
                .padding(FadedSpacing.edge)
            }
            .background { FadedBackground() }
            .navigationTitle("Chatindstillinger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Luk") { showChatSettings = false }
                }
            }
        }
    }

    func acceptDroppedPhotos(_ items: [StudioPhotoInput]) -> Bool {
        guard task == nil, droppedPhoto == nil, stagedPhoto == nil else { return false }
        guard items.count == 1, let photo = items.first, let preview = UIImage(data: photo.data) else {
            if items.count > 1 { chatNotice = "Træk ét billede ad gangen." }
            return false
        }
        dictation.stop()
        composerFocused = false
        stagedPhoto = DroppedPhoto(data: photo.data, preview: preview)
        return true
    }

    func analyzeStagedPhoto() {
        guard task == nil, let stagedPhoto else { return }
        composerFocused = false
        droppedPhoto = stagedPhoto
        self.stagedPhoto = nil
    }

    func sendStagedPhoto(via dispatch: PhoneDispatch) {
        let route = dispatch.route
        guard route.source.location != .cloud else {
            chatNotice = "Vælg iPhone eller PC til fotoanalyse."; return
        }
        guard !demo, task == nil, !dictation.active, let photo = stagedPhoto,
              transportMessage(for: route.source).count <= 2_000 else { return }
        let pc = route.source == .pc ? api as? LiveAPI : nil
        guard route.source != .pc || pc != nil else {
            chatNotice = "Forbind PC’en, eller vælg iPhone for at sende fotoet."; return
        }
        let original = draft
        let outgoing = transportMessage(for: route.source)
        let question = outgoing.isEmpty ? "Beskriv billedet." : outgoing
        let compose = photoComposer(question: question, route: route)
        let id = UUID(), session = sessionID, owner = preferenceOwnerID
        let previous = agentScopedTurns.last?.phoneTaskID
        var turn = ChatTurn(id: id, prompt: question, createdAt: .now, agentOwnerID: owner)
        if route.source == .phone, owner != VillageBot.lumiID {
            turn.source = "Telefon"
            turn.replyModelID = route.modelID ?? phoneModel
        }
        turns.append(turn)
        sentPhotos[id] = photo.data
        stagedPhoto = nil; draft = ""; savedDraft = ""; composerFocused = false
        status = "Undersøger foto og spørgsmål…"; chatNotice = nil
        inFlightAutoRoute = route.automatic
        save(pending: true)
        task = Task {
            defer { status = nil; task = nil; activePhoneTaskID = nil; inFlightAutoRoute = nil; save() }
            do {
                let result: AgentChatPhotoReply.Result
                if route.source == .phone, owner != VillageBot.lumiID {
                    let model = route.modelID ?? phoneModel
                    let text = try await PhoneAgentCoordinator.shared.respondPhoto(owner: owner, goal: question, data: photo.data,
                        model: model, previousTaskID: previous, hasUserCaption: !outgoing.isEmpty,
                        imageReaderID: dispatch.imageReaderID, observedBy: { name in
                            guard sessionID == session, let index = turnIndex(id) else { return }
                            turns[index].imageReader = name
                        }, registered: { taskID in
                        registerPhoneTask(taskID, in: id)
                    })
                    result = .init(text: text, source: "iPhone", model: model)
                } else {
                    result = try await AgentChatPhotoReply.answer(photo.data, question: question,
                    agent: "FadedAI", language: aiLanguage.lowercased().hasPrefix("en") ? "en-US" : "da-DK",
                    pc: pc, preferredModel: route.source == .phone ? (route.modelID ?? phoneModel) : phoneModel,
                    compose: compose)
                }
                try Task.checkCancellation()
                guard sessionID == session, let index = turns.firstIndex(where: { $0.id == id }) else { return }
                turns[index].reply = result.text
                turns[index].source = result.source == "PC" ? "PC" : result.source == "Cloud" ? route.source.rawValue : "Telefon"
                turns[index].replyModelID = result.model
                recordPhoneOutcome(dispatch, index: index)
                attachedNote = nil; attachedQuote = nil
                completedReplies += 1
            } catch {
                guard sessionID == session else { return }
                if let index = turnIndex(id), turns[index].phoneTaskID != nil {
                    turns[index].notice = "Åbn den gemte opgave for at se resultatet eller fortsætte."
                    return
                }
                turns.removeAll { $0.id == id }; sentPhotos[id] = nil
                stagedPhoto = photo
                if draft.isEmpty { draft = original; savedDraft = original }
                chatNotice = Task.isCancelled ? "Stoppet. Foto og spørgsmål er bevaret." :
                    "Fotoet kunne ikke analyseres. Foto og spørgsmål er bevaret. " + AppErrorPresentation(error).title
            }
        }
    }

    func attachPhotoExcerpt(_ excerpt: String) {
        guard task == nil else { return }
        attachedNote = excerpt
        noteDestination = effectiveReplySource
        chatNotice = "Tekstuddraget er vedhæftet. Det sendes først, når du trykker Send."
    }}
