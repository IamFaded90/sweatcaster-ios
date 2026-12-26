// Shared on-device chat inference and model benchmarks.
import CoreML
import CoreMLLLM
import FadedAILlamaRuntime
import Foundation

/// A per-request setting for normal chat. Never shorten a tool call, change
/// provider or raise the model's RAM/context ceiling to meet a style preference.
enum ChatEffort: String, CaseIterable, Sendable {
    case quick, simple, automatic, thorough, deep, maximum
    var checksWork: Bool { self == .thorough || self == .deep || self == .maximum }
    var taskTurns: Int {
        switch self { case .quick: return 10; case .simple: return 12; case .automatic: return 16; case .thorough: return 20; case .deep: return 22; case .maximum: return 24 }
    }
    @TaskLocal static var current: ChatEffort = .automatic
    var title: String {
        switch self { case .automatic: "Auto"; case .quick: "Kort"; case .simple: "Enkel"; case .thorough: "Grundig"; case .deep: "Dyb"; case .maximum: "Ultra" }
    }
    var symbol: String {
        switch self { case .automatic: "gauge.with.dots.needle.50percent"; case .quick: "bolt"; case .simple: "text.alignleft"; case .deep: "list.bullet.clipboard"; case .thorough: "text.magnifyingglass"; case .maximum: "checkmark.shield" }
    }
    var hint: String {
        switch self {
        case .automatic: "Følg dine normale svarindstillinger."
        case .simple: "Forklar det enkelt med almindelige ord."
        case .deep: "Sammenhold mulighederne, kontrollér beregninger og forklar usikkerhed."
        case .quick: "Svar direkte og kort. Bevar nødvendige opslag."
        case .thorough: "Kontrollér krav, tal og kilder. Kan tage længere tid."
        case .maximum: "Krydstjek vigtige oplysninger, forklar uenigheder og vis, hvad der mangler. Giver flere trin til lokale opgaver og kan tage længere tid."
        }
    }
    var instruction: String {
        self == .automatic ? "" : hint + " Brugerens konkrete krav går forud. Markér usikkerhed."
    }
    func tokens(task: Bool, structured: Bool) -> Int {
        if task { return 1280 }
        if structured { return 384 }
        switch self { case .quick: return 192; case .simple: return 256; case .automatic: return 384; case .thorough: return 512; case .deep: return 768; case .maximum: return 1024 }
    }
}
import FoundationModels
import Observation
import PhoneAgentCore
import OfflineSongRuntime

// Only the app's separate planning request has a typed list of offered tools.
// Never infer that list from free-form instructions, receipts or earlier turns.
enum PhonePlanGrammar {
    private struct Input: Decodable {
        let goal: String
        let photo, save, sharedFile: Bool
        let tools, required: [String]
    }

    static func select(xxs: Bool, task: Bool, structured: Bool, instructions: String?, prompt: String) -> String? {
        guard xxs, task, structured, instructions == AgentWorkPlan.rules,
              prompt.utf8.count <= 24_000 else { return nil }
        // AgentWorkPlan.request emits one JSON line. The agent can append
        // repair hints on later lines, which must never add grammar choices.
        let first = prompt.prefix { $0 != "\n" }
        guard let input = try? JSONDecoder().decode(Input.self, from: Data(first.utf8)),
              (1...96).contains(input.tools.count) else { return nil }
        var names = Set<String>()
        for item in input.tools {
            guard let separator = item.range(of: " · ") else { return nil }
            let name = String(item[..<separator.lowerBound])
            guard (1...64).contains(name.utf8.count),
                  name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }),
                  !["tool_help", "receipt_read"].contains(name), names.insert(name).inserted else { return nil }
        }
        guard names.isSuperset(of: input.required) else { return nil }
        return PhoneObjectFormat.plan(names.sorted())
    }
}

// Only pure classification and review use these schemas. Neither can
// authorize an action or name a tool, account, agent or destination.
@available(iOS 26.0, *)
@Generable
private struct PhoneAppleContinuation {
    @Guide(description: "revise for corrections, inspect for questions about the result, newTask for unrelated work.", .anyOf(["revise", "inspect", "newTask"]))
    var relation: String
    @Guide(description: "Only for a purely editorial revision: shorten or change. Otherwise omit.")
    var edit: String?
}

