import SwiftUI
import PhoneAgentCore
import UIKit

extension ChatView {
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

    func agentHandoff(_ text: String) -> some View {
        let bots = VillageBot.list(from: MigratedAppData.shared.villageBots)
        return NavigationStack {
            List {
                Section {
                    FadedDetailText("Vælg, hvem der får teksten som en kladde, og ret den før du sender.")
                    if text.unicodeScalars.count > 2_000 {
                        FadedDetailText("De første 2.000 tegn følger med. Hele svaret er stadig i Chat.")
                    }
                    if bots.isEmpty { FadedDetailText("Opret en agent under fanen Agenter først.") }
                    ForEach(bots) { bot in
                        NavigationLink {
                            BotComputerView(bot: bot, roster: bots, api: api as? LiveAPI,
                                            initialPrompt: String(text.unicodeScalars.prefix(2_000)))
                        } label: {
                            Label(bot.name, systemImage: "person.crop.circle")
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

    var chatSettingsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.m) {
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

    func sendStagedPhoto(via route: ResolvedRoute) {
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
        turns.append(ChatTurn(id: id, prompt: question, createdAt: .now, agentOwnerID: owner))
        sentPhotos[id] = photo.data
        stagedPhoto = nil; draft = ""; savedDraft = ""; composerFocused = false
        status = "Undersøger foto og spørgsmål…"; chatNotice = nil
        save(pending: true)
        task = Task {
            defer { status = nil; task = nil; activePhoneTaskID = nil; save() }
            do {
                let result: AgentChatPhotoReply.Result
                if route.source == .phone, owner != VillageBot.lumiID {
                    let model = route.modelID ?? phoneModel
                    let text = try await PhoneAgentCoordinator.shared.respondPhoto(owner: owner, goal: question, data: photo.data,
                        model: model, previousTaskID: previous, hasUserCaption: !outgoing.isEmpty, registered: { taskID in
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
