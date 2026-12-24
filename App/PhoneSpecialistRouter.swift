import Foundation

/// A role only ranks local, available models. The task coordinator owns tools,
/// permissions, thread identity, and approval. No role grants an action.
enum PhoneSpecialistRole: String, CaseIterable, Identifiable, Codable, Sendable {
    case chat, agent, research, code, vision, review
    var id: String { rawValue }
    var title: String {
        switch self {
        case .chat: "Samtale"
        case .agent: "Agentopgaver"
        case .research: "Research"
        case .code: "Programmering"
        case .vision: "Billedforståelse"
        case .review: "Kontrol"
        }
    }
    var detail: String {
        switch self {
        case .chat: "Samtaler, forklaringer og korte tekster."
        case .agent: "Planlæg og udfør opgaver i flere trin."
        case .research: "Undersøg spørgsmål og sammenhold kilder."
        case .code: "Forklar, skriv og gennemgå kode."
        case .vision: "Læs billeder og skærmbilleder lokalt. Kræver installeret billedstøtte."
        case .review: "Når du beder om et tjek af tal, påstande eller dokumenter."
        }
    }

    // Kilde/SwiftKilde/AgentKerne/SelectedMemory.swift: words + reviewedMemories.
    // Rank short capability descriptions by overlapping words. No matching
    // against individual fixtures, document text, or previous private chats.
    private static func words(_ text: String) -> Set<String> {
        let pieces = text.lowercased().components(separatedBy: CharacterSet.letters
            .union(.nonBaseCharacters).union(.decimalDigits).inverted)
        return Set(pieces.filter { $0.utf16.count > 2 }.map { word in
            // Compare Danish infinitive/present/imperative forms without
            // a per-question dictionary. Keep short stems such as "søg".
            let normalized = word.replacingOccurrences(of: "é", with: "e")
            for ending in ["er", "e"] where normalized.hasSuffix(ending) && normalized.count >= ending.count + 3 {
                var stem = normalized.dropLast(ending.count)
                if stem.last == stem.dropLast().last { stem = stem.dropLast() }
                return String(stem)
            }
            return normalized
        })
    }

    private static let signals: [(Self, Set<String>)] = [
        (.code, words("swift swiftui python typescript javascript kode programkoden kildekode programmering programmér kodefejl debug kompilering compileren fejlfind script sql rust html css json regex compiler traceback refactor refaktorer kotlin bash powershell")),
        (.review, words("gennemgå efterprøv kontrollér kontroller tjek verificér verificer efterregn dobbelttjek kvalitetssikre faktatjek valider korrekturlæs review validate verify uoverensstemmelser")),
        (.research, words("research søg søge undersøg undersøge sammenlign kilder kilderne kildehenvisninger dokumentation nyeste seneste aktuelle search investigate lookup"))
    ]
    static func infer(text: String, agent: Bool, image: Bool) -> Self {
        if image { return .vision }
        let terms = words(String(text.prefix(2048)))
        var selected: Self = agent ? .agent : .chat
        var strength = 0
        for (role, hints) in signals where agent || role == .code {
            let hits = hints.intersection(terms).count
            if hits > strength { selected = role; strength = hits }
        }
        return selected
    }

    static func dispatch(text: String, agent: Bool, lookup: Bool, personalLookup: Bool = false) -> Self {
        // “Tjek mine seneste mails” is a tool task, even though “tjek” and
        // “seneste” would independently suggest review or web research.
        if personalLookup { return .agent }
        if lookup { return .research }
        return .infer(text: text, agent: agent, image: false)
    }
}

enum PhoneSpecialistOutcome: String, Codable, Sendable {
    case verified, delivered, failed, corrected, helpful, toolFailure

    var feedback: Bool { self == .corrected || self == .helpful }
}

struct PhoneSpecialistStat: Identifiable, Equatable, Sendable {
    let role: PhoneSpecialistRole
    let modelID: String
    var id: String { role.rawValue + "/" + modelID }
    var verified = 0, delivered = 0, failed = 0, corrected = 0, helpful = 0, toolFailure = 0

