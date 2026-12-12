// Chat send, streaming and dispatch to the selected inference source.

import Foundation
import PhoneAgentCore
import SwiftUI
import CastBrowserFeature

enum ChatHandoff {
    static func completed(_ turns: [ChatTurn]) -> [ChatTurn] {
        turns.filter { $0.notice == nil && $0.imageRequest != true && AgentReplyDriver.isConversationText($0.reply) }
    }

    /// The paired API accepts 2,000 scalars. Keep the new question intact and include
    /// recent exchanges that its existing session could not have seen on another engine.
    static func pcMessage(_ message: String, turns: [ChatTurn]) -> String {
        let heading = "\n\nTidligere i denne samtale:\n"
        var space = min(1_300, 2_000 - message.unicodeScalars.count - heading.unicodeScalars.count)
        var blocks = [String]()
        for turn in completed(turns).suffix(4).reversed() {
            guard turn.source != "PC", space >= 65 else { break }
            let budget = space - 24
            let questionSize = min(turn.prompt.unicodeScalars.count, budget / 2, 220)
            let excerpt = PhoneModels.ChatExchange(prompt: turn.prompt, reply: turn.reply)
                .excerpt(promptLimit: questionSize, replyLimit: min(440, budget - questionSize))
            let block = "Bruger: " + excerpt.prompt + "\nSvar: " + excerpt.reply
            blocks.append(block)
            space -= block.unicodeScalars.count + 1
        }
        return blocks.isEmpty ? message : message + heading + blocks.reversed().joined(separator: "\n")
    }
}

extension ChatView.ReplySource {
    /// Also used for follow-up tool calls so a shared model name cannot select another account.
    @MainActor func cloudReply(model: String, messages: [[String: String]], live: LiveAPI?) async throws -> (text: String, modelID: String?) {
        let safeMessages = messages.map { message in
            var safe = message
            if let live, let content = message["content"] { safe["content"] = live.redactChat(content, complete: true) }
            return safe
        }
        switch self {
        case .openAI, .anthropic:
            let result = try await DirectCloudAccounts.shared.reply(provider: self == .openAI ? .openAI : .anthropic,
                                                                    model: model, messages: safeMessages)
            return (result.text, result.modelID)
        case .openrouter:
            let result = try await OpenRouterCloud.reply(model: model, messages: safeMessages)
            return (result.text, result.modelID)
        case .nvidia: return (try await NvidiaCloud.reply(model: model, messages: safeMessages), model)
        case .composio: return (try await ComposioCloud.reply(model: model, messages: safeMessages), model)
        default: throw APIError.input
        }
    }
}

extension ChatView {
    private func responsePreferences(for question: String? = nil) -> [String] {
        var rules = ["tone=\(aiTone)", "længde=\(aiLength)", "sprog=\(aiLanguage)", "kreativitet=\(aiCreativity)"]
        let flags: [(Bool, String)] = [
            (aiBullets, "punktform"), (aiExamples, "eksempler"), (aiSummary, "kort resumé først"),
            (aiActions, "næste handling til sidst"), (aiClarify, "spørg ved uklarhed"),
            (aiSimple, "enkelt sprog"), (aiNoJargon, "intet unødigt fagsprog"), (aiSteps, "trin for trin"),
            (aiTables, "tabel ved sammenligning"), (aiUncertainty, "markér usikkerhed"),
            (aiCounterpoint, "ét modargument"), (aiAssumptions, "vis antagelser"),
            (aiSources, "kilder ved research"), (aiCodeComments, "korte kodekommentarer"),
            (aiPreserveNames, "bevar præcise navne"), (aiEmojis, "få emojis"),
            (aiHeadings, "korte overskrifter"), (aiRecapQuestion, "kontrolspørgsmål til sidst"),
            (aiSuggestions, "relevante genveje"), (aiRisks, "fremhæv risici"),
            (aiProsCons, "fordele og ulemper"), (aiChecklist, "tjekliste ved opgaver")
        ]
        rules.append(contentsOf: flags.filter { $0.0 }.map { $0.1 })
        let remembered = AgentChatPreferences.instructions(for: preferenceOwnerID, question: question ?? draft)
        if !remembered.isEmpty { rules.append(remembered) }
        return rules
    }

    private func enhancedPrompt(_ message: String, preferences: [String]) -> String {
        let prefix = "\n\n[Svarpræferencer: "
        let suffix = "]"
        let available = 2000 - message.unicodeScalars.count - prefix.unicodeScalars.count - suffix.unicodeScalars.count
        guard available > 0 else { return message }
        let settings = preferences.joined(separator: "; ").unicodeScalars.prefix(available)
        return message + prefix + String(settings) + suffix
    }

