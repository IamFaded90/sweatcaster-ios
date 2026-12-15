import Foundation
import PhoneAgentCore

/// An agent turn shares the same request and local-tool policy across the phone session and PC provider.
@MainActor struct AgentReplyDriver {
    enum Provider {
        case phone
        case computer(LiveAPI)
        case cloud
        case chatCloud(ChatView.ReplySource, LiveAPI?)
    }

    let provider: Provider
    let model: String
    var toolRuntime: AssistantToolRuntime? = nil
    var fallbackModel: String? = nil
    var onFallback: (@MainActor (String) -> Void)? = nil
    var onModel: (@MainActor (String) -> Void)? = nil
    var onActivity: (@MainActor (String) -> Void)? = nil
    var onTask: (@MainActor (UUID) -> Void)? = nil
    var previousTaskID: UUID? = nil

    func respond(to prompt: String, original: String, instructions: String, history: [PhoneModels.ChatExchange],
                 previousReplies: [String]? = nil,
                 usesTools: Bool, showsPartialText: Bool, conversationOnly: Bool = false,
                 requiresPublicSource: Bool = false,
                 readCalendar: (@MainActor (Date) -> String)? = nil,
                 update: @escaping @MainActor (String) -> Void) async throws -> String {
        do {
            if conversationOnly {
                let conversation = AgentLanguage.instructions(for: original, base: instructions,
                                                              structured: false) ?? instructions
                guard let answer = try await Self.conversationReply({ retry in
                    if retry && showsPartialText { update("") }
                    return try await responseText(to: prompt,
                        instructions: retry ? AgentModelContract.plainConversation + "\n" + conversation : conversation,
                        history: retry ? [] : history, showsPartialText: showsPartialText, update: update)
                }) else {
                    if showsPartialText { update("") }
                    throw PhoneModelError.emptyResponse
                }
                if AgentResultReview.echoesDefinition(answer, request: original) {
                    if showsPartialText { update("") }
                    return "Jeg kan ikke forklare betydningen sikkert. Kan du vise den sætning, udtrykket indgår i?"
                }
                return answer
            }
            if case .phone = provider, usesTools, let owner = toolRuntime?.owner, owner != VillageBot.lumiID {
                onActivity?("FadedAI arbejder på iPhone")
                return try await PhoneAgentCoordinator.shared.respond(owner: owner, goal: original, prompt: prompt, model: model, history: history, previousTaskID: previousTaskID, registered: onTask)
            }
            if case .computer(let api) = provider, fallbackModel != nil { _ = try await api.health() }
            if requiresPublicSource {
                guard usesTools, toolRuntime?.initialTools.contains(.web) == true else {
                    return "Jeg kan ikke slå det op med den valgte forbindelse lige nu."
                }
                let lookupRules = instructions + "\n" + AgentChatIntent.lookupInstruction
                let proposed = try await Self.publicLookupReply(original: original) { retry in
                    let rules = retry ? lookupRules + "\nReturnér nu præcis ét web_search-kald, hvis sted og emne er oplyst." : lookupRules
                    return try await request(prompt, instructions: rules, history: history) { _ in }
                }
                guard let proposed else { return "Jeg fik ikke slået de aktuelle oplysninger op. Prøv at angive et mere præcist sted eller emne." }
                return try await finishTools(first: proposed, prompt: prompt, original: original, instructions: lookupRules,
                                             history: history, readCalendar: readCalendar, publicReadOnly: true)
            }
            let answer = try await responseText(to: prompt, instructions: instructions, history: history,
                                                showsPartialText: showsPartialText, update: update)
            if usesTools, Self.isToolPayload(answer) {
                return try await finishTools(first: answer, prompt: prompt, original: original, instructions: instructions,
                                             history: history, readCalendar: readCalendar)
            }
            let qualityHistory = previousReplies ?? history.map(\.reply)
            let first = answer.trimmingCharacters(in: .whitespacesAndNewlines).first
            guard previousReplies != nil || !history.isEmpty, first != "{", first != "[",
                  AgentReplyQuality.needsRepair(answer, previous: qualityHistory, prompt: original,
                                                previousPrompt: history.last?.prompt) else {
                return usesTools ? Self.displayText(answer) : answer
            }
            update("")
            onActivity?("Retter et gentaget svar…")
            // A quality retry only rewrites text. It cannot run or repeat a tool call.
            let repaired = try await responseText(to: prompt,
                instructions: AgentReplyQuality.repairInstructions(original: instructions), history: history,
                showsPartialText: false, update: update)
            guard !AgentReplyQuality.needsRepair(repaired, previous: qualityHistory, prompt: original,
                                                previousPrompt: history.last?.prompt),
                  !usesTools || !Self.isToolPayload(repaired) else { throw AgentReplyQuality.Failure.repeated }
            return repaired
        } catch {
            try Task.checkCancellation()
            guard case .computer = provider, let fallbackModel, PhoneModels.isReady(fallbackModel),
                  AgentInternetTools.isConnectionFailure(error) else { throw error }
            onFallback?(fallbackModel)
            let phone = AgentReplyDriver(provider: .phone, model: fallbackModel, toolRuntime: toolRuntime, onActivity: onActivity)
            return try await phone.respond(to: prompt, original: original, instructions: instructions, history: history,
                previousReplies: previousReplies,
                usesTools: usesTools, showsPartialText: showsPartialText, conversationOnly: conversationOnly,
                requiresPublicSource: requiresPublicSource,
                readCalendar: readCalendar, update: update)
        }
    }