@available(iOS 26.0, *)
@Generable
private struct PhoneAppleVerdict {
    @Guide(description: "True only when all requested work is supported by evidence.")
    var pass: Bool
    @Guide(description: "Empty string for pass. Otherwise the specific unresolved problem, in Danish.")
    var issue: String
}

extension PhoneModels.ChatExchange {
    // Adapted from SwiftKilde/LokalKontekst.maal and gentagetUdenVaekst.
    // Count the rendered prompt again after each edit. A byte reduction is
    // not proof of token savings. State lives only for this native decode.
    struct ContextPressure {
        private var previous: Int?
        private var ineffective = 0
        private var attempts = 0

        mutating func tryShorterReply(measured: Int, capacity: Int) -> Bool {
            guard attempts < 3, capacity > 0 else { return false }
            if let previous {
                if measured <= 0 || (previous > 0 && measured >= previous) { ineffective += 1 }
                else { ineffective = 0 }
            }
            guard ineffective < 2 else { return false }
            previous = measured
            attempts += 1
            return true
        }
    }

    /// Only rank the user's side, never a request embedded in model output.
    /// Preserve the immediate antecedent of “ret kun det” and the latest
    /// earlier constraint where possible. Age breaks ties deterministically.
    static func turnToRemove(_ prompts: [String]) -> Int? {
        guard !prompts.isEmpty else { return nil }
        let earlier = prompts.indices.dropLast()
        return earlier.first { index in
            prompts[index].range(of: #"\b(?:kun|uden|aldrig|skal|maks(?:imum)?|mindst|budget|højst|rettelse|i stedet|ændr|behold|ikke|only|must|instead|never|keep|without)\b"#,
                                  options: [.regularExpression, .caseInsensitive]) == nil
        } ?? prompts.startIndex
    }

    /// Keep both the introduction and late corrections when shortening a previous message.
    func excerpt(promptLimit: Int, replyLimit: Int) -> Self {
        func shorten(_ text: String, to limit: Int) -> String {
            let scalars = text.unicodeScalars
            guard scalars.count > limit else { return text }
            let omission = " […] "
            let available = limit - omission.unicodeScalars.count
            guard available >= 2 else { return String(scalars.suffix(max(0, limit))) }
            let tail = (available + 1) / 2
            return String(scalars.prefix(available - tail)) + omission + String(scalars.suffix(tail))
        }
        return .init(prompt: shorten(prompt, to: promptLimit), reply: shorten(reply, to: replyLimit))
    }

