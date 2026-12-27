// Chat send, streaming and dispatch to the selected inference source.

import Foundation
import PhoneAgentCore
import SwiftUI
import CastBrowserFeature

enum ChatHandoff {
    /// Only a new, ordinary Auto request on this phone may change specialists.
    /// In particular, "try this model" while Auto is on is still a manual turn.
    static func canSpecialize(onPhone: Bool, automatic: Bool, explicit: Bool, demo: Bool,
                              companion: Bool, lowPower: Bool) -> Bool {
        onPhone && automatic && !explicit && !demo && !companion && !lowPower
    }

    /// Attribute feedback to the exact local answer, never to the model that
    /// happens to be selected when a previous conversation is reopened.
    static func feedbackModel(_ turn: ChatTurn, owner: UUID) -> String? {
        guard turn.source == "Telefon", turn.agentOwnerID == owner, turn.branchSource == nil,
              turn.imageRequest != true, turn.notice == nil, !turn.reply.isEmpty,
              turn.specialistRole != nil, let model = turn.replyModelID, !model.isEmpty else { return nil }
        return model
    }

    static func isCompleted(_ turn: ChatTurn) -> Bool {
        turn.mediaJobID == nil && turn.notice == nil && turn.imageRequest != true && AgentReplyDriver.isConversationText(turn.reply)
    }

    static func completed(_ turns: [ChatTurn]) -> [ChatTurn] {
        turns.filter(isCompleted)
    }