    private func phoneHistory(for message: String, from scoped: [ChatTurn]) -> [PhoneModels.ChatExchange] {
        let eligible = ChatHandoff.completed(scoped)
        let exchanges: [PhoneModels.ChatExchange] = AgentReplyQuality.distinctHistoryIndices(eligible.map(\.reply), limit: 6)
            .map { eligible[$0] }
            .map { PhoneModels.ChatExchange(prompt: $0.prompt, reply: $0.reply) }
        return PhoneModels.ChatExchange.recent(exchanges, for: message)
    }

    var agentScopedTurns: [ChatTurn] {
        turns.filter { AgentWorkProjection.permitsHistory(owner: preferenceOwnerID, recordedOwner: $0.agentOwnerID,
            taskID: $0.phoneTaskID, tasks: PhoneAgentCoordinator.shared.records, legacyOwner: Self.mainPreferenceOwnerID) }
    }

    var transportMessage: String { transportMessage(for: effectiveReplySource) }

    func workingContext(for source: ReplySource) -> AssistantWorkingContext? {
        let selection = AssistantContextStore.shared
        guard let current = selection.current, current.available(to: preferenceOwnerID) else { return nil }
        guard source == .phone || (source.location == .cloud && source != .grok),
              imageRevision == nil, let turn = agentScopedTurns.last, let id = turn.phoneTaskID else {
            return current
        }
        let taskTurn = turn.createdAt ?? PhoneAgentCoordinator.shared.records.first { $0.id == id && $0.owner == preferenceOwnerID }?.updated
        return selection.current(selectedAfter: taskTurn ?? .distantFuture)
    }

    func transportMessage(for destination: ReplySource) -> String {
        var message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let attachedNote, noteDestination == destination { message += "\n\nVedhæftet note til kontekst:\n" + attachedNote }
        if let attachedQuote, quoteDestination == destination { message += "\n\nCitat fra et tidligere svar til kontekst:\n" + attachedQuote }
        return message
    }

    func send() { send(via: nil) }