    /// A delivery is not proof of quality. Do not penalise a model just
    /// because a third-party service failed. Shrink sparse evidence to zero.
    var adjustment: Int {
        let seen = verified + delivered + failed
        guard seen >= 3 else { return 0 }
        let points = verified * 18 + helpful * 30 - failed * 30 - corrected * 42
        return max(-32, min(18, points / (seen + 2)))
    }
}

struct PhoneSpecialistHistory: Codable {
    private struct Observation: Codable {
        let event: UUID
        let role: PhoneSpecialistRole
        let modelID: String
        let outcome: PhoneSpecialistOutcome
    }
    private var observations: [Observation] = []
    private(set) var learningEnabled = false
    private var choices: [String: String] = [:]
    mutating func enable(_ value: Bool) { learningEnabled = value }
    func overrideID(for role: PhoneSpecialistRole) -> String? { choices[role.rawValue] }
    mutating func setOverride(_ id: String?, for role: PhoneSpecialistRole) { choices[role.rawValue] = id }
    mutating func forget(_ modelID: String, includingOverride: Bool) {
        observations.removeAll { $0.modelID == modelID }
        if includingOverride { choices = choices.filter { $0.value != modelID } }
    }
    mutating func resetLearning() { observations.removeAll() }
    // Kilde SelectedSessions.takeFrame: newer evidence supersedes the
    // previous frame. Count one outcome per turn and a separate feedback flag.
    mutating func record(role: PhoneSpecialistRole, modelID: String,
                         outcome: PhoneSpecialistOutcome, eventID: String) {
        guard learningEnabled, !modelID.isEmpty, modelID.utf8.count <= 160 else { return }
        let feedback = outcome.feedback
        guard feedback == eventID.hasPrefix("feedback-"),
              let id = UUID(uuidString: feedback ? String(eventID.dropFirst(9)) : eventID) else { return }
        if feedback {
            guard observations.contains(where: {
                $0.event == id && $0.modelID == modelID && $0.role == role && !$0.outcome.feedback
            }) else { return }
        }
        if let prior = observations.firstIndex(where: { $0.event == id && $0.outcome.feedback == feedback }) {
            let old = observations[prior]
            guard old.modelID == modelID, old.role == role, old.outcome != .verified else { return }
            observations.remove(at: prior)
        }
        observations.append(.init(event: id, role: role, modelID: modelID, outcome: outcome))
        while observations.count > 256 {
            let oldest = observations[0].event
            observations.removeAll { $0.event == oldest }
        }
    }
    mutating func retract(eventID: String) {
        guard eventID.hasPrefix("feedback-"), let id = UUID(uuidString: String(eventID.dropFirst(9))) else { return }
        observations.removeAll { $0.event == id && $0.outcome.feedback }
    }
    var stats: [PhoneSpecialistStat] {
        var grouped = [String: PhoneSpecialistStat]()
        for sample in observations {
            let initial = PhoneSpecialistStat(role: sample.role, modelID: sample.modelID)
            var stat = grouped[initial.id] ?? initial
            switch sample.outcome {
            case .verified: stat.verified += 1
            case .delivered: stat.delivered += 1
            case .failed: stat.failed += 1
            case .corrected: stat.corrected += 1
            case .helpful: stat.helpful += 1
            case .toolFailure: stat.toolFailure += 1
            }
            grouped[stat.id] = stat
        }
        return grouped.values.sorted { $0.id < $1.id }
    }
}

struct PhoneSpecialistOption {
    let model: ModelRouter.Candidate
    let chatMiB: UInt64
    let taskMiB: UInt64
    var chatScore = 0
    var agentScore = 0