    /// One earlier, clearly related user constraint can displace the oldest
    /// of six recent replies. Never mine assistant prose for user instructions.
    /// Only on-device chat supplies more than six owner-filtered exchanges.
    static func candidates(_ exchanges: [Self], for message: String) -> [Self] {
        var recent = Array(exchanges.suffix(6))
        guard exchanges.count > 6 else { return recent }
        let ignore: Set<String> = ["hvad", "hvilken", "hvordan", "hvorfor", "skal", "eller", "ændre", "samme",
                                   "gerne", "ikke", "uden", "bliver", "mere", "find", "svar", "lige", "dette"]
        func terms(_ text: String) -> Set<String> {
            Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }
                .filter { $0.count >= 4 && $0.contains(where: \.isLetter) }.map(String.init)).subtracting(ignore)
        }
        let subject = terms(message)
        guard !subject.isEmpty else { return recent }
        // Keep the latest matching constraint, including a newer correction.
        // An older rule does not override a newer one already inside the window.
        for (index, turn) in exchanges.suffix(20).reversed().enumerated() {
            guard turn.prompt.range(of: #"\b(?:kun|uden|aldrig|skal|maks(?:imum)?|mindst|budget|højst|rettelse|i stedet|ændr|behold|favorit\w*|yndlings\w*|only|must|instead)\b"#,
                                    options: [.regularExpression, .caseInsensitive]) != nil,
                  !terms(turn.prompt).isDisjoint(with: subject) else { continue }
            if index >= 6 { recent[0] = turn }
            break
        }
        return recent
    }

    /// Keep a fair share of context for earlier turns. The native tokenizer
    /// still has final say, as in SwiftKilde/LokalKontekst.indenForGraensen.
    static func recent(_ exchanges: [Self], for message: String) -> [Self] {
        let candidates = Self.candidates(exchanges, for: message)
        var remaining = 3_000 - message.unicodeScalars.count
        let cost = candidates.reduce(0) { $0 + $1.prompt.unicodeScalars.count + $1.reply.unicodeScalars.count + 24 }
        if cost <= remaining { return Array(candidates) }
        var recent: [Self] = []
        for (index, turn) in candidates.reversed().enumerated() {
            let available = remaining - 24
            guard available >= 32 else { break }
            let earlier = candidates.count - index - 1
            let reserve = min(available / 2, earlier * 280)
            let share = available - reserve
            let promptLimit = min(480, turn.prompt.unicodeScalars.count,
                                  max(share / 2, share - turn.reply.unicodeScalars.count))
            let clipped = turn.excerpt(promptLimit: promptLimit, replyLimit: min(960, share - promptLimit))
            recent.append(clipped)
            remaining -= clipped.prompt.unicodeScalars.count + clipped.reply.unicodeScalars.count + 24
        }
        return Array(recent.reversed())
    }

    /// On token overflow shrink a long assistant turn before losing an
    /// entire exchange. The system prompt and current question are never cut.
    static func compactedAnswer(_ answers: [String]) -> (index: Int, text: String)? {
        guard let index = answers.indices.max(by: { answers[$0].utf8.count < answers[$1].utf8.count }) else { return nil }
        let answer = answers[index]
        let count = answer.unicodeScalars.count
        guard count > 180 else { return nil }
        let compact = Self(prompt: "", reply: answer).excerpt(promptLimit: 0, replyLimit: max(90, count / 2))
        return (index, compact.reply)
    }

    static func studioHistory(_ exchanges: [Self], tokenBudget: Int) -> [Self] {
        // The studio estimates one token per three UTF-8 bytes and reserves 16 per message pair.
        func cost(_ turn: Self) -> Int { (turn.prompt.utf8.count + 2) / 3 + (turn.reply.utf8.count + 2) / 3 + 16 }
        var remaining = tokenBudget
        var recent: [Self] = []
        for turn in exchanges.suffix(8).reversed() {
            guard remaining >= 18 else { break }
            var candidate = turn
            var scalarLimit = min(1_440, (remaining - 16) * 3)
            while cost(candidate) > remaining {
                let promptLimit = min(turn.prompt.unicodeScalars.count, scalarLimit / 2)
                candidate = turn.excerpt(promptLimit: promptLimit, replyLimit: scalarLimit - promptLimit)
                scalarLimit /= 2
            }
            guard !candidate.prompt.isEmpty, !candidate.reply.isEmpty else { break }
            recent.append(candidate)
            remaining -= cost(candidate)
        }
        return Array(recent.reversed())
    }
}

extension PhoneModels {
    @MainActor static func replyFailureMessage(_ error: Error, modelID: String, hasPartial: Bool = false) -> String {
        if hasPartial { return "Telefonsvaret blev afbrudt. Dit modelvalg er bevaret." }
        if case .memoryPressure? = error as? GGUFPhoneRuntime.Failure {
            return "Telefonen løb tør for ledig RAM under modelkørslen. Prøv en kortere samtale eller en mindre model. Din model er stadig hentet."
        }
        if case .thermalPressure? = error as? GGUFPhoneRuntime.Failure {
            return "Telefonen er for varm. Lad den køle af før næste måling."
        }
        if case .busy? = error as? LocalComputeError { return "Telefonen arbejder allerede. Prøv igen om lidt." }
        if case .lowMemory? = error as? LocalComputeError {
            let name = textOptions.first(where: { $0.id == modelID })?.name ?? "Telefonmodellen"
            return PhoneMemoryBudget.insufficientMemoryMessage(model: name, requiredMiB: minimumMemory(for: modelID),
                                                               availableBytes: LocalCompute.headroom)
        }
        if case .unavailable? = error as? PhoneModelError { return "Den valgte model er ikke klar. Åbn Lokale modeller, eller vælg PC." }
        if case .contextLimit? = error as? PhoneModelError { return "Beskeden og instruktionerne er for lange til den valgte model. Forkort dem, eller vælg en model med mere kontekst." }
        if case .emptyResponse? = error as? PhoneModelError { return "Den valgte model gav et tomt svar. Prøv igen. Dit modelvalg er bevaret." }
        if let failure = error as? FlashMoEPhone.Failure {
            switch failure {
            case .memory: return "MoE-modellen blev stoppet på grund af hukommelsestryk. Prøv XXS eller Apple."
            case .temperature: return "Telefonen er for varm til MoE-modellen. Lad den køle af."
            case .invalidInput: return "Input er for langt til MoE-modellen. Forkort det, eller vælg en anden model."
            case .unavailable: return "MoE-modellen kræver en tilgængelig Metal-motor."
            case .truncated, .malformed: return "MoE-modellen leverede ikke et fuldstændigt svar."
            }
        }
        if error is GGUFPhoneRuntime.Failure { return AppErrorPresentation(error).title }
        return "Telefonmodellen kunne ikke svare. Prøv igen, eller vælg en anden model."
    }