    /// A courtesy does not become an assignment, or erase the assignment
    /// immediately before it. Never skip a question, a branch, or an error.
    static func beforeThanks(in turns: [ChatTurn], owner: UUID) -> ChatTurn? {
        var skipped = false
        for turn in turns.suffix(3).reversed() {
            guard turn.agentOwnerID == owner, turn.source == "Telefon", turn.branchSource == nil,
                  turn.imageRequest != true, turn.notice == nil, !turn.reply.isEmpty else { return nil }
            if turn.phoneTaskID != nil { return skipped ? turn : nil }
            guard turn.imageName == nil, turn.mediaJobID == nil, turn.attachedFileName == nil,
                  AgentContinuation.isIndependentGreeting(turn.prompt, hasSharedMaterial: false),
                  turn.prompt.range(of: #"\b(?:tak|thanks|thank you)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            else { return nil }
            skipped = true
        }
        return nil
    }

    /// Adapted from SwiftKilde/Historik.Sidechat. Fork at the selected turn,
    /// not the end of the session. Only copy completed, owner-scoped text.
    /// A task that disappeared or still awaits a decision is never flattened.
    static func branch(_ scoped: [ChatTurn], through turnID: UUID, owner: UUID,
                       taskSources: [UUID: String], local: String) -> [ChatTurn]? {
        guard let end = scoped.firstIndex(where: { $0.id == turnID }) else { return nil }
        var result: [ChatTurn] = []
        var remaining = 80_000
        for turn in scoped[...end].reversed() {
            guard result.count < 20 else { break }
            let source = turn.phoneTaskID.flatMap { taskSources[$0] }
            guard turn.agentOwnerID == nil || turn.agentOwnerID == owner,
                  turn.phoneTaskID == nil || source != nil,
                  turn.notice == nil, turn.imageRequest != true, turn.imageName == nil, turn.mediaJobID == nil,
                  AgentReplyDriver.isConversationText(turn.reply) else {
                if turn.id == turnID { return nil }
                continue
            }
            let size = turn.prompt.utf16.count + turn.reply.utf16.count
            guard size <= remaining else {
                if result.isEmpty { return nil }
                break
            }
            remaining -= size
            result.append(ChatTurn(prompt: turn.prompt, reply: turn.reply, source: source ?? turn.source,
                                   createdAt: turn.createdAt, replyModelID: turn.replyModelID,
                                   agentOwnerID: owner, branchSource: turn.branchSource ?? source ?? turn.source ?? local))
        }
        return Array(result.reversed())
    }

    /// The paired API accepts 2,000 scalars. Keep the new question intact and include
    /// recent exchanges that its existing session could not have seen on another engine.
    static func pcMessage(_ message: String, turns: [ChatTurn]) -> String {
        let heading = "\n\nTidligere i denne samtale:\n"
        var space = min(1_300, 2_000 - message.unicodeScalars.count - heading.unicodeScalars.count)
        var blocks = [String]()
        for turn in completed(turns).suffix(4).reversed() {
            guard (turn.source != "PC" || turn.branchSource == "PC"), space >= 65 else { break }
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

extension ChatTurn {
    /// Read the same durable result shown in the live bubble after resuming.
    /// Keep the saved revisions intact. Only the latest turn per task feeds
    /// model context, and only under the existing owner and provider rules.
    static func replayHistory(_ turns: [ChatTurn], tasks: [AgentRecord], owner: UUID,
                              main: UUID, destination: String, local: String, status: String) -> [ChatTurn] {
        let index = AgentWorkProjection.HistoryIndex(tasks)
        let latest = turns.reduce(into: [UUID: UUID]()) { result, turn in
            if let id = turn.phoneTaskID { result[id] = turn.id }
        }
        var records: [UUID: AgentRecord] = [:]
        for task in tasks where task.owner == owner && latest[task.id] != nil {
            records[task.id] = task
        }
        return turns.compactMap { turn -> ChatTurn? in
            guard turn.mediaJobID == nil, turn.source != status,
                  index.permitsHistory(owner: owner, recordedOwner: turn.agentOwnerID,
                                       taskID: turn.phoneTaskID, legacyOwner: main),
                  turn.permitsReplay(to: destination, local: local),
                  index.permitsTaskContext(turn.phoneTaskID, owner: owner,
                                           destination: destination == local ? nil : destination) else { return nil }
            guard let id = turn.phoneTaskID else { return turn }
            guard latest[id] == turn.id, let task = records[id], turn.branchSource == nil else { return nil }
            // A pending task still carries its ID for a follow-up, never an old
            // denial, a partial answer or deleted evidence as a finished reply.
            var live = turn
            if task.state == .completed, task.deletedResults.isEmpty, !task.hasUncertainChange {
                live.reply = task.answer
                live.notice = nil
            } else {
                live.reply = ""
            }
            return live
        }
    }
}

extension ChatView {
    /// A snapshot for one send. A model change does not change the stored
    /// session choice or grant the selected model any extra tools or history.
    struct PhoneDispatch {
        let route: ResolvedRoute
        let role: PhoneSpecialistRole?
        var imageReaderID: String? = nil
        var localReviewerID: String? = nil
        var localPartnerID: String? = nil
    }

    // Count only material explicitly attached to this local turn. Cap the
    // count at the context threshold and never classify document contents.
    private var phoneAttachmentSize: Int {
        var size = 0
        if noteDestination == .phone, let attachedNote { size += attachedNote.unicodeScalars.prefix(1_001).count }
        if quoteDestination == .phone, let attachedQuote { size += attachedQuote.unicodeScalars.prefix(1_001).count }
        if documentDestination == .phone, documentOwnerID == preferenceOwnerID, let attachedDocument {
            for passage in attachedDocument.passages {
                if size > 1_000 { break }
                size += passage.text.unicodeScalars.prefix(1_001 - size).count
            }
        }
        return size
    }

    func phoneDispatch(_ proposed: ResolvedRoute, explicit: Bool, text: String,
                       agent: Bool, photo: Bool = false, lookup: Bool = false,
                       personalLookup: Bool = false) -> PhoneDispatch? {
        guard ChatHandoff.canSpecialize(onPhone: proposed.source == .phone && routeChoice.location == .phone,
                                       automatic: routeChoice.usesAuto && proposed.automatic != nil,
                                       explicit: explicit, demo: demo,
                                       companion: preferenceOwnerID == VillageBot.lumiID,
                                       lowPower: proposed.source == .phone && PhoneModels.shouldUseLiteModel)
        else { return PhoneDispatch(route: proposed, role: nil) }
        // Classify only the user's instruction. Never rank using quoted notes,
        // document contents, a page, or the result returned by another tool.
        let role = PhoneSpecialistRole.dispatch(text: text, agent: agent, lookup: lookup, personalLookup: personalLookup)
        let process = ProcessInfo.processInfo
        let conserve = chatEffort == .quick || process.isLowPowerModeEnabled ||
            process.thermalState == .serious || process.thermalState == .critical
        let ready = phoneRoutingCandidates.filter {
            $0.location == .phone && $0.ready && ($0.id != "apple" || PhoneModels.appleSupportsChat)
        }
        guard let selection = PhoneSpecialistRouter.select(role: role, text: text, candidates: ready,
                                                           fallback: proposed.automatic, conserve: conserve,
                                                           thorough: chatEffort.checksWork,
                                                           additionalScalars: phoneAttachmentSize),
              ready.contains(where: { $0.id == selection.candidate.id }),
              selection.candidate.location == .phone, !selection.candidate.id.isEmpty else {
            chatNotice = PhoneSpecialistRouter.overrideID(for: role) == nil
                ? "Ingen lokal model er klar til opgaven. Vælg en model, eller hent en på iPhone."
                : "Dit faste valg til \(role.title.lowercased()) er ikke klar. Tjek modellen i Modelcenter, eller vælg Auto for rollen."
            return nil
        }
        var result = PhoneDispatch(route: .init(source: .phone, modelID: selection.candidate.id,
                                                automatic: selection), role: role)
        if !photo, agent, let reviewer = PhoneSpecialistRouter.overrideID(for: .review),
           reviewer != selection.candidate.id {
            guard ready.contains(where: { $0.id == reviewer }), PhoneModels.isReady(reviewer) else {
                chatNotice = "Dit faste valg til kontrol er ikke klar. Tjek modellen i Modelcenter, eller vælg Auto for kontrol."
                return nil
            }
            result.localReviewerID = reviewer
        } else if !photo, agent, !conserve,
                  let partner = PhoneSpecialistRouter.partner(for: selection.candidate.id, role: role,
                                                             candidates: ready) {
            result.localPartnerID = partner
            if chatEffort.checksWork || role == .research || role == .review {
                result.localReviewerID = partner
            }
        }
        if photo {
            let readers = ready.filter(\.acceptsImages)
            if let vision = PhoneSpecialistRouter.select(role: .vision, text: text, candidates: readers, fallback: nil),
               readers.contains(where: { $0.id == vision.candidate.id }) {
                result.imageReaderID = vision.candidate.id
            } else if PhoneSpecialistRouter.overrideID(for: .vision) != nil {
                chatNotice = "Din valgte billedmodel er ikke klar. Tjek den i Modelcenter, eller vælg Auto for billeder."
                return nil
            }
        }
        return result
    }

    /// Pending consent, a question, or a pause is neither a success nor a
    /// model failure. A tool receipt only counts in the current revision.
    func recordPhoneOutcome(_ dispatch: PhoneDispatch, index: Int) {
        let turn = turns[index]
        guard let role = dispatch.role, let model = dispatch.route.modelID,
              turn.source == "Telefon", turn.agentOwnerID == preferenceOwnerID,
              turn.replyModelID == model, turn.notice == nil, !turn.reply.isEmpty else { return }
        let outcome: PhoneSpecialistOutcome
        if let id = turn.phoneTaskID {
            guard let task = PhoneAgentCoordinator.shared.records.first(where: { $0.id == id && $0.owner == preferenceOwnerID }),
                  task.cloudProvider == nil, task.model == model, task.state == .completed,
                  task.chatResult == turn.reply else { return }
            if task.currentReceipts.contains(where: { !$0.verified }) {
                outcome = .toolFailure
            } else {
                outcome = task.resultsChecked && !task.currentReceipts.isEmpty ? .verified : .delivered
            }
        } else {
            outcome = .delivered
        }
        turns[index].specialistRole = role.rawValue
        turns[index].autoModelReason = dispatch.route.automatic?.reason
        PhoneSpecialistRouter.record(role: role, modelID: model, outcome: outcome, eventID: turn.id.uuidString)
    }

    func recordPhoneFailure(_ dispatch: PhoneDispatch, turnID: UUID, error: Error) {
        guard !Task.isCancelled, !(error is CancellationError), let role = dispatch.role,
              let model = dispatch.route.modelID else { return }
        // Storage errors, missing permissions, and a stopped task do not tell
        // us anything about the quality of this model.
        guard dispatch.imageReaderID == nil else { return }
        switch error {
        case is AgentReplyQuality.Failure, is PhoneAgentGenerationError, PhoneModelError.emptyResponse:
            break
        default: return
        }
        PhoneSpecialistRouter.record(role: role, modelID: model, outcome: .failed, eventID: turnID.uuidString)
    }

    private func responsePreferences(for question: String? = nil) -> [String] {
        let request = question ?? draft
        let useWishes = !demo && !ownerNeedsSelection && PhoneAgentToolAccess.allowed("memory_search", owner: preferenceOwnerID)
        let preference = useWishes ? AgentChatPreferences.responseLanguage(for: preferenceOwnerID, request: request) : nil
        let language = preference.map { $0 == "en" ? "Engelsk" : "Dansk" } ?? aiLanguage
        var rules = ["tone=\(aiTone)", "længde=\(aiLength)", "sprog=\(language)", "kreativitet=\(aiCreativity)"]
        if chatEffort != .automatic { rules.insert(chatEffort.instruction, at: 0) }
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
        let remembered = useWishes ? AgentChatPreferences.instructions(for: preferenceOwnerID, question: request) : ""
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

    func phoneHistory(for message: String, from scoped: [ChatTurn], local: Bool) -> [PhoneModels.ChatExchange] {
        // Kilde/LokalKontekst.seneste: start at the newest turn and stop
        // once the original window is full, preserving order and eligibility.
        let limit = local ? 20 : 6
        let recent = ChatHistoryBudget.newest(scoped, limit: limit, eligible: ChatHandoff.isCompleted)
        let candidates = ChatHistoryBudget.window(recent, compact: local && compactLocalHistory)
        let exchanges = AgentReplyQuality.distinctHistoryIndices(candidates.map(\.reply), limit: limit)
            .map { PhoneModels.ChatExchange(prompt: candidates[$0].prompt, reply: candidates[$0].reply) }
        return PhoneModels.ChatExchange.recent(exchanges, for: message)
    }

    var historyIndex: AgentWorkProjection.HistoryIndex {
        AgentWorkProjection.HistoryIndex(turns.contains { $0.phoneTaskID != nil } ? PhoneAgentCoordinator.shared.records : [])
    }

    var agentScopedTurns: [ChatTurn] {
        let index = historyIndex
        let owner = preferenceOwnerID
        return turns.filter { index.permitsHistory(owner: owner, recordedOwner: $0.agentOwnerID,
            taskID: $0.phoneTaskID, legacyOwner: Self.mainPreferenceOwnerID) }
    }

    func permittedHistory(for source: ReplySource) -> [ChatTurn] {
        ChatTurn.replayHistory(turns.filter { $0.source != PhoneServiceAccess.helpSource }, tasks: turns.contains { $0.phoneTaskID != nil } ? PhoneAgentCoordinator.shared.records : [],
                               owner: preferenceOwnerID, main: Self.mainPreferenceOwnerID, destination: source.rawValue,
                               local: ReplySource.phone.rawValue, status: PhoneServiceAccess.statusSource)
    }

    var transportMessage: String { transportMessage(for: effectiveReplySource) }

    func workingContext(for source: ReplySource) -> AssistantWorkingContext? {
        let selection = AssistantContextStore.shared
        guard let current = selection.current, current.available(to: preferenceOwnerID) else { return nil }
        guard source == .phone || (source.location == .cloud && source != .grok), imageRevision == nil
        else { return current }
        let scoped = agentScopedTurns
        let prior = source == .phone ? ChatHandoff.beforeThanks(in: scoped, owner: preferenceOwnerID) : nil
        guard let turn = prior ?? scoped.last, let id = turn.phoneTaskID else { return current }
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

    func send(via requested: ResolvedRoute?) { send(via: requested, replacing: nil) }

    func send(via requested: ResolvedRoute?, replacing editID: UUID?) {
        guard !ownerNeedsSelection else { chatNotice = "Vælg en AI til samtalen først."; return }
        guard !photoImportBusy else { chatNotice = "Vent til billedet er klar."; return }
        // A cached picker preview is never proof a model is still installed.
        phoneCatalog.invalidate()
        let route = requested ?? resolvedRoute
        if documentImportTask != nil { chatNotice = "Vent til filen er læst, før du sender opgaven."; return }
        // Check the exact first line that will be sent, even after leading
        // blank lines from paste or dictation are removed.
        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let localCollection = AgentIntent.requestsCollectionPage(message)
        if localCollection && (route.source != .phone || attachedDocument != nil) {
            chatNotice = "Vælg iPhone og send beskeden uden bilag. Du vælger CSV-filen lokalt på siden."
            return
        }
        if !demo, task == nil, attachedDocument == nil, stagedPhoto == nil, imageRevision == nil,
           attachedNote == nil, attachedQuote == nil, preferenceOwnerID != VillageBot.lumiID,
           let command = AssistantToolCatalog.arcadeCommand(message) {
            dictation.stop()
            composerFocused = false
            draft = ""; savedDraft = ""
            arcadeCommand = command
            return
        }
        let isMethod = AgentSkillLibrary.hasPhoneMethod(message)
        if !demo, task == nil, preferenceOwnerID != VillageBot.lumiID,
           stagedPhoto == nil, imageRevision == nil, attachedNote == nil, attachedQuote == nil,
           attachedDocument == nil,
           let help = PhoneServiceAccess.localHelp(message, owner: preferenceOwnerID, includeAccountStatus: route.source == .phone) {
            dictation.stop()
            composerFocused = false
            acceptEdit(editID)
            turns.append(ChatTurn(prompt: message, reply: help.reply,
                                  source: help.source, createdAt: .now, agentOwnerID: preferenceOwnerID))
            draft = ""
            savedDraft = ""
            chatNotice = nil
            save()
            return
        }
        // A local handoff must be decided before any model, upload, PC outbox or chat history.
        if !isMethod, presentInstagramHandoffIfNeeded(message) { return }
        if isMethod {
            do {
                guard !demo, imageRevision == nil else { chatNotice = "Afslut demoen eller billedredigeringen først."; return }
                _ = try PhoneAgentCoordinator.checkedPhoneMethod(goal: message, owner: preferenceOwnerID,
                    onPhone: route.source == .phone, hasMaterial: attachedDocument != nil || stagedPhoto != nil || attachedNote != nil || attachedQuote != nil)
            } catch { chatNotice = error.localizedDescription; return }
        }
        if !isMethod, !demo, task == nil, attachedDocument == nil, stagedPhoto == nil,
           imageRevision == nil, attachedNote == nil, attachedQuote == nil,
           preferenceOwnerID != VillageBot.lumiID, let request = DayPlan.request(message) {
            dictation.stop()
            composerFocused = false
            dayPlanRequest = request
            draft = ""; savedDraft = ""
            return
        }
        if !isMethod, !demo, route.source == .phone || route.source == .pc, task == nil, attachedDocument == nil,
           stagedPhoto == nil, attachedNote == nil, attachedQuote == nil, imageRevision == nil,
           AgentImageWorkbench.request(message) != nil {
            dictation.stop()
            generateChatImage(onPC: route.source == .pc)
            return
        }
        if !isMethod, attachedDocument == nil, handleMediaJob(message, source: route.source) { return }
        if !isMethod, stagedPhoto == nil, imageRevision == nil, attachedNote == nil, attachedQuote == nil, attachedDocument == nil,
           handlePreference(draft.trimmingCharacters(in: .whitespacesAndNewlines)) { return }
        if !isMethod, attachedDocument == nil, handleWorkingRevision(draft.trimmingCharacters(in: .whitespacesAndNewlines), route: route, explicit: requested != nil) { return }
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
        if stagedPhoto != nil {
            guard let dispatch = phoneDispatch(route, explicit: requested != nil, text: message, agent: true, photo: true) else { return }
            sendStagedPhoto(via: dispatch)
            return
        }
        dictation.stop()
        let originalDraft = draft
        let hasSharedMaterial = attachedNote != nil || attachedQuote != nil || attachedDocument != nil
        let excluded = Set(editID.flatMap { id in turns.firstIndex(where: { $0.id == id }) }
            .map { turns[$0...].map(\.id) } ?? [])
        let replayableTurns = permittedHistory(for: route.source).filter { !excluded.contains($0.id) }
        let previousTurn = replayableTurns.last
        let goal = (isMethod || hasSharedMaterial) ? message : AgentChatIntent.lookupGoal(message,
            previousPrompt: previousTurn?.prompt, previousReply: previousTurn?.reply)
        let researchRequest = route.source == .phone && !isMethod && !hasSharedMaterial &&
            ChatRequestPolicy.initialSearch(goal) != nil
        let intent: AgentChatIntent = researchRequest ? .publicLookup :
            AgentChatIntent.classify(goal, hasSharedMaterial: hasSharedMaterial)
        let previousPhoneTask = goal == message ? previousTurn?.phoneTaskID : nil
        let continuation: UUID?
        // A short explicit revision after "tak" can still target the actual
        // deliverable. The coordinator re-reads the owner-scoped record and
        // checks its revision and permissions again before writing anything.
        if route.source == .phone, !demo, !isMethod, !hasSharedMaterial, goal == message,
           previousPhoneTask == nil || intent == .conversation,
           !AgentContinuation.isIndependentGreeting(goal, hasSharedMaterial: false),
           preferenceOwnerID != VillageBot.lumiID,
           let turn = ChatHandoff.beforeThanks(in: replayableTurns, owner: preferenceOwnerID) ?? previousTurn,
           let id = turn.phoneTaskID,
           workingContext(for: .phone) == nil,
           let prior = PhoneAgentCoordinator.shared.records.first(where: { $0.id == id && $0.owner == preferenceOwnerID }),
           prior.cloudProvider == nil, prior.isSharedExcerpt != true, prior.chatResult == turn.reply,
           AgentContinuation.explicitShortening(goal, previous: prior, hasSharedMaterial: false) != nil
            || AgentContinuation.explicitDocumentEdit(goal, previous: prior, hasSharedMaterial: false) != nil
            || AgentContinuation.explicitCostUpdate(goal, previous: prior, hasSharedMaterial: false) != nil {
            continuation = id
        } else { continuation = nil }
        let mailFollowUp = !hasSharedMaterial && PhoneAgentCoordinator.shared.isMailFollowUp(goal,
            taskID: previousPhoneTask, owner: preferenceOwnerID, provider: route.source == .phone ? nil : route.source.rawValue)
        let connectedLookup = route.source == .phone && !AgentConnectionAccess.requested(goal).isEmpty
        let mailbox = route.source == .phone && !hasSharedMaterial && preferenceOwnerID != VillageBot.lumiID &&
            AgentMailEvidence.requestsLookup(goal)
        let preferenceOnly = !hasSharedMaterial && ChatRequestPolicy.personalPreference(message)
        let conversationOnly = !localCollection && !isMethod && (intent == .conversation || preferenceOnly) && continuation == nil && !mailFollowUp && !connectedLookup && !mailbox
        let taskToContinue = continuation ?? previousPhoneTask
        var outgoing = transportMessage(for: route.source)
        if goal != message && !hasSharedMaterial { outgoing = goal }
        if !isMethod, !demo, task == nil, attachedNote == nil, attachedQuote == nil, attachedDocument == nil,
           let request = FilmPlaybackRequest.parse(message) {
            draft = ""; savedDraft = ""; composerFocused = false
            CastLibraryBridge.play(request)
            return
        }
        if !localCollection, !isMethod, route.source != .pc, route.automatic != nil, PhoneModels.shouldUseLiteModel,
           ModelRouter.intent(for: message) == .cardCollection {
            chatNotice = "Kortsamlingen ligger på PC’en. Vælg PC manuelt for at spørge den."
            return
        }
        guard let dispatch = phoneDispatch(route, explicit: requested != nil, text: goal,
                                           agent: !conversationOnly, lookup: intent == .publicLookup,
                                           personalLookup: mailbox || mailFollowUp || (connectedLookup && !hasSharedMaterial)) else { return }
        let selected = dispatch.route
        if localCollection && selected.source != .phone {
            chatNotice = "Samlingen kræver en lokal iPhone-model."
            return
        }
        if !demo, selected.source == .phone, !PhoneModels.isReady(selected.modelID ?? phoneModel) {
            chatNotice = "Telefonmodellen er ikke klar. Din kladde bliver gemt."
            return
        }
        guard task == nil, !message.isEmpty else { chatNotice = "Vent på det aktuelle svar og skriv en besked."; return }
        let includeContext = !isMethod && !demo && !conversationOnly && (route.source == .phone || route.source == .pc)
            && attachedNote == nil && attachedQuote == nil && attachedDocument == nil
        guard let checked = AssistantWorkingContext.checkedMessage(outgoing,
                context: includeContext ? workingContext(for: route.source) : nil, owner: preferenceOwnerID) else {
            chatNotice = "Besked og bilag skal kunne være i 2.000 tegn. Forkort teksten eller fjern arbejdsvalget. Kladden er bevaret."
            return
        }
        outgoing = checked
        guard canSend(to: selected, explicit: requested != nil) else {
            chatNotice = "Forbindelsen er ikke klar. Din tekst er bevaret."
            return
        }
        let source = selected.source
        let phoneReplyModel = selected.modelID ?? phoneModel
        // Decide after dispatch so a possible read never changes the chosen
        // model, reviewer, provider or access to the previous task.
        let optionalRead = conversationOnly && !preferenceOnly && !demo && source == .phone && preferenceOwnerID != VillageBot.lumiID &&
            !hasSharedMaterial && goal == message && PhoneSpecialistRouter.supportsAgentProfile(phoneReplyModel) &&
            AgentOptionalRead.candidate(goal)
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
        let scoped = source == route.source ? replayableTurns : permittedHistory(for: source).filter { !excluded.contains($0.id) }
        let collectionQuestion = message.lowercased().hasPrefix("kortsamling:")
        let toolbox = source == .grok || demo || conversationOnly || intent == .clarifyWeather ? nil : sharedToolbox(original: goal, source: source)
        let toolRules = toolbox.map { AgentLocalTool.instructions + $0.instructions } ?? ""
        let effort = chatEffort
        let preferences = responsePreferences(for: message)
        let modelPreferences = preferences + (toolRules.isEmpty ? [] : [toolRules])
        let modelMessage = source == .pc && !collectionQuestion
            ? enhancedPrompt(includePCExcerpts ? ChatHandoff.pcMessage(outgoing, turns: scoped) : outgoing, preferences: preferences) : outgoing
        if source == .pc && modelMessage.unicodeScalars.count > 2_000 {
            chatNotice = "Beskeden med kontekst fylder over 2.000 tegn. Forkort den og prøv igen."
            return
        }
        clearPCFallbackAction()
        if source == .pc && canQueuePC, let address = pcTargetAddress {
            queuePCMessage(message, outgoing: modelMessage, address: address, modelID: route.modelID, replacing: editID)
            return
        }
        let history = phoneHistory(for: outgoing, from: source == .pc && !includePCExcerpts ? [] : scoped, local: source == .phone)
        let cloudMessages = routeGrok ? grokMessages(endingWith: effort == .automatic ? outgoing : enhancedPrompt(outgoing, preferences: [effort.instruction]), history: history) : []
        sourceExcerpt = routeGrok || attachedNote != nil ? nil : localReference(for: message)
        attachedNote = nil
        attachedQuote = nil
        removeChatDocument()
        chatNotice = nil
        draft = ""
        savedDraft = ""
        searchSteps = []
        responseDuration = nil
        let owner = preferenceOwnerID
        var turn = ChatTurn(prompt: message, createdAt: .now, agentOwnerID: owner, attachedFileName: document?.name)
        if source == .phone, !demo, intent != .clarifyWeather {
            turn.source = "Telefon"
            turn.replyModelID = phoneReplyModel
        }
        acceptEdit(editID)
        turns.append(turn)
        let turnID = turn.id
        status = "Venter på svar…"
        let input = ChatRequest(message: modelMessage, session_id: sessionID)
        inFlightAutoRoute = selected.automatic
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
                        if optionalRead || (!conversationOnly && (owner != VillageBot.lumiID || document != nil)) {
                            let reply = try await PhoneAgentCoordinator.shared.respond(owner: owner, goal: goal,
                                prompt: agentPrompt, model: phoneReplyModel, history: history, previousTaskID: optionalRead ? nil : taskToContinue,
                                localReviewerID: dispatch.localReviewerID, localPartnerID: dispatch.localPartnerID,
                                responseEffort: effort.instruction, localEffort: effort, allowInitialSearch: !localCollection && !hasSharedMaterial && !isMethod,
                                messagePassages: messagePassages, sharedFile: document != nil, filePassages: document?.agentSharedPassages ?? [], registered: { id in
                                    registerPhoneTask(id, in: turnID)
                                })
                            if let current = turnIndex(turnID) { turns[current].reply = reply; turns[current].replyModelID = phoneReplyModel }
                        } else {
                            try await ChatEffort.$current.withValue(conversationOnly ? effort : .automatic) {
                                try await answerOnPhone(outgoing, original: message, history: history, preferences: modelPreferences,
                                                        modelID: phoneReplyModel, turnID: turnID, conversationOnly: conversationOnly)
                            }
                        }
                    case .pc: try await answerOnPC(input, modelID: pcReplyModel, usesLegacy: usesLegacyPC, turnID: turnID,
                        prompt: outgoing, original: goal, history: history, preferences: preferences, toolbox: toolbox, intent: intent)
                    case .grok: try await answerOnGrok(cloudMessages, turnID: turnID)
                    case .openrouter, .nvidia, .composio, .openAI, .anthropic:
                        if !conversationOnly && (owner != VillageBot.lumiID || document != nil || source == .nvidia) {
                            let reply = try await PhoneAgentCoordinator.shared.respond(owner: owner, goal: goal,
                                prompt: agentPrompt, model: route.modelID ?? "", history: history, cloud: source, previousTaskID: taskToContinue, responseEffort: effort.instruction,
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
                    recordPhoneOutcome(dispatch, index: index)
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
                    if !cancelled { recordPhoneFailure(dispatch, turnID: turnID, error: error) }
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

    func turnIndex(_ id: UUID) -> Int? {
        // Streaming normally updates the newest row. A retry can target an older one.
        if turns.last?.id == id { return turns.count - 1 }
        return turns.firstIndex { $0.id == id }
    }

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
            FadedModelRegistry.chatImage(preferred: chatImageModel)
        }
        let pc = api as? LiveAPI
        let imageOwner = preferenceOwnerID
        if onPC && pc == nil {
            chatNotice = "Forbind PC’en for at bruge dens billedmodel."
            return
        }
        if !onPC && model == nil {
            chatNotice = "Hent en billedmodel i Downloadcenter → Billeder. Din besked er stadig her."
            return
        }
        let source = onPC ? "PC" : "Telefon"
        let id = UUID()
        let directory = StudioImageFiles.library
        let destination = StudioImageFiles.destination(in: directory)
        turns.append(ChatTurn(id: id, prompt: prompt, source: source, createdAt: .now,
                              replyModelID: onPC ? nil : model?.id, imageName: destination.lastPathComponent,
                              imageParentName: revision?.name, imageRequest: true, agentOwnerID: imageOwner))
        draft = ""
        savedDraft = ""
        composerFocused = false
        status = onPC ? "PC’en laver dit billede…" : "iPhone laver dit billede…"
        chatNotice = nil
        responseDuration = nil
        searchSteps = []
        save(pending: true)
        task = Task {
            defer { status = nil; task = nil; save() }
            do {
                try StudioImageFiles.prepare(directory)
                let file = try LocalFileStore.safeWriteURL(destination, within: directory)
                var saved = false
                let imageSeed = UInt32.random(in: 1...UInt32.max)
                defer { if !saved { try? FileManager.default.removeItem(at: file) } }
                if let revision {
                    let data = try await ChatImageRevision.render(revision, instruction: prompt, api: onPC ? pc : nil)
                    try LocalFileStore.writeBytes(data, to: file, within: directory)
                } else if onPC, let pc {
                    try PCBotToolScope(owner: imageOwner, target: pc.queueTargetID).require("generate_image", on: pc.queueTargetID)
                    let data = try await pc.v2GenerateImage(prompt: prompt)
                    try Task.checkCancellation()
                    try LocalFileStore.writeBytes(data, to: file, within: directory)
                } else if let model {
                    try await LocalCompute.run(minimumMiB: model.minimumWorkingMemoryMiB, label: "Billede i chatten",
                                               prepare: LocalCompute.prepareForHeavyModel) {
                        let thermal = ProcessInfo.processInfo.thermalState
                        guard thermal != .serious, thermal != .critical else { throw StudioImageInterruption.heat }
                        _ = try await StudioImageGeneration.render(model: model, prompt: prompt,
                                                                   seed: imageSeed, destination: file)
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
                let details = StudioImageDetails(prompt: prompt,
                    seed: !onPC && revision == nil ? imageSeed : nil,
                    model: onPC ? "PC · generisk" : (revision == nil ? model?.id : nil))
                do {
                    let bytes = try JSONEncoder().encode(details)
                    guard bytes.count <= 32_768 else { throw LocalFileStore.Failure.tooLarge }
                    try LocalFileStore.writeBytes(bytes, to: file.appendingPathExtension("json"), within: directory)
                } catch { AppDiagnostics.record(error) }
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

    private func queuePCMessage(_ prompt: String, outgoing: String, address: String, modelID: String?, replacing editID: UUID?) {
        guard canQueuePC, pcTargetAddress == address, let pcQueueTargetID else { chatNotice = "PC-forbindelsen er ændret. Prøv igen."; return }
        do {
            let entry = try PCChatOutbox().enqueue(address: address, targetID: pcQueueTargetID, prompt: prompt,
                                                   message: outgoing, sessionID: sessionID, modelID: modelID, owner: preferenceOwnerID)
            acceptEdit(editID)
            turns.append(entry.chatTurn(notice: "Venter på PC"))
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
        if let label = turn.source, label == PhoneServiceAccess.statusSource || label == PhoneServiceAccess.helpSource { return label }
        let source = (turn.branchSource == nil ? "" : "Gren · ") + (turn.source ?? "AI")
        if turn.imageRequest == true {
            if let id = turn.replyModelID, let model = StudioImageModel(rawValue: id) {
                return "\(source) · \(model.title)"
            }
            return "\(source) · Billedgenerering"
        }
        guard let id = turn.replyModelID else {
            return turn.source == nil ? source : "\(source) · Model ikke oplyst"
        }
        let name = switch turn.source ?? "" {
        case "Telefon": phoneModelLabel(for: id)
        case "PC": models.first { $0.id == id }?.label ?? id
        default: id
        }
        if let reader = turn.imageReader, turn.source == "Telefon", reader != name {
            return "\(source) · \(name) · Foto: \(reader)"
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
                history: history, usesTools: false, showsPartialText: true, conversationOnly: true) { partial in
                    guard !Task.isCancelled, let index = turnIndex(turnID) else { return }
                    let visible = safeText(partial)
                    guard turns[index].reply != visible else { return }
                    turns[index].reply = visible
                }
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
                    let visible = AgentReplyDriver.streamingConversationText(answer).map { safeText($0) } ?? ""
                    if turns[index].reply != visible {
                        turns[index].reply = visible
                    }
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
                }
                return
            }
            if let index = turnIndex(turnID) { turns[index].reply = "" }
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
                    let text = safeText(partial)
                    if turns[current].reply != text { turns[current].reply = text }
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
        let buffer = ChatDeltaBuffer()
        defer {
            // Preserve a short last delta on end-of-stream or a transport error,
            // but never restore content after the user stops a response.
            if !Task.isCancelled, buffer.pending, let index = turnIndex(turnID) {
                turns[index].reply = safeText(buffer.finish())
            }
        }
        do {
            try await api.chat(input) { event in
                await MainActor.run {
                    guard !Task.isCancelled, let index = turnIndex(turnID) else { return }
                    receive(event, index: index, buffer: buffer)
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

    private func receive(_ event: ChatEvent, index: Int, buffer: ChatDeltaBuffer) {
        let content = event.content
        switch event.type {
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
        case "tool_result":
            guard let step = event.confirmedStep else { return }
            searchSteps.append("✓ " + step)
            if searchSteps.count > 30 { searchSteps.removeFirst() }
            save(pending: true)
        case "text":
            guard buffer.append(content) else { return }
            let text = safeText(buffer.text)
            if turns[index].reply != text { turns[index].reply = text }
        case "done":
            turns[index].reply = safeText(buffer.finish(), complete: true)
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