    func cost(_ role: PhoneSpecialistRole) -> UInt64 {
        role == .chat || role == .vision ? chatMiB : taskMiB
    }
    func eligible(_ role: PhoneSpecialistRole) -> Bool {
        model.ready && model.location == .phone && !model.id.isEmpty && (role != .vision || model.acceptsImages)
    }
}

enum PhoneSpecialistPolicy {
    // Measure the input the user selected without feeding attachment text,
    // filenames or prior conversations into the role classifier or history.
    static func demanding(_ role: PhoneSpecialistRole, text: String, additionalScalars: Int) -> Bool {
        guard role != .vision else { return false }
        if longInput(text, additionalScalars: additionalScalars) { return true }
        let sample = text.prefix(2_048)
        // Cost hints only. No classification of content in files, no extra
        // access and no opt-in to a different execution location or MoE.
        let clauses = sample.split(whereSeparator: { ".!?\n;".contains($0) }).filter { $0.contains(where: \.isLetter) }
        return (role != .chat && (additionalScalars > 0 || clauses.count > 1)) ||
            sample.split(whereSeparator: \.isWhitespace).count >= 58
    }

    static func longInput(_ text: String, additionalScalars: Int = 0) -> Bool {
        let remaining = 1_000 - min(1_000, max(0, additionalScalars))
        return additionalScalars > 1_000 || text.unicodeScalars.prefix(remaining + 1).count > remaining
    }

    static func choose(_ role: PhoneSpecialistRole, options: [PhoneSpecialistOption],
                       history: PhoneSpecialistHistory, availableMiB: UInt64,
                       fallbackID: String? = nil, useOverride: Bool = true, long: Bool = false,
                       conserve: Bool = false, thorough: Bool = false) -> ModelRouter.Selection? {
        let usable = options.filter { $0.eligible(role) }
        // Explicit role choices never silently switch, even when memory is tight.
        // Leave the actual warm/cold memory check to the existing exclusive queue.
        if useOverride, let preferred = history.overrideID(for: role) {
            guard let item = usable.first(where: { $0.model.id == preferred }) else { return nil }
            return .init(candidate: item.model, reason: "\(role.title) · dit faste valg.")
        }
        let stats = history.learningEnabled ? history.stats.filter { $0.role == role } : []
        let fits = usable.filter { $0.cost(role) <= availableMiB }
        // An active, releasable lease can make a cold estimate look too high.
        // Choose the lightest in that case, never bypass the runtime's final check.
        let pool = fits.isEmpty ? usable : fits
        // A soft margin for the UI and short-lived allocations. Never promote
        // a rejected candidate or relax the runtime's actual RAM requirement.
        let margin = min(384, availableMiB / 10)
        func tight(_ item: PhoneSpecialistOption) -> Bool {
            item.cost(role) > availableMiB - margin
        }
        let roomierAlternative = fits.contains { !tight($0) }
        let preferLong = long && role != .vision
        func score(_ item: PhoneSpecialistOption) -> Int {
            let c = item.model
            var value = role == .chat ? item.chatScore : item.agentScore
            if role == .vision { value = 0 }
            // Legacy rank can reflect array order. It may settle an unmeasured
            // choice, but must not outweigh evidence just because a model was first.
            if value == 0 && c.id == fallbackID { value += 3 }
            if c.favorite { value += 4 }
            if c.defaultChoice { value += 3 }
            if c.code && role == .code { value += 16 }
            if c.longContext && preferLong { value += 16 }
            if roomierAlternative && tight(item) { value -= 6 }
            // Apple gets a responsiveness prior only for short conversation,
            // never a bonus on claims of quality or evidence from another role.
            if c.id == "apple", role == .chat, !long, !thorough { value += 16 }
            if thorough, !conserve, role != .vision, item.agentScore > 0 {
                // A short conversation score is weak evidence for long,
                // multi-part requests. Retain the measured task prior.
                value += role == .chat ? item.agentScore : min(5, item.agentScore / 3)
            }
            if conserve, role != .vision {
                value += max(0, 20 - Int(min(20, item.cost(role) / 192)))
            }
            return value + (stats.first { $0.modelID == c.id }?.adjustment ?? 0)
        }
        let winner = pool.min { a, b in
            let lhs = a.cost(role), rhs = b.cost(role)
            if fits.isEmpty && lhs != rhs { return lhs < rhs }
            let x = score(a), y = score(b)
            if x != y { return x > y }
            return lhs == rhs ? a.model.id < b.model.id : lhs < rhs
        }
        guard let winner else { return nil }
        let basis: String
        if fits.isEmpty { basis = "Mindst RAM-behov. Pladsen kontrolleres igen før start." }
        else if role == .vision { basis = "Installeret billedstøtte." }
        else if role == .code && winner.model.code { basis = "Modellen har kodestøtte." }
        else if preferLong && winner.model.longContext { basis = "Langt input og støtte til længere tekster." }
        else if conserve { basis = "Lavt RAM-forbrug prioriteret." }
        else if winner.model.id == "apple" && role == .chat && !long && !thorough { basis = "Kort samtale med Apples lokale model." }
        else if (stats.first { $0.modelID == winner.model.id }?.adjustment ?? 0) > 0 { basis = "Gode lokale erfaringer med denne opgavetype." }
        else if (role == .chat ? winner.chatScore : winner.agentScore) > 0 { basis = "Tidligere modeltest indgår i valget." }
        else if winner.model.favorite { basis = "En af dine lokale favoritter." }
        else if winner.model.defaultChoice { basis = "Din lokale standardmodel." }
        else { basis = "Klar på iPhone." }
        let ram = "Anslået \(winner.cost(role)) MiB af \(availableMiB) MiB ledig RAM."
        return .init(candidate: winner.model, reason: "\(role.title) · \(basis) \(ram)")
    }
}