    @available(iOS 26.0, *)
    static func appleTranscript(instructions: String, history: [ChatExchange]) -> Transcript {
        func segment(_ text: String) -> Transcript.Segment { .text(.init(id: UUID().uuidString, content: text)) }
        var entries: [Transcript.Entry] = [.instructions(.init(segments: [segment(instructions)], toolDefinitions: []))]
        for turn in history {
            entries.append(.prompt(.init(segments: [segment(turn.prompt)])))
            entries.append(.response(.init(assetIDs: [], segments: [segment(turn.reply)])))
        }
        return Transcript(entries: entries)
    }

    @MainActor static func reply(modelID: String, prompt: String, instructions: String = "",
                                 history: [ChatExchange] = [], prefixCache: PhonePromptCache.Scope? = nil, taskMode: Bool = false,
                                 objectReply: Bool = false, reuseChatWeights: Bool = false, update: @escaping (String) -> Void) async throws {
        let modelID = selectionID(for: modelID)
        let gguf = GGUFPhoneModel.installed(id: modelID)
        let effort = ChatEffort.current
        let minimumMiB = gguf?.requiredMemoryMiB(taskMode: taskMode) ?? minimumMemory(for: modelID)
        let reuse = PhoneMemoryBudget.allowsWeightReuse(taskMode: taskMode, chatScope: prefixCache != nil,
                                                        chatDriver: reuseChatWeights)
        try await LocalCompute.run(minimumMiB: minimumMiB, label: "Chat · " + textModelName(modelID),
                                   reuseGGUF: reuse ? gguf : nil, prepare: LocalCompute.prepareForHeavyModel) {
            try await streamReply(modelID: modelID, prompt: prompt, instructions: instructions, history: history,
                                  prefixCache: prefixCache, taskMode: taskMode, objectReply: objectReply,
                                  reuseWeights: reuse, effort: effort, update: update)
        }
    }

    // Called only while holding LocalCompute. Drain even after cancellation so
    // package deletion cannot race a Metal read. Only publish complete JSON.
    @MainActor private static func streamMoE(modelID: String, prompt: String, instructions: String, history: [ChatExchange],
                                            limit: Int, structured: Bool, update: (String) -> Void) async throws {
        guard let folder = SwiftletPack.verifiedFolder(for: modelID) else { throw PhoneModelError.unavailable }
        LocalCompute.beginModelLoad()
        var messages = [["role": "system", "content": instructions.isEmpty ? "Svar på brugerens sprog." : instructions]]
        for exchange in history {
            messages.append(["role":"user", "content":exchange.prompt])
            messages.append(["role":"assistant", "content":exchange.reply])
        }
        messages.append(["role":"user", "content":prompt])
        let (stream, pipe) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let worker = Task { [messages] in
            defer { pipe.finish() }
            return try await FlashMoEPhone.stream(modelDir: folder, messages: messages,
                                                  maxTokens: min(limit, 2048),
                                                  onReady: { await LocalCompute.didLoadModel() }) { snapshot in
                if !structured { pipe.yield(snapshot) }
            }
        }
        do {
            let result = try await withTaskCancellationHandler(operation: {
                for await snapshot in stream where !Task.isCancelled { update(snapshot) }
                return try await worker.value
            }, onCancel: { worker.cancel() })
            try Task.checkCancellation()
            if structured { update(result) }
        } catch FlashMoEPhone.Failure.truncated {
            throw PhoneAgentGenerationError.truncated
        } catch FlashMoEPhone.Failure.invalidInput {
            throw PhoneModelError.contextLimit
        }
    }