    private func responseText(to prompt: String, instructions: String, history: [PhoneModels.ChatExchange],
                              showsPartialText: Bool, update: @escaping @MainActor (String) -> Void) async throws -> String {
        var showedText = false
        var published: ContinuousClock.Instant?
        let clock = ContinuousClock()
        return try await request(prompt, instructions: instructions, history: history) { partial in
            guard showsPartialText, !Task.isCancelled else { return }
            if let visible = Self.streamingConversationText(partial) {
                // Providers emit snapshots. A later one subsumes skipped frames,
                // and the caller commits the final response without throttling.
                let now = clock.now
                if let published, published.duration(to: now) < .milliseconds(50) { return }
                published = now
                showedText = true
                update(visible)
            } else if showedText {
                // A stream can start as prose and turn out to be a tool proposal.
                // Keep it out of the committed reply while the full output is checked.
                showedText = false
                update("")
            }
        }
    }

    func finishTools(first: String, prompt: String, original: String, instructions: String,
                     history: [PhoneModels.ChatExchange], readCalendar: (@MainActor (Date) -> String)? = nil,
                     publicReadOnly: Bool = false) async throws -> String {
        let now = Date.now
        let calendar = Calendar.current
        // The on-device contract can keep the excerpts of all selected sources.
        let budgetLimit = if case .phone = provider { 5_000 } else { 2_000 }
        defer { toolRuntime?.finishWorkspaceTurn() }
        var toolNumber = 0
        let budget = toolRuntime?.callBudget ?? .standard
        let answer = try await Self.finishToolRounds(first: first, budget: budget, onStep: { step in
            if case .started(let number) = step { toolNumber = number }
        }, repair: {
            onActivity?("Retter svarets format")
            return try await request(prompt, instructions: Self.formatRepairInstructions + "\n" + instructions,
                history: history) { _ in }
        }, failureMessage: { error in
            "Værktøjet stoppede: " + AppErrorPresentation(error).title
        }) { request in
            if publicReadOnly && request.tool != AssistantToolCatalog.ID.web.rawValue { return nil }
            let label: String
            switch request.tool {
            case "calendar": label = "Læser kalenderen"
            case AssistantToolCatalog.ID.listFiles.rawValue: label = "Finder lokale filer"
            case AssistantToolCatalog.ID.readFile.rawValue, AssistantToolCatalog.ID.readFiles.rawValue: label = "Læser lokale kilder"
            case AssistantToolCatalog.ID.saveNote.rawValue: label = "Gemmer og kontrollerer noten"
            default: label = "Arbejder med et værktøj"
            }
            onActivity?("Trin \(toolNumber) · " + label)
            if publicReadOnly {
                let query = PublicLookupEvidence.alignQuery(request.input, to: original)
                return try await toolRuntime?.execute(.init(tool: request.tool, input: query), publicExtracts: true)
            }
            if let result = try await toolRuntime?.execute(request) { return result }
            if request.tool == "calendar", let readCalendar {
                guard let days = Int(request.input), (-365...365).contains(days),
                      let date = calendar.date(byAdding: .day, value: days, to: now) else {
                    return "Kalender kan kun læses en dag ad gangen inden for et år."
                }
                return readCalendar(date)
            }
            return AgentLocalTool.answer(request, now: now, calendar: calendar)
        } followUp: { results, final in
            onActivity?("Skriver svaret ud fra resultatet")
            if publicReadOnly { return results.joined(separator: "\n\n") }
            let rule = final ? "Afslut nu med almindelig tekst." : "Bed kun om et nyt opslag, hvis du mangler oplysninger."
            let evidence = AssistantToolEvidence.make(results, question: original, maximum: budgetLimit)
            let budget = max(0, budgetLimit - evidence.unicodeScalars.count)
            guard original.unicodeScalars.count <= budget else { throw AgentModelContract.Failure.question }
            let context = prompt.hasPrefix(original) && prompt.unicodeScalars.count <= budget ? prompt : original
            return try await request(context + evidence, instructions: rule + " Meld kun de handlinger som udført, der har en konkret kvittering.\n" + instructions,
                                     history: history) { _ in }
        }
        guard let receipt = toolRuntime?.verifiedNoteReceipt, !answer.contains(receipt) else { return answer }
        return answer + "\n\n" + receipt
    }