/// iPhone only. Only opaque turn identifiers and counters are persisted.
/// Neither model weights nor chat messages are copied by the selector.
@MainActor
enum PhoneSpecialistRouter {
    nonisolated static let revisionKey = "faded.phone.specialists.revision.v1"
    private static let key = "faded.phone.specialists.history.v1"
    private static var history: PhoneSpecialistHistory {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode(PhoneSpecialistHistory.self, from: data)
        else { return PhoneSpecialistHistory() }
        return value
    }
    private static func update(_ body: (inout PhoneSpecialistHistory) -> Void) {
        var next = history
        body(&next)
        let store = UserDefaults.standard
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(next), store.data(forKey: key) != data else { return }
        store.set(data, forKey: key)
        store.set(store.integer(forKey: revisionKey) &+ 1, forKey: revisionKey)
    }
    static var learningEnabled: Bool {
        get { history.learningEnabled }
        set { update { $0.enable(newValue) } }
    }
    static var stats: [PhoneSpecialistStat] { history.stats }
    static func overrideID(for role: PhoneSpecialistRole) -> String? { history.overrideID(for: role) }
    static func setOverride(_ id: String?, for role: PhoneSpecialistRole) {
        if let id, !candidates(for: role).contains(where: { $0.id == id }) { return }
        update { $0.setOverride(id, for: role) }
    }
    static func resetLearning() { update { $0.resetLearning() } }
    static func forget(modelID: String) { update { $0.forget(modelID, includingOverride: false) } }
    static func forgetModel(_ id: String) { update { $0.forget(id, includingOverride: true) } }
    static func record(role: PhoneSpecialistRole, modelID: String, outcome: PhoneSpecialistOutcome, eventID: String) {
        guard learningEnabled, PhoneModels.isReady(modelID) else { return }
        update { $0.record(role: role, modelID: modelID, outcome: outcome, eventID: eventID) }
    }
    static func retract(eventID: String) { update { $0.retract(eventID: eventID) } }

