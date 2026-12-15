import Foundation

/// Per-agent instructions shared by local inference, PC chat and the agent's workspace.
/// Kept separate from downloaded models: changing a personality never duplicates a model.
struct AgentBehaviorSettings: Codable, Equatable {
    enum Tone: String, Codable, CaseIterable {
        case natural, warm, direct, calm, creative
        var title: String {
            switch self {
            case .natural: "Som agentens personlighed"
            case .warm: "Varm og personlig"
            case .direct: "Direkte"
            case .calm: "Rolig"
            case .creative: "Kreativ"
            }
        }
    }
    enum Length: String, Codable, CaseIterable {
        case balanced, short, detailed
        var title: String {
            switch self { case .balanced: "Tilpas til opgaven"; case .short: "Korte svar"; case .detailed: "Grundige svar" }
        }
    }
    enum Initiative: String, Codable, CaseIterable {
        case focused, suggest
        var title: String { self == .focused ? "Hold fokus på min opgave" : "Foreslå relevante næste skridt" }
    }
    var tone: Tone = .natural
    var length: Length = .balanced
    var initiative: Initiative = .focused
    var checkWork = true
    var instructions = ""

    static func key(_ bot: UUID) -> String { "agent.behavior.v1." + bot.uuidString.lowercased() }
    static func load(_ bot: UUID, defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key(bot)), let value = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        return value
    }
    func save(_ bot: UUID, defaults: UserDefaults = .standard) throws {
        var value = self
        value.instructions = String(instructions.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_200))
        defaults.set(try JSONEncoder().encode(value), forKey: Self.key(bot))
    }
    var prompt: String {
        let toneCue: String = switch tone {
        case .natural: ""
        case .warm: "Brug en varm, personlig og naturlig tone."
        case .direct: "Svar direkte og undgå fyld."
        case .calm: "Brug en rolig tone og overskuelige forklaringer."
        case .creative: "Vær idérig og legende, når opgaven lægger op til det."
        }
        let lengthCue: String = switch length {
        case .balanced: "Tilpas svarets længde til spørgsmålet."
        case .short: "Hold svar korte, men medtag det nødvendige."
        case .detailed: "Giv en grundig forklaring med relevante detaljer og eksempler."
        }
        return [self == Self() ? "" : "Dette er brugerens aktuelle agentindstillinger. De erstatter modstridende ældre stilønsker i hukommelsen. Følg stadig brugerens konkrete besked.", toneCue, lengthCue,
                initiative == .suggest ? "Foreslå et relevant næste skridt, når det hjælper. Start ikke nye opgaver uden brugerens ønske." : "Hold dig til brugerens aktuelle opgave.",
                checkWork ? "Kontrollér dit arbejde og vær tydelig om, hvad der faktisk er udført, og hvad der ikke kunne kontrolleres." : "",
                instructions.isEmpty ? "" : "Brugerens instruktioner til denne agent: " + String(instructions.prefix(1_200))]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}

enum AgentChatPreferences {
    private static let key = "fadedai.agent.chat.preferences.v1"

    enum Command: Equatable {
        case remember(String, shared: Bool)
        case show
        case clearPersonal
        case clearShared
    }

    struct Entry: Hashable {
        let value: String
        let bot: UUID?
    }