    @MainActor private static func streamReply(modelID: String, prompt: String, instructions: String,
                                              history: [ChatExchange], prefixCache: PhonePromptCache.Scope?, taskMode: Bool,
                                              objectReply: Bool, reuseWeights: Bool, effort: ChatEffort, update: @escaping (String) -> Void) async throws {
        var answer = ""
        let replyLimit = effort.tokens(task: taskMode, structured: objectReply)
        LocalCompute.engineLabel = "Lokal tekstmodel"
        if SwiftletPack.supports(modelID) {
            LocalCompute.engineLabel = "Swiftlet · MoE"
            try await streamMoE(modelID: modelID, prompt: prompt, instructions: instructions, history: history,
                                limit: replyLimit, structured: objectReply, update: update)
            return
        }
        if modelID == DolphinPhoneRuntime.modelID {
            LocalCompute.engineLabel = "Dolphin · CPU + GPU"
            try await DolphinPhoneRuntime.streamInComputeSlot(prompt: prompt, instructions: instructions,
                                                              history: history, update: update)
            return
        } else if let model = GGUFPhoneModel.installed(id: modelID) {
            LocalCompute.engineLabel = "GGUF · automatisk grafikvalg"
            let report = try await GGUFPhoneRuntime.generate(model, prompt: prompt, instructions: instructions,
                                                    history: history, maximumTokens: Int32(replyLimit), prefixCache: prefixCache,
                                                    taskContext: taskMode, objectReply: objectReply,
                                                    reuseWeights: reuseWeights, update: update)
            if objectReply && report.reachedLimit { throw PhoneAgentGenerationError.truncated }
            return
        } else if modelID == "apple" {
            LocalCompute.engineLabel = "Apple Intelligence"
            guard #available(iOS 26.0, *), appleAvailable else { throw PhoneModelError.unavailable }
            let defaults = "Svar kort på brugerens sprog. Du har kun adgang til teksten i chatten."
            let rules = instructions.isEmpty ? defaults : instructions
            let session = history.isEmpty ? LanguageModelSession(instructions: rules)
                : LanguageModelSession(transcript: appleTranscript(instructions: rules, history: history))
            LocalCompute.didLoadModel()
            var appleLimit = replyLimit
            #if compiler(>=6.3)
            if #available(iOS 26.4, *) {
                // Measure the exact transcript and preserve constraints. Never silently
                // discard source turns to squeeze in a reply or truncate a tool call.
                let apple = SystemLanguageModel.default
                let prior = try await apple.tokenCount(for: session.transcript)
                let next = try await apple.tokenCount(for: Prompt(prompt))
                try Task.checkCancellation()
                let available = apple.contextSize - prior - next - (objectReply ? 256 : 64)
                guard available >= (objectReply ? 256 : 96) else { throw PhoneModelError.contextLimit }
                appleLimit = min(replyLimit, available)
            }
            #endif
            let options = GenerationOptions(maximumResponseTokens: appleLimit)
            if objectReply && instructions == AgentContinuation.rules {
                let result = try await session.respond(to: prompt, generating: PhoneAppleContinuation.self, options: options)
                try Task.checkCancellation()
                var fields = ["relation": result.content.relation]
                fields["edit"] = result.content.edit
                let data = try JSONSerialization.data(withJSONObject: fields)
                answer = String(decoding: data, as: UTF8.self)
                _ = try AgentContinuation.decision(answer)
                update(answer)
            } else if objectReply && instructions == AgentResultReview.rules {
                let result = try await session.respond(to: prompt, generating: PhoneAppleVerdict.self, options: options)
                try Task.checkCancellation()
                let fields: [String: Any] = ["pass": result.content.pass, "issue": result.content.issue]
                let data = try JSONSerialization.data(withJSONObject: fields)
                answer = String(decoding: data, as: UTF8.self)
                _ = try AgentResultReview.parse(answer)
                update(answer)
            } else {
                for try await snapshot in session.streamResponse(to: prompt, options: options) {
                    try Task.checkCancellation()
                    answer = snapshot.content
                    update(answer)
                }
            }
        } else {
            guard let folder = installedDirectory(modelID) else { throw PhoneModelError.unavailable }
            if let variant = QwenPhoneRuntime.Variant(modelID: modelID) {
                _ = try await QwenPhoneRuntime.generate(variant, folder: folder, prompt: prompt, instructions: instructions,
                                                       history: history, maxTokens: replyLimit, update: update)
                return
            }
            var messages: [CoreMLLLM.Message] = []
            if !instructions.isEmpty { messages.append(.init(role: .system, content: instructions)) }
            for exchange in history {
                messages.append(.init(role: .user, content: exchange.prompt))
                messages.append(.init(role: .assistant, content: exchange.reply))
            }
            messages.append(.init(role: .user, content: prompt))
            _ = try await streamCoreML(folder: folder, modelID: modelID, messages: messages, maxTokens: replyLimit) {
                answer = $0
                update(answer)
            }
        }
        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PhoneModelError.emptyResponse
        }
    }

    @MainActor private static func streamCoreML(
        folder: URL, modelID: String, messages: [CoreMLLLM.Message], maxTokens: Int = 384,
        update: @escaping (String) -> Void
    ) async throws -> Double {
        let units: [MLComputeUnits] = [.cpuAndNeuralEngine, .cpuOnly]
        for (attempt, computeUnits) in units.enumerated() {
            var answer = ""
            do {
                LocalCompute.beginModelLoad()
                LocalCompute.engineLabel = computeUnits == .cpuOnly ? "Core ML · CPU" : "Core ML · CPU + Neural Engine"
                let model = try await CoreMLLLM.load(from: folder, computeUnits: computeUnits)
                try Task.checkCancellation()
                LocalCompute.didLoadModel()
                for await token in try await model.stream(messages, maxTokens: maxTokens) {
                    try Task.checkCancellation()
                    answer += token
                    update(answer)
                }
                try Task.checkCancellation()
                // The upstream AsyncStream finishes silently when inference throws.
                guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PhoneModelError.emptyResponse
                }
                return model.tokensPerSecond
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      attempt + 1 < units.count, LocalCompute.headroom > 768 * 1_048_576,
                      ProcessInfo.processInfo.thermalState != .critical else { throw error }
                AppDiagnostics.record(error)
            }
        }
        throw PhoneModelError.emptyResponse
    }

    @MainActor static func benchmark(modelID: String, progress: @escaping (String) -> Void = { _ in }) async throws -> String {
        let modelID = selectionID(for: modelID)
        let prompt = "In one short English sentence, explain this message: I wud lik to boock a tabel for too on Fryday."
        let limit = 64
        return try await LocalCompute.run(minimumMiB: minimumMemory(for: modelID), label: "Modelprøve · " + textModelName(modelID),
                                          prepare: LocalCompute.prepareForHeavyModel) {
            progress("Indlæser modellen og venter på første tekst…")
            let start = ContinuousClock.now
            var firstText: ContinuousClock.Instant?
            var reply = ""
            var rate: Double?
            var memory: UInt64?
            var tokenUsage: PhoneInferenceTokenUsage?
            var rateSuffix = ""
            let update: (String) -> Void = { snapshot in
                reply = snapshot
                if firstText == nil, !snapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    firstText = .now
                    progress("Modellen skriver prøvesvaret…")
                }
            }
            if SwiftletPack.supports(modelID) {
                try await streamMoE(modelID: modelID, prompt: prompt, instructions: "", history: [], limit: limit,
                                    structured: false, update: update)
                memory = LocalCompute.footprint()
            } else if modelID == DolphinPhoneRuntime.modelID {
                try await DolphinPhoneRuntime.streamInComputeSlot(prompt: prompt, instructions: "", history: [],
                                                                  maximumTokens: limit, update: update)
            } else if let model = GGUFPhoneModel.installed(id: modelID) {
                let result = try await GGUFPhoneRuntime.generate(model, prompt: prompt, instructions: "",
                    history: [], maximumTokens: Int32(limit), recordProfile: true, update: update)
                rate = result.tokensPerSecond
                memory = result.footprint
                tokenUsage = result.tokenUsage
            } else if modelID == "apple" {
                guard #available(iOS 26.0, *), appleAvailable else { throw PhoneModelError.unavailable }
                let session = LanguageModelSession()
                LocalCompute.didLoadModel()
                let options = GenerationOptions(maximumResponseTokens: limit)
                for try await snapshot in session.streamResponse(to: prompt, options: options) {
                    try Task.checkCancellation()
                    update(snapshot.content)
                }
            } else if let folder = installedDirectory(modelID) {
                if let variant = QwenPhoneRuntime.Variant(modelID: modelID) {
                    let result = try await QwenPhoneRuntime.generate(variant, folder: folder, prompt: prompt,
                        instructions: "", maxTokens: limit, update: update)
                    rate = result.rate
                    rateSuffix = " inkl. promptbehandling"
                } else {
                    rate = try await streamCoreML(folder: folder, modelID: modelID,
                        messages: [.init(role: .user, content: prompt)], maxTokens: limit, update: update)
                }
            } else { throw PhoneModelError.unavailable }
            try Task.checkCancellation()
            guard let firstText, !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PhoneModelError.emptyResponse }
            func elapsed(to end: ContinuousClock.Instant) -> String {
                let parts = start.duration(to: end).components
                let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
                return seconds.formatted(.number.precision(.fractionLength(1)))
            }
            var lines = [textModelName(modelID), "Første tekst: \(elapsed(to: firstText)) sek. · Hele svaret: \(elapsed(to: .now)) sek."]
            if let rate, rate.isFinite, rate > 0 {
                lines.append("\(rate.formatted(.number.precision(.fractionLength(1)))) tokens/sek.\(rateSuffix)")
            }
            if let tokenUsage {
                lines.append("Tokens · nyt input: \(tokenUsage.newInput) · læst fra cache: \(tokenUsage.cachedInput) · gemt i cache: \(tokenUsage.cacheWrites) · genereret: \(tokenUsage.output)")
            }
            if let memory { lines.append("RAM målt under testen: " + ModelDiskStorage.gigabytes(Int64(memory))) }
            return lines.joined(separator: "\n") + "\n\nPrøvesvar: " + reply
        }
    }
}