    static func candidates(for role: PhoneSpecialistRole) -> [ModelRouter.Candidate] {
        let store = UserDefaults.standard
        let favorites = PhoneModels.favoriteIDs(from: store.string(forKey: PhoneModels.favoritesKey) ?? "")
        let preferred = PhoneModels.effectiveModelID(store.string(forKey: PhoneModels.selectionKey) ?? "")
        let cameras = Set(PhoneModels.readyVisionModelIDs)
        var seen = Set<String>()
        return PhoneModels.textOptions.compactMap { item in
            let id = item.id
            guard seen.insert(id).inserted, PhoneModels.isReady(id),
                  role != .vision || cameras.contains(id) else { return nil }
            return ModelRouter.candidate(id: id, name: item.name, location: .phone, ready: true,
                                         capabilities: PhoneModels.routingCapabilities(for: id),
                                         imageReady: cameras.contains(id), favorite: favorites.contains(id),
                                         defaultChoice: id == preferred)
        }
    }

    private static func options(_ list: [ModelRouter.Candidate]) -> [PhoneSpecialistOption] {
        list.compactMap { item in
            guard item.location == .phone && item.ready && PhoneModels.isReady(item.id) else { return nil }
            if let file = GGUFPhoneModel.installed(id: item.id) {
                let score = tested(file)
                return PhoneSpecialistOption(model: item,
                    chatMiB: GGUFPhoneRuntime.routingMiB(for: file, taskMode: false),
                    taskMiB: GGUFPhoneRuntime.routingMiB(for: file, taskMode: true),
                    chatScore: score?.chat ?? 0, agentScore: score?.agent ?? 0)
            }
            let cost = PhoneModels.minimumMemory(for: item.id)
            return PhoneSpecialistOption(model: item, chatMiB: cost, taskMiB: cost)
        }
    }
    // A runtime capability, not a permission or a model-quality claim.
    static func supportsAgentProfile(_ id: String) -> Bool {
        GGUFPhoneModel.installed(id: id)?.supportsAdaptiveAgent == true
    }

    static func usesCompactPrompt(_ id: String) -> Bool {
        guard let file = GGUFPhoneModel.installed(id: id) else { return false }
        return file.usesCompactQwenProfile || file.supportsAdaptiveAgent
    }

    static func partner(for model: String, role: PhoneSpecialistRole,
                        candidates: [ModelRouter.Candidate]) -> String? {
        let snapshot = history
        guard role != .vision, snapshot.overrideID(for: role) == nil,
              snapshot.overrideID(for: .review) == nil,
              model == "apple" || supportsAgentProfile(model) else { return nil }
        let memory = LocalCompute.headroom / 1_048_576
        let alternatives = candidates.filter { candidate in
            candidate.location == .phone && candidate.ready &&
            (model == "apple" ? supportsAgentProfile(candidate.id) : candidate.id == "apple")
        }
        let safe = options(alternatives).filter { item in
            item.taskMiB <= memory && (!snapshot.learningEnabled ||
                !snapshot.stats.contains { $0.role == .review && $0.modelID == item.model.id && $0.adjustment < -10 })
        }
        // Do not let enumeration order decide which approved reviewer to load.
        return PhoneSpecialistPolicy.choose(.review, options: safe, history: snapshot,
            availableMiB: memory, useOverride: false)?.candidate.id
    }