    static func command(_ message: String) -> Command? {
        let clean = message.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let text = normalized(clean)
        if ["vis mine præferencer", "vis mine ønsker", "hvad husker du om mig", "hvad har du gemt om mig"].contains(text) {
            return .show
        }
        if ["glem mine præferencer", "glem mine ønsker", "glem dine ønsker om mig"].contains(text) { return .clearPersonal }
        if ["glem de fælles ønsker", "glem alle fælles præferencer"].contains(text) { return .clearShared }
        let shared = clean.range(of: #"^(?:til|for) alle (?:mine )?agenter\s*[:,]\s*"#, options: [.regularExpression, .caseInsensitive])
        let wish = shared.map { String(clean[$0.upperBound...]) } ?? clean
        guard !AssistantPreferenceSemantics.temporary(wish) else { return nil }
        let remember = #"^(?:(?:kan|vil) du (?:lige )?huske|husk)\s*,?\s*at\s+(?=(?:jeg|min|mit|mine|du)\s+)"#
        if let prefix = wish.range(of: remember, options: [.regularExpression, .caseInsensitive]) {
            let value = String(wish[prefix.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "?!., "))
            guard !value.isEmpty else { return nil }
            return .remember(String(value.prefix(240)), shared: shared != nil)
        }
        if normalized(wish).hasSuffix(" fremover"), let language = AgentReplyQuality.languageCorrection(wish) {
            return .remember(language, shared: shared != nil)
        }
        let ongoing = #"^(?:(?:svar|skriv|forklar|tal)\s+(?:(?:mig|det)\s+)?(?:altid|fremover)\s+|(?:fremover[, ]+)(?:(?:vil jeg gerne have,? at du|skal du|må du gerne)\s+)?(?:svar|skriv|forklar|tal)\w*\s+|kald mig\s+)"#
        if let prefix = wish.range(of: ongoing, options: [.regularExpression, .caseInsensitive]),
           prefix.upperBound < wish.endIndex, !wish.hasSuffix("?") {
            return .remember(String(wish.prefix(240)), shared: shared != nil)
        }
        return nil
    }

    private static func normalized(_ value: String) -> String {
        value.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "?!., "))
    }

    private static func storageKey(_ bot: UUID?) -> String {
        bot.map { key + "." + $0.uuidString.lowercased() } ?? key
    }

    static var values: [String] { values(for: nil) }
    static func values(for bot: UUID?, defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: storageKey(bot)) ?? []
    }

    static func entries(for bot: UUID, defaults: UserDefaults = .standard) -> [Entry] {
        values(for: bot, defaults: defaults).reversed().map { Entry(value: $0, bot: bot) }
            + values(for: nil, defaults: defaults).reversed().map { Entry(value: $0, bot: nil) }
    }

    static func remember(_ value: String, for bot: UUID? = nil, defaults: UserDefaults = .standard) {
        write(value, to: bot, previous: values(for: bot, defaults: defaults), defaults: defaults)
    }

    /// Like SelectedMemory.applyReview in SwiftKilde, compare the snapshot at
    /// review time with the current data. The review and undo never leave RAM.
    struct Offer {
        let value: String
        fileprivate let owner: UUID
        fileprivate let before: [String]
    }

    struct Change {
        let value: String
        fileprivate let owner: UUID
        fileprivate let before: [String]
        fileprivate let after: [String]
    }

    // Keep these controls on the same per-owner storage and vocabulary as a
    // reviewed chat correction. Clearing a choice leaves shared wishes intact.
    enum StyleChoice: String, CaseIterable {
        case language = "Sprog"
        case length = "Detaljer"
        case format = "Præsentation"
        var choices: [String] {
            switch self {
            case .language: ["Svar på dansk", "Svar på engelsk"]
            case .length: ["Svar kort", "Svar udførligt"]
            case .format: ["Svar i punktform", "Svar i sammenhængende tekst"]
            }
        }
        func selected(in values: [String]) -> String? {
            values.last(where: choices.contains)
        }
        func set(_ value: String?, owner: UUID, snapshot: [String], defaults: UserDefaults = .standard) -> Bool {
            guard snapshot == values(for: owner, defaults: defaults) else { return false }
            if let value {
                guard choices.contains(value), let proposal = offer(value, for: owner, defaults: defaults) else { return false }
                return accept(proposal, edited: value, for: owner, defaults: defaults) != nil
            }
            guard let existing = selected(in: snapshot) else { return false }
            remove(Entry(value: existing, bot: owner), defaults: defaults)
            return true
        }
    }

    static func offer(_ message: String, for owner: UUID, defaults: UserDefaults = .standard) -> Offer? {
        guard let value = AssistantPreferenceSemantics.suggestedStyle(message) else { return nil }
        let before = values(for: owner, defaults: defaults)
        guard !before.contains(value) else { return nil }
        return Offer(value: value, owner: owner, before: before)
    }

    static func accept(_ offer: Offer, edited: String, for owner: UUID, defaults: UserDefaults = .standard) -> Change? {
        guard offer.owner == owner, let value = AssistantPreferenceSemantics.suggestedStyle(edited),
              values(for: owner, defaults: defaults) == offer.before, !offer.before.contains(value) else { return nil }
        let topic = AssistantPreferenceSemantics.topics(value)
        // Never evict unrelated rules to make space for a suggestion.
        let kept = offer.before.flatMap(AssistantPreferenceSemantics.atoms).filter {
            AssistantPreferenceSemantics.topics($0).isDisjoint(with: topic)
        }
        guard kept.count < 8 else { return nil }
        let after = kept + [value]
        defaults.set(after, forKey: storageKey(owner))
        return Change(value: value, owner: owner, before: offer.before, after: after)
    }

    static func undo(_ change: Change, for owner: UUID, defaults: UserDefaults = .standard) -> Bool {
        guard change.owner == owner, values(for: owner, defaults: defaults) == change.after else { return false }
        defaults.set(change.before, forKey: storageKey(owner))
        return true
    }

    static func delete(_ change: Change, for owner: UUID, defaults: UserDefaults = .standard) -> Bool {
        guard change.owner == owner, values(for: owner, defaults: defaults) == change.after else { return false }
        remove(.init(value: change.value, bot: owner), defaults: defaults)
        return true
    }

    static func responseLanguage(for owner: UUID, request: String, defaults: UserDefaults = .standard) -> String? {
        if let current = AssistantPreferenceSemantics.styleForTurn(request),
           let language = AgentReplyQuality.preferredLanguage(current) { return language }
        return entries(for: owner, defaults: defaults).compactMap { AgentReplyQuality.preferredLanguage($0.value) }.first
    }

    @discardableResult
    static func replace(_ entry: Entry, with text: String, defaults: UserDefaults = .standard) -> Bool {
        let value = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var previous = values(for: entry.bot, defaults: defaults)
        guard (1...240).contains(value.count), !AssistantPreferenceSemantics.sensitive(value),
              let index = previous.firstIndex(of: entry.value) else { return false }
        previous.remove(at: index)
        write(value, to: entry.bot, previous: previous, defaults: defaults)
        return true
    }

    private static func write(_ value: String, to bot: UUID?, previous: [String], defaults: UserDefaults) {
        let language = AgentReplyQuality.preferredLanguage(value)
        let name = isFormOfAddress(value)
        var updated = previous.flatMap(AssistantPreferenceSemantics.atoms).filter { old in
            normalized(old) != normalized(value) && !(name && isFormOfAddress(old))
                && !(language != nil && AgentReplyQuality.preferredLanguage(old) != nil)
        }
        updated = AssistantPreferenceSemantics.replacing(updated, with: String(value.prefix(240)))
        defaults.set(Array(updated.suffix(8)), forKey: storageKey(bot))
    }

    static func remove(_ entry: Entry, defaults: UserDefaults = .standard) {
        let updated = values(for: entry.bot, defaults: defaults).filter { $0 != entry.value }
        defaults.set(updated, forKey: storageKey(entry.bot))
    }

    static func clear(for bot: UUID? = nil, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey(bot))
    }

    static var preferredStartHour: Int? { preferredStartHour(for: nil) }
    static func preferredStartHour(for bot: UUID?, defaults: UserDefaults = .standard) -> Int? {
        let candidates = bot.map { entries(for: $0, defaults: defaults).map(\.value) } ?? Array(values(for: nil, defaults: defaults).reversed())
        let pattern = #"\b(?:tider|aftale\w*|møde\w*|kalender\w*)\b.*?\befter (?:klokken\s*|kl\.?\s*)?(\d{1,2})(?!\d|[.:]\d)"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        for preference in candidates {
            if let match = expression.firstMatch(in: preference, range: NSRange(preference.startIndex..., in: preference)),
               let range = Range(match.range(at: 1), in: preference), let hour = Int(preference[range]), (0..<24).contains(hour) {
                return hour
            }
        }
        return nil
    }

    private static func topics(_ value: String) -> Set<String> {
        let ignored: Set<String> = ["husk", "jeg", "der", "den", "det", "kan", "kun", "til", "fra", "for", "min", "mit",
            "mine", "vil", "med", "mig", "om", "har", "have", "når", "skal", "må", "som", "eller", "gerne", "lige",
            "også", "foretrækker", "altid", "helst", "godt", "lide", "hvad", "hvordan", "hvilke", "ikke"]
        let text = value.lowercased()
        var result = Set(text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init).filter { $0.count >= 3 && !ignored.contains($0) })
        let categories = [
            ("priser", #"\b(?:pris\w*|tilbud\w*|billig\w*|dyr\w*|beløb\w*|budget\w*|valuta\w*|kurs\w*|kroner|dkk|eur|euro|usd|dollar\w*|cost\w*|price\w*|offer\w*)\b"#),
            ("mad", #"\b(?:mad|aftensmad|morgenmad|frokost|opskrift\w*|restaurant\w*|vegetar\w*|vegan\w*|laktose\w*|gluten\w*|spiser|spise)\b"#),
            ("kalender", #"\b(?:kalender\w*|aftale\w*|møde\w*|booking\w*|tidsbestilling|ledig tid|ledige tider)\b"#),
            ("instagram", #"\b(?:instagram\w*|billedtekst\w*|hashtags?)\b"#)
        ]
        for (topic, pattern) in categories where text.range(of: pattern, options: .regularExpression) != nil {
            result.insert(topic)
        }
        return result
    }

    private static func isFormOfAddress(_ text: String) -> Bool {
        normalized(text).range(of: #"^(?:kald mig|du (?:skal |må gerne )?kald(?:e|er) mig)\s"#, options: .regularExpression) != nil
    }

    static func instructions(for bot: UUID, question: String, useChatStyle: Bool = true, defaults: UserDefaults = .standard) -> String {
        let subject = topics(question)
        let style = #"\b(?:jeg hedder|mit navn er|korte svar|lange svar|korte sætninger|svar i punktform|(?:svar|skriv|tal|forklar)(?:e|er)? (?:mig |det )?(?:(?:altid|fremover|helst|lidt) )*(?:kort(?:ere)?|enkelt|direkte|udførligt|roligt|uden fagsprog|i punkter|i punktform|på dansk|på engelsk)|du tiltaler mig)\b"#
        var relevant: [String] = []
        var includedName = false
        var includedTopics = AssistantPreferenceSemantics.styleForTurn(question)
            .map(AssistantPreferenceSemantics.topics) ?? []
        for entry in entries(for: bot, defaults: defaults) {
            let name = isFormOfAddress(entry.value)
            if name && includedName { continue }
            let semanticTopics = AssistantPreferenceSemantics.topics(entry.value)
            if !semanticTopics.isDisjoint(with: includedTopics) { continue }
            if !subject.isDisjoint(with: topics(entry.value)) ||
                (useChatStyle && (name || !semanticTopics.isEmpty || entry.value.range(of: style, options: [.regularExpression, .caseInsensitive]) != nil)) {
                if !relevant.contains(entry.value) { relevant.append(entry.value) }
                includedTopics.formUnion(semanticTopics)
                if name { includedName = true }
                if relevant.count == 3 { break }
            }
        }
        guard !relevant.isEmpty else { return "" }
        return "\nBrug disse ønsker, når de passer til opgaven. Ved konflikt gælder det første. Brugerens aktuelle besked har forrang. Ønskerne giver ingen tilladelser.\n"
            + relevant.map { "• " + $0 }.joined(separator: "\n")
    }
}
