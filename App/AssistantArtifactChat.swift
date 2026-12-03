import Foundation

extension AgentPhoneChat {
    func handleWorkingRevision(_ message: String, source: Source, model: String) -> Bool {
        guard keepHistory, running == nil, AgentChatPreferences.command(message) == nil else { return false }
        let context = nextDocument.map { AssistantWorkingContext(id: "document:" + $0.id.uuidString, kind: .document,
            title: $0.name, fields: [.init(name: "owner", value: bot.id.uuidString)]) } ?? AssistantContextStore.shared.current
        guard let context, let intent = AssistantRevisionIntent.parse(message, kind: context.kind) else { return false }
        do {
            if context.kind == .image {
                let name = String(context.id.dropFirst(6))
                let parent = (turns + MigratedAppData.shared.regularStudioTurns()).first { $0.imageName == name }?.imageParentName
                switch intent {
                case .edit(let instruction): imageRevision = try .saved(name); draft = instruction; reviseSelectedImage()
                case .previous:
                    guard let parent else { throw AgentWorkspace.Failure.missing }
                    imageRevision = try .saved(parent)
                    AssistantContextStore.shared.publish(.init(id: "image:" + parent, kind: .image, title: "Forrige billede", fields: []))
                    notice = "Den tidligere billedversion er valgt til næste ændring."
                case .compare:
                    guard let parent, StudioImageFiles.savedImage(parent) != nil else { throw AgentWorkspace.Failure.missing }
                    turns.append(PrivateChatTurn(prompt: message, reply: "Billedversionerne er klar til sammenligning.",
                        imageName: name, source: "Versioner", botID: bot.id, imageParentName: parent))
                }
                if case .edit = intent {} else { draft = "" }
                composerFocused = false; return true
            }
            if context.kind == .song || context.kind == .clip {
                running = Task { @MainActor in
                    defer { running = nil }
                    do {
                        artifactRevision = try await AssistantMediaRevision.prepare(context, intent: intent, onPhone: source != .pc)
                        draft = ""; composerFocused = false
                    } catch { notice = error.localizedDescription }
                }
                return true
            }
            if context.kind == .project, intent.isVisualProjectEdit {
                running = Task { @MainActor in
                    defer { running = nil }
                    do { artifactRevision = try await AssistantMediaRevision.prepare(context, intent: intent, onPhone: source != .pc); draft = "" }
                    catch { notice = error.localizedDescription }
                }
                return true
            }
            guard context.kind == .document || context.kind == .project else { return false }
            let selected = try AssistantTextArtifacts.read(context, owner: bot.id, attached: nextDocument)
            let provider: AgentReplyDriver.Provider
            if source == .phone { provider = .phone }
            else if source == .pc, let api { provider = .computer(api) }
            else if source == .composio { provider = .cloud }
            else { throw APIError.offline }
            let turn = PrivateChatTurn(prompt: message, reply: "", source: source.rawValue, botID: bot.id)
            let pendingDocument = nextDocument
            turns.append(turn); draft = ""; nextDocument = nil; composerFocused = false
            running = Task { @MainActor in
                defer { running = nil; notice = nil; saveDraft() }
                do {
                    let text: String
                    switch intent {
                    case .previous: text = try AssistantTextArtifacts.restorePrevious(selected)
                    case .compare:
                        guard let previous = try AssistantTextArtifacts.previous(selected) else { throw AgentWorkspace.Failure.missing }
                        text = AssistantRevisionIntent.comparison(original: previous.text, current: selected.text)
                    case .edit(let instruction):
                        text = try await AssistantTextArtifacts.revise(selected, instruction: instruction, provider: provider,
                            model: model, instructions: OfflineStudio.companionInstructions(for: bot)
                                + AgentChatPreferences.instructions(for: bot.id, question: message)) {
                                notice = $0
                            }
                    }
                    try Task.checkCancellation()
                    if let index = turns.firstIndex(where: { $0.id == turn.id }) { turns[index].reply = text }
                    if let completed = turns.first(where: { $0.id == turn.id }) {
                        let saved = MigratedAppData.shared.regularStudioTurns().filter { $0.id != completed.id }
                        do { try MigratedAppData.shared.saveRegularStudioTurns(saved + [completed]) }
                        catch { if let index = turns.firstIndex(where: { $0.id == turn.id }) { turns[index].reply += "\nHistorikken kunne ikke gemmes." } }
                    }
                } catch {
                    if draft.isEmpty { draft = message }
                    if nextDocument == nil { nextDocument = pendingDocument }
                    if let index = turns.firstIndex(where: { $0.id == turn.id }) {
                        turns[index].reply = Task.isCancelled ? "Stoppet. Originalen er bevaret." : error.localizedDescription
                    }
                }
            }
            return true
        } catch { notice = "Arbejdsvalget kunne ikke åbnes. Vælg resultatet igen. " + error.localizedDescription; return true }
    }
}