@MainActor @Observable final class PhoneBenchmarkRun {
    private(set) var modelID: String?
    private(set) var notice: String?
    private(set) var result: String?
    private(set) var task: Task<Void, Never>?
    var isRunning: Bool { task != nil }

    func start(modelID: String, measure: @escaping @MainActor (String, @escaping (String) -> Void) async throws -> String = PhoneModels.benchmark) {
        guard task == nil else { return }
        self.modelID = modelID
        result = nil
        notice = "Venter på telefonens modelmotor…"
        task = Task {
            defer { task = nil }
            do {
                try Task.checkCancellation()
                let report = try await measure(modelID) { if !Task.isCancelled { self.notice = $0 } }
                try Task.checkCancellation()
                result = report
                notice = nil
            } catch {
                if Task.isCancelled || error is CancellationError { notice = "Målingen blev afbrudt. Du kan starte den igen." }
                else if case LocalComputeError.busy = error { notice = "Telefonen arbejder allerede. Prøv igen om lidt." }
                else if case LocalComputeError.lowMemory = error { notice = "Der er for lidt fri hukommelse. Vælg en mindre model." }
                else if case PhoneModelError.unavailable = error { notice = "Modellen er ikke længere klar. Vælg en anden model." }
                else if case PhoneModelError.emptyResponse = error { notice = "Modellen gav intet svar på prøven. Prøv en anden model." }
                else { AppDiagnostics.record(error); notice = "Modellen kunne ikke gennemføre prøven. Vælg en anden model." }
            }
        }
    }

    func stop() {
        guard let task, !task.isCancelled else { return }
        notice = "Stopper målingen…"
        task.cancel()
    }
}