    static func select(role: PhoneSpecialistRole, text: String, candidates: [ModelRouter.Candidate],
                       fallback: ModelRouter.Selection?, conserve: Bool = false, thorough: Bool = false,
                       additionalScalars: Int = 0) -> ModelRouter.Selection? {
        let pin = history.overrideID(for: role)
        if pin == nil, thorough, !conserve, role == .research || role == .agent || role == .code,
           UserDefaults.standard.bool(forKey: SwiftletPack.thoroughKey),
           let large = candidates.first(where: { $0.id == SwiftletPack.id && $0.ready && $0.location == .phone }),
           SwiftletPack.ready, LocalCompute.headroom / 1_048_576 >= PhoneModels.minimumMemory(for: large.id) {
            return .init(candidate: large, reason: "Grundig · du har valgt 35B til krævende opgaver.")
        }
        let allowed = candidates.filter { !SwiftletPack.supports($0.id) || pin == $0.id }
        let detailed = thorough || (!conserve && PhoneSpecialistPolicy.demanding(role, text: text,
                                                                              additionalScalars: additionalScalars))
        return PhoneSpecialistPolicy.choose(role, options: options(allowed), history: history,
                                      availableMiB: LocalCompute.headroom / 1_048_576,
                                      fallbackID: fallback?.candidate.id,
                                      long: PhoneSpecialistPolicy.longInput(text, additionalScalars: additionalScalars),
                                      conserve: conserve, thorough: detailed)
    }
    static func recommendations() -> [PhoneSpecialistRole: ModelRouter.Selection] {
        let list = candidates(for: .chat).filter { !SwiftletPack.supports($0.id) }
        let ready = options(list)
        let memory = LocalCompute.headroom / 1_048_576
        let snapshot = history
        var results = [PhoneSpecialistRole: ModelRouter.Selection]()
        for role in PhoneSpecialistRole.allCases {
            let fallback = ModelRouter.choose(text: role == .code ? "kode" : "", hasImage: role == .vision, candidates: list)
            results[role] = PhoneSpecialistPolicy.choose(role, options: ready, history: snapshot,
                availableMiB: memory, fallbackID: fallback?.candidate.id, useOverride: false)
        }
        return results
    }
    static func automatic(for role: PhoneSpecialistRole) -> ModelRouter.Selection? { recommendations()[role] }

    // Desktop screening is a weak prior only. Filename + size identify a
    // likely match, not a cryptographic guarantee or an iPhone measurement.
    private static func tested(_ file: GGUFPhoneModel) -> (chat: Int, agent: Int, note: String)? {
        // A PC run is a weak prior only. Device availability and measured outcomes still win.
        if file.isQwenHauhau {
            return (7, 15, "PC-prøve · 47/50 i alt · 30/30 med flere trin")
        }
        let chat, agent: Int
        let extended: Bool
        switch (file.url.lastPathComponent, file.bytes) {
        case ("Qwen3.5-9B-UD-IQ3_XXS.gguf", 4_016_235_744):
            (chat, agent, extended) = (14, 24, true)
        case ("Qwen3-4B-Instruct-2507-Q4_K_M.gguf", 2_497_281_120):
            (chat, agent, extended) = (13, 24, false)
        case ("Qwen3.5-4B-Q4_K_M.gguf", 2_740_937_888):
            (chat, agent, extended) = (11, 22, false)
        case ("Qwen3.5-2B-Q4_K_M.gguf", 1_280_835_840):
            (chat, agent, extended) = (11, 6, false)
        case ("granite-4.0-micro-Q4_K_M.gguf", 2_099_502_528):
            (chat, agent, extended) = (10, 7, false)
        case ("Ministral-3-3B-Instruct-2512-Q4_K_M.gguf", 2_146_497_824):
            (chat, agent, extended) = (10, 12, false)
        default: return nil
        }
        // Group the two leading short-answer results together so the
        // lower-memory model wins a tie. Only XXS has the larger 240/300 run.
        let chatPrior = chat >= 13 ? 12 : max(1, chat - 6)
        let agentPrior = min(15, max(-8, agent - 13) + (extended ? 4 : 0))
        let comparison = extended ? "PC-prøve · 48/50 i alt · 29/30 med flere trin. Tidligere prøve · " : "PC-test · "
        return (chatPrior, agentPrior, comparison + "korte svar \(chat)/18 · agentopgaver \(agent)/36")
    }
    static func testSummary(for file: GGUFPhoneModel) -> String? { tested(file)?.note }
    static func testSummary(for modelID: String) -> String? {
        guard let file = GGUFPhoneModel.installed(id: modelID) else { return nil }
        return tested(file)?.note
    }
}