extension ChatView {
    func handleWorkingRevision(_ message: String, route: ResolvedRoute) -> Bool {
        guard !demo, task == nil, stagedPhoto == nil, attachedNote == nil, attachedQuote == nil,
              let context = AssistantContextStore.shared.current,
              imageRevision == nil || context.kind == .image,
              let intent = AssistantRevisionIntent.parse(message, kind: context.kind) else { return false }
        do {
            if context.kind == .image {
                let name = String(context.id.dropFirst(6))
                let parent = turns.first { $0.imageName == name }?.imageParentName
                    ?? MigratedAppData.shared.regularStudioTurns().first { $0.imageName == name }?.imageParentName
                switch intent {
                case .edit(let instruction):
                    imageRevision = try .saved(name); draft = instruction; generateChatImage(onPC: route.source == .pc)
                case .previous:
                    guard let parent else { throw AgentWorkspace.Failure.missing }
                    imageRevision = try .saved(parent)
                    AssistantContextStore.shared.publish(.init(id: "image:" + parent, kind: .image, title: "Forrige billede", fields: []))
                    chatNotice = "Den tidligere billedversion er valgt til næste ændring."; draft = ""; savedDraft = ""
                case .compare:
                    guard let parent, StudioImageFiles.savedImage(parent) != nil else { throw AgentWorkspace.Failure.missing }
                    var turn = ChatTurn(prompt: message, createdAt: .now)
                    turn.reply = "Billedversionerne er klar til sammenligning."; turn.imageName = name; turn.imageParentName = parent
                    turns.append(turn); draft = ""; savedDraft = ""; save()
                }
                composerFocused = false; return true
            }
            if context.kind == .song || context.kind == .clip {
                task = Task { @MainActor in
                    defer { task = nil }
                    do {
                        artifactRevision = try await AssistantMediaRevision.prepare(context, intent: intent, onPhone: route.source != .pc)
                        draft = ""; savedDraft = ""; composerFocused = false
                    } catch { chatNotice = error.localizedDescription }
                }
                return true
            }
            if context.kind == .project, intent.isVisualProjectEdit {
                task = Task { @MainActor in
                    defer { task = nil }
                    do { artifactRevision = try await AssistantMediaRevision.prepare(context, intent: intent, onPhone: route.source != .pc); draft = ""; savedDraft = "" }
                    catch { chatNotice = error.localizedDescription }
                }
                return true
            }
            let selected = try AssistantTextArtifacts.read(context, owner: preferenceOwnerID)
            let provider: AgentReplyDriver.Provider
            let model: String
            if route.source == .phone { provider = .phone; model = route.modelID ?? phoneModel }
            else if route.source == .pc, let pc = api as? LiveAPI { provider = .computer(pc); model = route.modelID ?? pcDefaultModelID }
            else if route.source.location == .cloud, route.source != .grok, let id = route.modelID {
                provider = .chatCloud(route.source, api as? LiveAPI); model = id
            }
            else { throw APIError.offline }
            let turn = ChatTurn(prompt: message, createdAt: .now)
            turns.append(turn); draft = ""; savedDraft = ""; composerFocused = false
            task = Task { @MainActor in
                defer { task = nil; status = nil; save() }
                do {
                    let text: String
                    switch intent {
                    case .previous: text = try AssistantTextArtifacts.restorePrevious(selected)
                    case .compare:
                        guard let previous = try AssistantTextArtifacts.previous(selected) else { throw AgentWorkspace.Failure.missing }
                        text = AssistantRevisionIntent.comparison(original: previous.text, current: selected.text)
                    case .edit(let instruction):
                        text = try await AssistantTextArtifacts.revise(selected, instruction: instruction,
                            provider: provider, model: model, instructions: "Svar på brugerens sprog.\n"
                                + AgentChatPreferences.instructions(for: preferenceOwnerID, question: message)) { status = $0 }
                    }
                    try Task.checkCancellation()
                    if let index = turnIndex(turn.id) { turns[index].reply = text; turns[index].source = route.source.rawValue; turns[index].replyModelID = model }
                } catch {
                    if draft.isEmpty { draft = message; savedDraft = message }
                    if let index = turnIndex(turn.id) { turns[index].notice = Task.isCancelled ? "Stoppet. Originalen er bevaret." : error.localizedDescription }
                }
            }
            return true
        } catch { chatNotice = "Arbejdsvalget kunne ikke åbnes. Vælg resultatet igen. " + error.localizedDescription; return true }
    }
}