    static func conversationReply(_ request: (Bool) async throws -> String) async throws -> String? {
        for retry in [false, true] {
            try Task.checkCancellation()
            let reply = try await request(retry)
            try Task.checkCancellation()
            if isConversationText(reply) { return reply }
        }
        return nil
    }

    static func publicLookupReply(original: String? = nil, _ request: (Bool) async throws -> String) async throws -> String? {
        for retry in [false, true] {
            try Task.checkCancellation()
            let reply = try await request(retry)
            try Task.checkCancellation()
            let candidate = PublicLookupEvidence.trailingSearch(reply) ?? reply
            if let calls = AgentLocalTool.requests(candidate), calls.count == 1,
               calls.first?.tool == AssistantToolCatalog.ID.web.rawValue { return candidate }
        }
        guard let original, let query = PublicLookupEvidence.currencyQuery(original) else { return nil }
        let fallback = ["tool": AssistantToolCatalog.ID.web.rawValue, "input": query]
        return String(decoding: try JSONEncoder().encode(fallback), as: UTF8.self)
    }

    static func finishToolRounds(first: String, budget: AssistantToolLoop.Budget = .standard,
                                 onStep: (AssistantToolLoop.Step) -> Void = { _ in },
                                 repair: (() async throws -> String)? = nil,
                                 failureMessage: (Error) -> String = { _ in "Værktøjet stoppede. Ingen automatisk genkørsel er foretaget." },
                                 resolve: (AgentLocalTool.Request) async throws -> String?,
                                 followUp: ([String], Bool) async throws -> String) async throws -> String {
        try await AssistantToolLoop.run(first: first, budget: budget, onStep: onStep, repair: repair,
                                       failureMessage: failureMessage, parse: AgentLocalTool.requests,
                                       resolve: resolve, followUp: followUp, display: displayText)
    }

