import Foundation

enum AssistantPreferenceSemantics {
    enum Topic: String, Hashable { case language, length, directness, format, emojis }
    private static func contains(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func topics(_ text: String) -> Set<Topic> {
        guard contains(text, #"\b(?:svar|skriv|tal|forklar|reply|respond|speak)\w*\b"#) else { return [] }
        var result = Set<Topic>()
        if contains(text, #"\b(?:på dansk|på engelsk|in english|in danish|tal dansk|tal engelsk)\b"#) { result.insert(.language) }
        if contains(text, #"\b(?:kort|korte|kortere|langt|lange|længere|udførligt|udførlige|short|shorter|longer|detailed)\b"#) { result.insert(.length) }
        if contains(text, #"\b(?:direkte|omsvøb|direct|directly)\b"#) { result.insert(.directness) }
        if contains(text, #"\b(?:punktform|punkter|punktliste|sammenhængende tekst|bullets|prose)\b"#) { result.insert(.format) }
        if contains(text, #"\b(?:emoji|emojis)\b"#) { result.insert(.emojis) }
        return result
    }
    static func atoms(_ value: String) -> [String] {
        let found = topics(value)
        guard found.count > 1 else { return [value] }
        var result: [String] = []
        if found.contains(.language) { result.append(contains(value, #"\b(?:engelsk|english)\b"#) ? "Svar på engelsk" : "Svar på dansk") }
        if found.contains(.length) { result.append(contains(value, #"\b(?:kort|korte|kortere|short|shorter)\b"#) ? "Svar kort" : "Svar udførligt") }
        if found.contains(.directness) { result.append("Svar direkte") }
        if found.contains(.format) { result.append(contains(value, #"\b(?:sammenhængende tekst|prose)\b"#) ? "Svar i sammenhængende tekst" : "Svar i punktform") }
        if found.contains(.emojis) { result.append(contains(value, #"\b(?:uden|ingen|without|no) emojis?\b"#) ? "Svar uden emojis" : "Svar med emojis") }
        return result
    }
    static func replacing(_ previous: [String], with value: String) -> [String] {
        var result = previous.flatMap(atoms)
        for atom in atoms(value) {
            let changed = topics(atom)
            result.removeAll { $0.localizedCaseInsensitiveCompare(atom) == .orderedSame || !topics($0).isDisjoint(with: changed) }
            result.append(atom)
        }
        return Array(result.suffix(8))
    }
    static func temporary(_ value: String) -> Bool {
        contains(value, #"\b(?:kun (?:denne gang|i (?:dette|det her) svar)|bare (?:denne gang|i dette svar)|just this once|for this (?:reply|answer) only)\b"#)
    }
    /// Honor the temporary correction this turn even when an older wish
    /// conflicts with it. Never use this relaxed form for persistence.
    static func styleForTurn(_ message: String) -> String? {
        guard message.count <= 140 else { return nil }
        let once = #"(?:(?:kun|bare) )?(?:denne gang|i (?:dette|det her) svar)"#
        let request = message.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^"# + once + #"[,: ]+|[, ]+"# + once + #"[.?! ]*$"#,
                                  with: "", options: .regularExpression)
        return suggestedStyle(request)
    }

    static func sensitive(_ value: String) -> Bool {
        contains(value, #"\b(?:adgangskode\w*|password\w*|kodeord\w*|pinkode\w*|api[- ]?(?:key|nøgle)\w*|cpr\w*|token|secret)\b"#)
    }
    /// Strictly recognized style phrases only. Never copy a prompt, condition,
    /// quotation, date, name, model reply or source text into a proposed rule.
    static func suggestedStyle(_ message: String) -> String? {
        guard (1...96).contains(message.count), !message.contains(where: \.isNewline) else { return nil }
        var text = message.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "?.! "))
        text = text.replacingOccurrences(of: #"^(?:nej,? |kan du |vil du |du skal )?(?:gerne |lige )?(?:(?:svar|skriv|tal|snak|forklar)(?:e)? (?:til mig |mig |det |den )?|gør(?:e)? (?:det |den |svaret |dit svar )?)?(?:lidt )?"#,
                                         with: "", options: .regularExpression)
            .replacingOccurrences(of: #",? tak$"#, with: "", options: .regularExpression)
        switch text {
        case "kort", "kortere", "mere kortfattet": return "Svar kort"
        case "længere", "udførligt", "mere udførligt", "mere detaljeret": return "Svar udførligt"
        case "direkte", "mere direkte", "uden omsvøb": return "Svar direkte"
        case "i punktform", "i punkter", "som punktliste": return "Svar i punktform"
        case "i sammenhængende tekst", "uden punkter": return "Svar i sammenhængende tekst"
        case "uden emoji", "uden emojis", "ingen emojis": return "Svar uden emojis"
        case "med emoji", "med emojis": return "Svar med emojis"
        case "på dansk", "dansk": return "Svar på dansk"
        case "på engelsk", "engelsk": return "Svar på engelsk"
        default: return nil
        }
    }
}
