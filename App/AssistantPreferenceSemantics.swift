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
    static func directCorrection(_ value: String) -> Bool {
        !temporary(value) && contains(value, #"^(?:svar|skriv|tal|forklar)(?: mig)? (?:mere direkte|kortere|længere|mere udførligt|i punktform|i punkter|uden emojis|med emojis)[.! ]*$"#)
    }
}