    /// Port of the separation of answer deltas and control messages in
    /// Kilde/Agent.swift (OpenBot study). FadedAI callbacks are full snapshots.
    nonisolated static func streamingConversationText(_ snapshot: String) -> String? {
        let text = snapshot.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first,
              !["{", "[", "\u{0060}"].contains(first),
              !isToolPayload(text) else { return nil }

        // A trailing prefix can be emitted in a different token from its key.
        let controls = ["<tool_call>", "<|tool_call|>", "<think>", "</think>", "<|im_start|>", "<|im_end|>"]
        if let position = text.indices.first(where: { index in
            text[index] == "<" && controls.contains { token in
                let prefix = text[index...].prefix(token.count).lowercased()
                return token.hasPrefix(prefix)
            }
        }) {
                let prose = String(text[..<position]).trimmingCharacters(in: .whitespacesAndNewlines)
                return prose.isEmpty ? nil : prose
        }
        let container = text.lastIndex(where: { $0 == "{" || $0 == "[" })
        if let container {
            let suffix = text[container...].trimmingCharacters(in: .whitespacesAndNewlines)
            let key = suffix.filter { !$0.isWhitespace }
            if key == "[" || ["{\"tool\":", "{\"input\":", "{\"finish\":", "{\"arguments\":"].contains(where: { $0.hasPrefix(key) || key.hasPrefix($0) }) {
                let prose = text[..<container].trimmingCharacters(in: .whitespacesAndNewlines)
                return prose.isEmpty ? nil : prose
            }
        }
        return snapshot
    }

    nonisolated static func displayText(_ reply: String) -> String {
        isToolPayload(reply) ? "Modellens værktøjskald blev ikke gennemført. Der er ikke bekræftet nogen handling. Prøv at sende beskeden igen." : reply
    }

    nonisolated static let formatRepairInstructions = "Dit værktøjskald havde forkert format. Intet blev udført. Besvar beskeden på ny: almindelig tekst til samtale; ellers ét JSON-kald med nøglerne tool og input, uden tekst omkring. Eksempel: {\"tool\":\"web_search\",\"input\":\"søgeord fra brugerens besked\"}. Kun værktøjer fra listen. Ingen opdigtede resultater."

    nonisolated static func isConversationText(_ reply: String) -> Bool {
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !isToolPayload(trimmed)
            && trimmed.range(of: #"<(?:/?think>|/?tool_call>|\|(?:im_start|im_end|tool_call)\|>)"#, options: [.regularExpression,.caseInsensitive]) == nil
            && !trimmed.hasPrefix("Jeg fik ikke gennemført handlingen.")
            && !trimmed.hasPrefix("Modellens værktøjskald blev ikke gennemført.")
    }

    nonisolated static func isToolPayload(_ reply: String) -> Bool {
        let text = String(decoding: ModelJSON.payload(reply), as: UTF8.self)
        var toolNames: [String] = ["tool", "calculator", "date", "calendar"]
        for id in AssistantToolCatalog.ID.allCases { toolNames.append(id.rawValue) }
        let names = toolNames.joined(separator: "|")
        // Mixed prose plus a call is not executed, but gets one format repair.
        // Otherwise it would be shown as an answer despite no tool having run.
        let pattern = #"\{\s*"(?:"# + names + #")"\s*:"#
        if text.range(of: pattern, options: .regularExpression) != nil { return true }
        guard text.first == "{" || text.first == "[" else { return false }
        return text.range(of: #""tool"\s*:"#, options: .regularExpression) != nil
    }

    private func request(_ prompt: String, instructions: String, history: [PhoneModels.ChatExchange],
                         update: @escaping @MainActor (String) -> Void) async throws -> String {
        try Task.checkCancellation()
        let route: AgentModelContract.Route
        switch provider { case .phone: route = .phone; case .computer: route = .computer; case .cloud, .chatCloud: route = .cloud }
        try AgentModelContract.validate(prompt: prompt, instructions: instructions, route: route)
        let boundedHistory = AgentModelContract.history(history.map { ($0.prompt, $0.reply) })
            .map { PhoneModels.ChatExchange(prompt: $0.prompt, reply: $0.reply) }
        var text = ""
        switch provider {
        case .phone:
            try await PhoneModels.reply(modelID: model, prompt: prompt, instructions: instructions, history: boundedHistory,
                                        reuseChatWeights: true) {
                guard !Task.isCancelled else { return }
                text = $0
                update($0)
            }
        case .computer(let api):
            text = try await api.agentChat(model: model, prompt: prompt, instructions: instructions, history: boundedHistory)
        case .cloud, .chatCloud:
            var messages = [["role": "system", "content": instructions]]
            for item in boundedHistory {
                messages.append(["role": "user", "content": item.prompt])
                messages.append(["role": "assistant", "content": item.reply])
            }
            messages.append(["role": "user", "content": prompt])
            if case .chatCloud(let source, let live) = provider {
                let result = try await source.cloudReply(model: model, messages: messages, live: live)
                try Task.checkCancellation()
                text = result.text
                if let id = result.modelID { onModel?(id) }
            } else if OpenRouterCloud.preferredModels.contains(model) {
                let result = try await OpenRouterCloud.reply(model: model, messages: messages)
                try Task.checkCancellation()
                text = result.text
                onModel?(result.modelID ?? "OpenRouter · Model ikke oplyst")
            } else if NvidiaCloud.preferredModels.contains(model) {
                text = try await NvidiaCloud.reply(model: model, messages: messages)
            } else {
                text = try await ComposioCloud.reply(model: model, messages: messages)
            }
        }
        try Task.checkCancellation()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PhoneModelError.emptyResponse }
        return text
    }

    nonisolated static func computerInstructions(_ instructions: String, previous: String) -> String {
        // The PC accepts at most 3,000 Unicode scalars for both the agent profile and conversation context.
        AgentModelContract.legacyHistory(instructions: instructions, previous: previous)
    }
}

extension AgentLocalTool {
    struct Request: Hashable, Decodable {
        let tool: String
        let input: String
        private enum Field: String, CodingKey { case tool, input }