    func send(via requested: ResolvedRoute?) {
        guard !ownerNeedsSelection else { chatNotice = "Vælg en AI til samtalen først."; return }
        let route = requested ?? resolvedRoute
        if documentImportTask != nil { chatNotice = "Vent til filen er læst, før du sender opgaven."; return }
        // Check the exact first line that will be sent, even after leading
        // blank lines from paste or dictation are removed.
        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let isMethod = AgentSkillLibrary.hasPhoneMethod(message)
        if isMethod {
            do {
                guard !demo, imageRevision == nil else { chatNotice = "Afslut demoen eller billedredigeringen først."; return }
                _ = try PhoneAgentCoordinator.checkedPhoneMethod(goal: message, owner: preferenceOwnerID,
                    onPhone: route.source == .phone, hasMaterial: attachedDocument != nil || stagedPhoto != nil || attachedNote != nil || attachedQuote != nil)
            } catch { chatNotice = error.localizedDescription; return }
        }
        if !isMethod, attachedDocument == nil, handleSongJob(draft.trimmingCharacters(in: .whitespacesAndNewlines)) { return }
        if !isMethod, stagedPhoto == nil, imageRevision == nil, attachedNote == nil, attachedQuote == nil, attachedDocument == nil,
           handlePreference(draft.trimmingCharacters(in: .whitespacesAndNewlines)) { return }
        if !isMethod, attachedDocument == nil, handleWorkingRevision(draft.trimmingCharacters(in: .whitespacesAndNewlines), route: route) { return }
        if attachedDocument != nil {
            guard imageRevision == nil, stagedPhoto == nil else { chatNotice = "Send fil og foto hver for sig i samme samtale."; return }
            guard route.source == documentDestination, preferenceOwnerID == documentOwnerID else {
                chatNotice = "Filen er valgt til en anden AI eller forbindelse. Vælg den igen, eller fjern vedhæftningen før du skifter."; return
            }
            guard route.source != .pc, route.source != .grok else { chatNotice = "Vælg iPhone eller en tilsluttet Cloud-tjeneste til filopgaven."; return }
        }
        if imageRevision != nil {
            guard route.source == .phone || route.source == .pc else {
                chatNotice = "Vælg iPhone eller PC for at redigere billedet."
                return
            }
            generateChatImage(onPC: route.source == .pc)
            return
        }
        if stagedPhoto != nil { sendStagedPhoto(via: requested ?? resolvedRoute); return }
        dictation.stop()
        let originalDraft = draft
        let hasSharedMaterial = attachedNote != nil || attachedQuote != nil || attachedDocument != nil
        let previousTurn = agentScopedTurns.last
        let goal = (isMethod || hasSharedMaterial) ? message : AgentChatIntent.lookupGoal(message,
            previousPrompt: previousTurn?.prompt, previousReply: previousTurn?.reply)
        let intent = AgentChatIntent.classify(goal, hasSharedMaterial: hasSharedMaterial)
        let conversationOnly = !isMethod && intent == .conversation
        var outgoing = transportMessage(for: route.source)
        if goal != message && !hasSharedMaterial { outgoing = goal }
        if !isMethod, !demo, task == nil, attachedNote == nil, attachedQuote == nil, attachedDocument == nil,
           let request = FilmPlaybackRequest.parse(message) {
            draft = ""; savedDraft = ""; composerFocused = false
            CastLibraryBridge.play(request)
            return
        }
        if !isMethod, route.source != .pc, route.automatic != nil, PhoneModels.shouldUseLiteModel,
           ModelRouter.intent(for: message) == .cardCollection {
            chatNotice = "Kortsamlingen ligger på PC’en. Vælg PC manuelt for at spørge den."
            return
        }
        if !demo, route.source == .phone, !PhoneModels.isReady(route.modelID ?? phoneModel) {
            chatNotice = "Telefonmodellen er ikke klar. Din kladde bliver gemt."
            return
        }
        if !isMethod, !demo, !conversationOnly, (route.source == .phone || route.source == .pc), attachedNote == nil, attachedQuote == nil, attachedDocument == nil {
            outgoing = workingContext(for: route.source)?.append(to: outgoing) ?? outgoing
        }
        guard task == nil, !message.isEmpty, outgoing.unicodeScalars.count <= 2000,
              canSend(to: route, explicit: requested != nil) else { return }
        let source = route.source
        let phoneReplyModel = route.modelID ?? phoneModel
        let pcReplyModel = route.modelID ?? pcDefaultModelID
        let usesLegacyPC = legacyChat
        let document = attachedDocument, fileDestination = documentDestination, fileOwner = documentOwnerID, fileCount = attachedDocumentCount
        let sourceText = document?.phoneAgentContext ?? ""
        let agentPrompt = outgoing + (sourceText.isEmpty ? "" : "\n\n" + sourceText)
        let phoneNote = source == .phone && noteDestination == .phone ? attachedNote : nil
        let phoneQuote = source == .phone && quoteDestination == .phone ? attachedQuote : nil
        let messagePassages = (document?.passages.map(\.text) ?? []) +
            [noteDestination == source ? attachedNote : nil, quoteDestination == source ? attachedQuote : nil].compactMap { $0 }
        let routeGrok = source == .grok && !demo
        let scoped = agentScopedTurns.filter {
            AgentWorkProjection.permitsTaskContext($0.phoneTaskID, owner: preferenceOwnerID,
                destination: source == .phone ? nil : source.rawValue, tasks: PhoneAgentCoordinator.shared.records)
        }
        let collectionQuestion = message.lowercased().hasPrefix("kortsamling:")
        let toolbox = source == .grok || demo || conversationOnly || intent == .clarifyWeather ? nil : sharedToolbox(original: goal, source: source)
        let toolRules = toolbox.map { AgentLocalTool.instructions + $0.instructions } ?? ""
        let preferences = responsePreferences()
        let modelPreferences = preferences + (toolRules.isEmpty ? [] : [toolRules])
        let modelMessage = source == .pc && !collectionQuestion
            ? enhancedPrompt(ChatHandoff.pcMessage(outgoing, turns: scoped), preferences: preferences) : outgoing
        clearPCFallbackAction()
        if source == .pc && canQueuePC, let address = pcTargetAddress {
            queuePCMessage(message, outgoing: modelMessage, address: address, modelID: route.modelID)
            return
        }
        let history = phoneHistory(for: outgoing, from: scoped)
        let cloudMessages = routeGrok ? grokMessages(endingWith: outgoing, history: history) : []
        sourceExcerpt = routeGrok || attachedNote != nil ? nil : localReference(for: message)
        attachedNote = nil
        attachedQuote = nil
        removeChatDocument()
        chatNotice = nil
        draft = ""
        savedDraft = ""
        searchSteps = []
        streamedText = ""
        responseDuration = nil
        let owner = preferenceOwnerID
        let previousPhoneTask = goal == message ? agentScopedTurns.last?.phoneTaskID : nil
        let turn = ChatTurn(prompt: message, createdAt: .now, agentOwnerID: owner, attachedFileName: document?.name)
        turns.append(turn)
        let turnID = turn.id
        status = "Venter på svar…"
        let input = ChatRequest(message: modelMessage, session_id: sessionID)
        inFlightAutoRoute = route.automatic
        activePCReplyTarget = source == .pc ? (api as? LiveAPI)?.queueTargetID : nil
        save(pending: true)
        let startedAt = ContinuousClock.now
        task = Task {
            defer {
                status = nil
                task = nil
                inFlightAutoRoute = nil
                activePCReplyTarget = nil
                activePhoneTaskID = nil
                save()
            }
            do {
                if demo {
                    status = "Demo · Finder et testklip…"
                    try await Task.sleep(for: .milliseconds(600))
                    guard let index = turnIndex(turnID) else { return }
                    turns[index].reply = "Jeg fandt et testklip. "
                    try await Task.sleep(for: .milliseconds(600))
                    if let current = turnIndex(turnID) { turns[current].reply += "Demoen starter ikke et video-job." }
                } else if !isMethod, intent == .clarifyWeather {
                    if let index = turnIndex(turnID) { turns[index].reply = AgentChatIntent.weatherQuestion }
                } else {
                    switch source {
                    case .phone:
                        if !conversationOnly && (owner != VillageBot.lumiID || document != nil) {
                            let reply = try await PhoneAgentCoordinator.shared.respond(owner: owner, goal: goal,
                                prompt: agentPrompt, model: phoneReplyModel, history: history, previousTaskID: previousPhoneTask,
                                messagePassages: messagePassages, sharedFile: document != nil, filePassages: document?.agentSharedPassages ?? [], registered: { id in
                                    registerPhoneTask(id, in: turnID)
                                })
                            if let current = turnIndex(turnID) { turns[current].reply = reply; turns[current].replyModelID = phoneReplyModel }
                        } else {
                            try await answerOnPhone(outgoing, original: message, history: history, preferences: modelPreferences,
                                                    modelID: phoneReplyModel, turnID: turnID, conversationOnly: conversationOnly)
                        }
                    case .pc: try await answerOnPC(input, modelID: pcReplyModel, usesLegacy: usesLegacyPC, turnID: turnID,
                        prompt: outgoing, original: goal, history: history, preferences: preferences, toolbox: toolbox, intent: intent)
                    case .grok: try await answerOnGrok(cloudMessages, turnID: turnID)
                    case .openrouter, .nvidia, .composio, .openAI, .anthropic:
                        if !conversationOnly && (owner != VillageBot.lumiID || document != nil || source == .nvidia) {
                            let reply = try await PhoneAgentCoordinator.shared.respond(owner: owner, goal: goal,
                                prompt: agentPrompt, model: route.modelID ?? "", history: history, cloud: source, previousTaskID: previousPhoneTask,
                                messagePassages: messagePassages, sharedFile: document != nil, filePassages: document?.agentSharedPassages ?? [], registered: { id in
                                    registerPhoneTask(id, in: turnID)
                                })
                            if let current = turnIndex(turnID) { turns[current].reply = reply; turns[current].replyModelID = route.modelID }
                            break
                        }
                        try await answerOnCloud(route, message: outgoing, history: history, preferences: modelPreferences, turnID: turnID)
                    }
                    try Task.checkCancellation()
                    // The coordinator and modern PC driver already completed their
                    // tool loop. Never reinterpret a delivered artifact as a new call.
                    let needsLegacyToolLoop = source == .pc ? usesLegacyPC
                        : (owner == VillageBot.lumiID && document == nil && source != .grok && source != .nvidia)
                    if needsLegacyToolLoop, let toolbox, let index = turnIndex(turnID), AgentReplyDriver.isToolPayload(turns[index].reply) {
                        let provider: AgentReplyDriver.Provider
                        if source == .pc {
                            guard let live = api as? LiveAPI else {
                                turns[index].reply = "Denne PC-forbindelse understøtter ikke appværktøjer. Intet værktøj er kørt."
                                return
                            }
                            provider = .computer(live)
                        }
                        else if source == .phone { provider = .phone }
                        else { provider = .chatCloud(source, api as? LiveAPI) }
                        let chosen = switch source {
                        case .phone: phoneReplyModel
                        case .pc: turns[index].replyModelID ?? pcReplyModel
                        default: route.modelID ?? ""
                        }
                        let driver = AgentReplyDriver(provider: provider, model: chosen, toolRuntime: toolbox)
                        let result = try await driver.finishTools(first: turns[index].reply, prompt: outgoing, original: message,
                            instructions: "Svar på dansk. " + modelPreferences.joined(separator: ", "), history: history)
                        try Task.checkCancellation()
                        if let current = turnIndex(turnID) { turns[current].reply = safeText(result, complete: true) }
                    }
                }
                try Task.checkCancellation()
                if let index = turnIndex(turnID), turns[index].notice == nil {
                    guard !turns[index].reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw PhoneModelError.emptyResponse
                    }
                    completedReplies += 1
                    let elapsed = startedAt.duration(to: ContinuousClock.now).components.seconds
                    responseDuration = (turnID, Int(clamping: elapsed))
                    if chatVisible && chatScenePhase == .active && voiceMode && !dictation.active {
                        speak(turns[index].reply, turnID: turnID)
                    }
                }
            } catch {
                let cancelled = Task.isCancelled || error is CancellationError
                if !cancelled { AppDiagnostics.record(error) }
                if let index = turnIndex(turnID) {
                    let hasPartial = !turns[index].reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if cancelled { turns[index].notice = turns[index].notice ?? "Modtagelsen er stoppet." }
                    else if let issue = error as? AgentReplyQuality.Failure { turns[index].notice = issue.errorDescription }
                    else if source == .phone && !demo {
                        turns[index].notice = PhoneModels.replyFailureMessage(error, modelID: phoneReplyModel, hasPartial: hasPartial)
                    } else if case PhoneModelError.emptyResponse = error {
                        turns[index].notice = "Modellen afsluttede uden at skrive et svar."
                    } else {
                        turns[index].notice = source == .pc ? pcChatFailure(error, turnID: turnID) : AppErrorPresentation(error).title
                    }
                    let registered = turns[index].phoneTaskID != nil
                    if !registered, source == .phone, !demo, !hasPartial, draft.isEmpty, attachedNote == nil, attachedQuote == nil {
                        draft = originalDraft
                        savedDraft = originalDraft
                        if let phoneNote { attachedNote = phoneNote; noteDestination = .phone }
                        if let phoneQuote { attachedQuote = phoneQuote; quoteDestination = .phone }
                    }
                    if !registered, let document, attachedDocument == nil, !hasPartial {
                        attachedDocument = document; documentDestination = fileDestination; documentOwnerID = fileOwner; attachedDocumentCount = fileCount
                        if draft.isEmpty { draft = originalDraft; savedDraft = originalDraft }
                    }
                }
            }
        }
    }

    func turnIndex(_ id: UUID) -> Int? { turns.firstIndex { $0.id == id } }

    func registerPhoneTask(_ id: UUID, in turnID: UUID) {
        guard let index = turnIndex(turnID) else { return }
        activePhoneTaskID = id
        turns[index].phoneTaskID = id
        save(pending: true)
    }

    @MainActor func generateChatImage(onPC: Bool) {
        let original = draft
        let prompt = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let revision = imageRevision
        guard !demo, task == nil, !dictation.active, !prompt.isEmpty else { return }
        if stagedPhoto != nil || attachedNote != nil || attachedQuote != nil || attachedDocument != nil {
            chatNotice = "Fjern vedhæftninger, før du bruger teksten til et billede."
            return
        }
        guard prompt.count <= (onPC || revision != nil ? 1_000 : 2_000) else {
            chatNotice = "Forkort din billedbeskrivelse."
            return
        }
        let model: StudioImageModel? = if onPC {
            nil
        } else if revision != nil {
            StudioImageModel.fluxKlein.isInstalled ? .fluxKlein : nil
        } else {
            StudioImageModel(rawValue: chatImageModel).flatMap { $0.isInstalled ? $0 : nil }
                ?? StudioImageModel.allCases.first(where: \.isInstalled)
        }
        let pc = api as? LiveAPI
        if onPC && pc == nil {
            chatNotice = "Forbind PC’en for at bruge dens billedmodel."
            return
        }
        if !onPC && model == nil {
            chatNotice = "Hent en billedmodel til iPhone under Lokale modeller → Billeder."
            composerFocused = false
            showPhoneModelSetup = true
            return
        }
        let source = onPC ? "PC" : "Telefon"
        let id = UUID()
        let directory = StudioImageFiles.library
        let destination = StudioImageFiles.destination(in: directory)
        turns.append(ChatTurn(id: id, prompt: prompt, source: source, createdAt: .now,
                              replyModelID: onPC ? nil : model?.id, imageName: destination.lastPathComponent,
                              imageParentName: revision?.name, imageRequest: true))
        draft = ""
        savedDraft = ""
        composerFocused = false
        status = onPC ? "PC’en laver dit billede…" : "iPhone laver dit billede…"
        chatNotice = nil
        responseDuration = nil
        searchSteps = []
        streamedText = ""
        save(pending: true)
        task = Task {
            defer { status = nil; task = nil; save() }
            do {
                try StudioImageFiles.prepare(directory)
                let file = try LocalFileStore.safeWriteURL(destination, within: directory)
                var saved = false
                defer { if !saved { try? FileManager.default.removeItem(at: file) } }
                if let revision {
                    let data = try await ChatImageRevision.render(revision, instruction: prompt, api: onPC ? pc : nil)
                    try LocalFileStore.writeBytes(data, to: file, within: directory)
                } else if onPC, let pc {
                    let data = try await pc.v2GenerateImage(prompt: prompt)
                    try Task.checkCancellation()
                    try LocalFileStore.writeBytes(data, to: file, within: directory)
                } else if let model {
                    try await LocalCompute.run(minimumMiB: model.minimumWorkingMemoryMiB, label: "Billede i chatten") {
                        let thermal = ProcessInfo.processInfo.thermalState
                        guard thermal != .serious, thermal != .critical else { throw StudioImageInterruption.heat }
                        _ = try await StudioImageGeneration.render(model: model, prompt: prompt,
                                                                   seed: UInt32.random(in: 1...UInt32.max), destination: file)
                    }
                } else {
                    throw PhoneModelError.unavailable
                }
                try Task.checkCancellation()
                try AssistantMediaCheck.image(at: file)
                status = "Ser resultatet igennem…"
                let visual = await AssistantVisualReview.image(try Data(contentsOf: file, options: .mappedIfSafe),
                    before: revision?.bytes, instruction: prompt, api: onPC ? pc : nil)
                guard let index = turnIndex(id) else { return }
                turns[index].reply = (revision == nil ? "Billede klar." : "Ny version klar. Originalen er bevaret.") + "\n\n" + visual
                if imageRevision == revision { imageRevision = nil }
                saved = true
                AssistantContextStore.shared.publish(.init(id: "image:" + file.lastPathComponent, kind: .image,
                    title: revision == nil ? "Nyt billede" : "Ny billedversion", fields: []))
                completedReplies += 1
            } catch {
                if let index = turnIndex(id) {
                    turns[index].imageName = nil
                    if Task.isCancelled || error is CancellationError {
                        turns[index].notice = "Billedgenereringen blev stoppet."
                    } else if case .heat? = error as? StudioImageInterruption {
                        turns[index].notice = "iPhone er varm. Vent til den er kølet af, og prøv igen."
                    } else {
                        turns[index].notice = onPC
                            ? "PC’en kunne ikke lave billedet. Tjek PC-forbindelsen og ComfyUI."
                            : "iPhone kunne ikke lave billedet. Tjek modellen og ledig plads, og prøv igen."
                    }
                }
                if draft.isEmpty { draft = original; savedDraft = original }
            }
        }
    }

    private func queuePCMessage(_ prompt: String, outgoing: String, address: String, modelID: String?) {
        guard canQueuePC, pcTargetAddress == address, let pcQueueTargetID else { return }
        do {
            let entry = try PCChatOutbox().enqueue(address: address, targetID: pcQueueTargetID, prompt: prompt,
                                                   message: outgoing, sessionID: sessionID, modelID: modelID)
            turns.append(ChatTurn(id: entry.id, prompt: entry.prompt, notice: "Venter på PC", source: "PC", createdAt: entry.createdAt))
            attachedNote = nil
            attachedQuote = nil
            draft = ""
            savedDraft = ""
            composerFocused = false
            save()
            chatNotice = "Beskeden venter i udbakken til denne PC."
            reloadOutbox()
        } catch PCChatOutbox.Failure.full {
            AppDiagnostics.record(PCChatOutbox.Failure.full)
            chatNotice = "Udbakken er fuld. Fjern en besked, og prøv igen."
        } catch {
            AppDiagnostics.record(error)
            chatNotice = "Beskeden kunne ikke gemmes i udbakken. Din kladde er bevaret."
        }
    }

    func sourceIcon(_ source: String?) -> String {
        if source?.contains("Composio") == true || source?.contains("NVIDIA") == true || source == "OpenRouter"
            || source == DirectCloudProvider.openAI.title || source == DirectCloudProvider.anthropic.title { return "cloud" }
        return switch source ?? "" {
        case "Telefon": "iphone"
        case GrokAPI.sourceLabel: "cloud"
        default: "desktopcomputer"
        }
    }

    private func answerOnCloud(_ route: ResolvedRoute, message: String, history: [PhoneModels.ChatExchange],
                               preferences: [String], turnID: UUID) async throws {
        guard let index = turnIndex(turnID) else { return }
        guard let model = route.modelID, !model.isEmpty else { throw APIError.input }
        let label = route.source.rawValue
        turns[index].source = label
        status = label + " · Venter på svar…"
        var messages = [["role": "system", "content": "Svar efter brugerens sprogønske. " + preferences.joined(separator: ", ")]]
        for exchange in history {
            messages.append(["role": "user", "content": exchange.prompt])
            messages.append(["role": "assistant", "content": exchange.reply])
        }
        messages.append(["role": "user", "content": message])
        let result = try await route.source.cloudReply(model: model, messages: messages, live: api as? LiveAPI)
        try Task.checkCancellation()
        if let current = turnIndex(turnID) {
            turns[current].reply = safeText(result.text, complete: true)
            turns[current].replyModelID = result.modelID
        }
    }

    func phoneModelLabel(for id: String) -> String {
        PhoneModels.textModelName(id)
    }

    func replyAttribution(for turn: ChatTurn) -> String {
        let source = turn.source ?? "AI"
        if turn.imageRequest == true {
            if let id = turn.replyModelID, let model = StudioImageModel(rawValue: id) {
                return "\(source) · \(model.title)"
            }
            return "\(source) · Billedgenerering"
        }
        guard let id = turn.replyModelID else {
            return turn.source == nil ? source : "\(source) · Model ikke oplyst"
        }
        let name = switch source {
        case "Telefon": phoneModelLabel(for: id)
        case "PC": models.first { $0.id == id }?.label ?? id
        default: id
        }
        return "\(source) · \(name)"
    }

    private func grokMessages(endingWith message: String, history: [PhoneModels.ChatExchange]) -> [GrokAPI.Message] {
        let context = history.flatMap { exchange in
            [GrokAPI.Message(role: .user, content: exchange.prompt),
             GrokAPI.Message(role: .assistant, content: exchange.reply)]
        }
        return (context + [GrokAPI.Message(role: .user, content: message)]).map {
            GrokAPI.Message(role: $0.role, content: (api as? LiveAPI)?.redactChat($0.content, complete: true) ?? $0.content)
        }
    }

    private func answerOnGrok(_ messages: [GrokAPI.Message], turnID: UUID) async throws {
        guard let index = turnIndex(turnID) else { return }
        turns[index].source = GrokAPI.sourceLabel
        status = "Grok · Venter på svar…"
        let modelID = try await GrokAPI.reply(input: messages) { output in
            await MainActor.run {
                guard !Task.isCancelled, let index = turnIndex(turnID) else { return }
                streamedText = output
                turns[index].reply = safeText(output, complete: true)
            }
        }
        if let index = turnIndex(turnID) { turns[index].replyModelID = modelID }
    }

    private func answerOnPhone(_ message: String, original: String, history: [PhoneModels.ChatExchange], preferences: [String],
                               modelID: String, turnID: UUID, conversationOnly: Bool = false) async throws {
        guard let index = turnIndex(turnID) else { return }
        turns[index].source = "Telefon"
        turns[index].replyModelID = modelID
        status = "Telefon · Forbereder svar…"
        if conversationOnly {
            let driver = AgentReplyDriver(provider: .phone, model: modelID)
            let answer = try await driver.respond(to: message, original: original,
                instructions: AgentModelContract.plainConversation + "\n" + preferences.joined(separator: "\n"),
                history: history, usesTools: false, showsPartialText: false, conversationOnly: true) { _ in }
            try Task.checkCancellation()
            if let current = turnIndex(turnID) { turns[current].reply = safeText(answer, complete: true) }
            return
        }
        let instructions = PhonePromptCache.instructions + " " + preferences.joined(separator: ", ") + "."
        let scope = PhonePromptCache.Scope(sessionID: sessionID, cache: phonePromptCache)
        let prior = agentScopedTurns.filter { $0.id != turnID && $0.imageRequest != true && $0.notice == nil }.suffix(3).map(\.reply)
        for attempt in 0..<2 {
            var candidate = ""
            let rules = attempt == 0 ? instructions : AgentReplyQuality.repairInstructions(original: instructions)
            try await PhoneModels.reply(modelID: modelID, prompt: message, instructions: rules, history: history,
                                        prefixCache: attempt == 0 ? scope : nil) { answer in
                guard !Task.isCancelled, let index = turnIndex(turnID) else { return }
                candidate = answer
                if attempt == 0 {
                    turns[index].reply = safeText(answer)
                    streamedText = answer
                }
            }
            try Task.checkCancellation()
            let completed = safeText(candidate, complete: true)
            guard !completed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PhoneModelError.emptyResponse }
            let toolCall = AgentLocalTool.requests(candidate) != nil
            let repeats = !toolCall && AgentReplyQuality.needsRepair(completed, previous: prior, prompt: original,
                                                                   previousPrompt: history.last?.prompt)
            if !repeats && (attempt == 0 || !toolCall) {
                if let index = turnIndex(turnID) {
                    turns[index].reply = completed
                    streamedText = candidate
                }
                return
            }
            if let index = turnIndex(turnID) { turns[index].reply = "" }
            streamedText = ""
            status = "Retter et gentaget svar…"
        }
        throw AgentReplyQuality.Failure.repeated
    }

    private func answerOnPC(_ input: ChatRequest, modelID: String?, usesLegacy: Bool, turnID: UUID,
                            prompt: String, original: String, history: [PhoneModels.ChatExchange], preferences: [String],
                            toolbox: AssistantToolRuntime?, intent: AgentChatIntent) async throws {
        guard let index = turnIndex(turnID) else { return }
        guard let api else {
            turns[index].notice = "Denne besked kræver en model, der er klar. Forbind til PC’en, eller vælg en lokal model i Indstillinger."
            return
        }
        turns[index].source = "PC"
        status = "PC · Venter på svar…"
        if let live = api as? LiveAPI, !usesLegacy {
            // The legacy container behind /v2/chat keeps only 800 characters and
            // mixes history with instructions. Reuse agent chat's paired endpoint:
            // role-separated history, selected PC model, bounded app-tool runtime.
            guard let modelID else { throw APIError.input }
            let rules = try AgentModelContract.chatInstructions(preferences: preferences,
                tools: intent == .conversation ? "" : AgentLocalTool.instructions + (toolbox?.instructions ?? ""))
            let driver = AgentReplyDriver(provider: .computer(live), model: modelID, toolRuntime: toolbox,
                onActivity: { step in status = "PC · " + step })
            let answer = try await driver.respond(to: prompt, original: original, instructions: rules,
                history: history, usesTools: toolbox != nil, showsPartialText: true,
                conversationOnly: intent == .conversation, requiresPublicSource: intent == .publicLookup) { partial in
                    guard !Task.isCancelled, let current = turnIndex(turnID) else { return }
                    turns[current].reply = safeText(partial)
                }
            try Task.checkCancellation()
            if let current = turnIndex(turnID) {
                turns[current].reply = safeText(answer, complete: true)
                turns[current].replyModelID = modelID
            }
            pcEngineOffline = false
        } else {
            await run(api, input: input, turnID: turnID)
        }
    }

    private func run(_ api: any ChatAPI, input: ChatRequest, turnID: UUID) async {
        do {
            try await api.chat(input) { event in
                await MainActor.run {
                    guard !Task.isCancelled, let index = turnIndex(turnID) else { return }
                    receive(type: event.type, content: event.content, index: index)
                }
            }
            try Task.checkCancellation()
        } catch {
            AppDiagnostics.record(error)
            guard let index = turnIndex(turnID) else { return }
            turns[index].notice = Task.isCancelled ? "Modtagelsen er stoppet. Et job kan stadig køre."
                : pcChatFailure(error, turnID: turnID)
        }
    }

    private func pcChatFailure(_ error: Error, turnID: UUID) -> String {
        let problem: (code: String?, message: String?)
        if case .http(503, let code, let message)? = error as? V2Failure {
            problem = (code, message)
        } else if case .http(503, let body)? = error as? APIError {
            problem = (body?.code, body?.message)
        } else {
            problem = (nil, nil)
        }
        if problem.code?.uppercased() == "DEPENDENCY_MISSING" {
            busyPCTurn = turnID
            let reason = problem.message?.lowercased() ?? ""
            if reason.contains("assistant container") || reason.contains("agent container") {
                pcEngineOffline = true
                return pcEngineOfflineMessage
            }
            if reason.contains("model") {
                return "PC’en kan ikke indlæse den valgte model. Tjek Ollama på PC’en, eller vælg en anden PC-model."
            }
            return "PC’en mangler en tjeneste til chat. Start FadedAI og Ollama på PC’en, og prøv igen."
        }
        if let busy = pcBusyMessage(error) {
            busyPCTurn = turnID
            return busy
        }
        return AppErrorPresentation(error).title
    }

    private func receive(type: String, content: String, index: Int) {
        switch type {
        case "tool_status":
            let step: String = switch content {
            case "Waiting for the one model slot.": "Venter på, at PC’ens modelplads bliver ledig."
            case "Preparing the selected model.": "PC’en gør modellen klar."
            case "Reading process status.": "Tjekker PC’ens status."
            case "Looking up local documents.": "Søger i lokale dokumenter på PC’en."
            case "Writing inside the workspace folder.": "Tjekker anmodningen om en filændring."
            case "Writing the reply from the local model.": "PC’en skriver svaret."
            case "The assistant container did not confirm the model.": "PC’en kunne ikke gøre modellen klar."
            case "The assistant container did not answer.": "PC’ens chatmotor svarede ikke."
            case "The assistant container refused the chat.": "PC’ens chatmotor afviste forespørgslen."
            case let message where message.hasPrefix("Search the public web with only the sanitized question."):
                "PC’en søger på nettet."
            case let message where message.hasPrefix("List clip file names and modification times"):
                "Tjekker kliplisten på PC’en."
            case let message where message.hasPrefix("Call the host video API only when"):
                "Tjekker videoanmodningen."
            default: safeText(content)
            }
            guard !step.isEmpty else { return }
            status = step
            if searchSteps.last != step {
                searchSteps.append(step)
                if searchSteps.count > 30 { searchSteps.removeFirst() }
                save(pending: true)
            }
        case "text":
            streamedText += content
            turns[index].reply = safeText(streamedText)
        case "done":
            turns[index].reply = safeText(streamedText, complete: true)
        default: break
        }
    }

    func safeText(_ text: String, complete: Bool = false) -> String {
        let safe = (api as? LiveAPI)?.redactChat(text, complete: complete) ?? text
        if safe.contains("Traceback (most recent call last)") { return "PC’en sendte en intern fejl." }
        return safe.replacingOccurrences(of: #"(?i)(?:\b[A-Z]:[\\/]|\\\\)[^\r\n`"<>]+"#,
                                         with: "[filsti skjult]", options: .regularExpression)
    }
}