        private struct RawKey: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(tool: String, input: String) {
            self.tool = tool
            self.input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        init(from decoder: Decoder) throws {
            let raw = try decoder.container(keyedBy: RawKey.self)
            guard Set(raw.allKeys.map(\.stringValue)) == Set(["tool", "input"]) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                       debugDescription: "Expected exactly tool and input"))
            }
            let fields = try decoder.container(keyedBy: Field.self)
            tool = try fields.decode(String.self, forKey: .tool)
            if let text = try? fields.decode(String.self, forKey: .input) {
                input = text.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if tool == AssistantToolCatalog.ID.readFiles.rawValue {
                let ids = try fields.decode([String].self, forKey: .input)
                input = String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
            } else if tool == "date" || tool == "calendar" {
                input = String(try fields.decode(Int.self, forKey: .input))
            } else {
                throw DecodingError.typeMismatch(String.self, .init(codingPath: fields.codingPath, debugDescription: "input"))
            }
        }
    }

    static func requests(_ text: String) -> [Request]? {
        var data = ModelJSON.payload(text)
        guard data.count <= 24_000 else { return nil }
        // Some local models use {"web_search":"query"}. Accept only a single
        // recognized name and a string, then apply the same bounds and tool gate.
        // Prose, unknown aliases and multi-key objects are never extracted/executed.
        if let decoded = try? JSONSerialization.jsonObject(with: data),
           let object = decoded as? [String: Any], object.count == 1,
           let name = object.keys.first, let input = object[name] as? String {
            let known = AssistantToolCatalog.ID(rawValue: name) != nil || ["calculator", "date", "calendar"].contains(name)
            if known, let normalized = try? JSONSerialization.data(withJSONObject: ["tool": name, "input": input]) {
                data = normalized
            }
        }
        let decoder = JSONDecoder()
        if let call = try? decoder.decode(Request.self, from: data) {
            if call.tool == "run_javascript", call.input.utf8.count <= 12_000 { return [call] }
            if call.tool == AssistantToolCatalog.ID.saveNote.rawValue,
               call.input.utf8.count <= AssistantWorkspaceToolInput.noteByteLimit { return [call] }
        }
        guard data.count <= 720 else { return nil }
        if data.count <= 240, let call = try? decoder.decode(Request.self, from: data) { return [call] }
        if let call = try? decoder.decode(Request.self, from: data),
           AssistantToolCatalog.ID(rawValue: call.tool) != nil, call.input.utf8.count <= 600 { return [call] }
        if let batch = try? decoder.decode([Request].self, from: data), (1...3).contains(batch.count) { return batch }
        // Some local models emit one complete JSON object per line in the same answer.
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard (2...3).contains(lines.count), lines.allSatisfy({ $0.utf8.count <= 240 }) else { return nil }
        return try? lines.map { try decoder.decode(Request.self, from: Data($0.utf8)) }
    }
}
