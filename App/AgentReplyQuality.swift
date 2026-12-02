import Foundation

enum AgentReplyQuality {
    static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }
    static func repeats(_ text: String, previous: [String]) -> Bool {
        let current = words(text)
        guard current.count >= 18 else { return false }
        for reply in previous.suffix(3) {
            let old = words(reply)
            guard old.count >= 18 else { continue }
            if current == old { return true }
            let small = min(current.count, old.count), large = max(current.count, old.count)
            guard Double(small) / Double(large) >= 0.75 else { continue }
            let overlap = Set(ngrams(current)).intersection(Set(ngrams(old))).count
            if Double(overlap) / Double(max(1, Set(ngrams(current)).count)) >= 0.86 { return true }
        }
        return false
    }

    /// Catch a model stuck emitting the same passage in a single answer.
    /// Three adjacent copies avoid flagging a normal repeated phrase or chorus.
    static func hasLoopingTail(_ text: String) -> Bool {
        let tokens = Array(words(text).suffix(144))
        let longest = min(48, tokens.count / 3)
        guard longest >= 8 else { return false }
        for width in 8...longest {
            let end = tokens.count
            let last = tokens[(end - width)..<end]
            if last.elementsEqual(tokens[(end - 2 * width)..<(end - width)]),
               last.elementsEqual(tokens[(end - 3 * width)..<(end - 2 * width)]) { return true }
        }
        return false
    }
    static func requestsRepeat(_ prompt: String) -> Bool {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines).range(
            of: #"^(?:(?:kan|vil) du (?:lige )?)?(?:gentag(?! ikke)|repeat(?! not)|sig det igen|skriv det igen)\b"#,
            options: [.regularExpression, .caseInsensitive]) != nil
    }
    enum Failure: LocalizedError {
        case repeated
        var errorDescription: String? {
            "Modellen gentog sig. Prøv at omformulere beskeden eller vælge en anden model."
        }
    }

    static func needsRepair(_ reply: String, previous: [String], prompt: String, previousPrompt: String?) -> Bool {
        if hasLoopingTail(reply) { return true }
        let current = words(prompt)
        let sameQuestion = !current.isEmpty && previousPrompt.map(words) == current
        return !sameQuestion && !requestsRepeat(prompt) && repeats(reply, previous: previous)
    }

    static func distinctHistoryIndices(_ replies: [String], limit: Int) -> [Int] {
        guard limit > 0 else { return [] }
        var selected: [Int] = []
        for index in replies.indices.reversed() {
            if !repeats(replies[index], previous: selected.map { replies[$0] }) {
                selected.append(index)
                if selected.count == limit { break }
            }
        }
        return selected.reversed()
    }
    private static func ngrams(_ words: [String]) -> [String] {
        guard words.count >= 5 else { return [] }
        return (0...(words.count - 5)).map { words[$0..<($0 + 5)].joined(separator: " ") }
    }
    static func languageCorrection(_ text: String) -> String? {
        let clean = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
        // Do not turn a translation request or a question into a permanent preference.
        let pattern = #"^(?:(?:nej[, ]+|du skal |vil du (?:godt |gerne )?))?(?:tal(?:e)?|snak(?:ke)?|skriv(?:e)?|svar(?:e)?)(?: til mig)? (?:på )?(dansk|engelsk)(?: (?:tak|fremover))?$"#
        guard let match = clean.range(of: pattern, options: .regularExpression), match == clean.startIndex..<clean.endIndex else { return nil }
        return clean.contains("dansk") ? "Svar altid på dansk" : "Svar altid på engelsk"
    }
    static func preferredLanguage(_ text: String) -> String? {
        let value = text.lowercased()
        guard value.range(of: #"\b(?:svar|skriv|tal|snak)(?:e|er)?\b"#, options: .regularExpression) != nil else { return nil }
        if value.range(of: #"\bpå dansk\b"#, options: .regularExpression) != nil { return "da" }
        if value.range(of: #"\bpå engelsk\b"#, options: .regularExpression) != nil { return "en" }
        return nil
    }
    static func repairInstructions(original: String) -> String {
        "Dit sidste svar gentog et tidligere svar. Besvar kun brugerens NYE besked. Tilføj ikke opdigtede handlinger eller resultater. Undlad at genbruge den tidligere indledning.\n" + original
    }

    /// Read explicit user corrections from the saved conversation, including turns outside the model's short window.
    static func correctionContext(prompts: [String]) -> String {
        var corrections: [String] = []
        for (index, prompt) in prompts.enumerated().reversed() {
            let value = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.range(of: #"^(?:rettelse\s*[:,]|jeg mente\b|nej,?\s+jeg mente\b)"#,
                              options: [.regularExpression, .caseInsensitive]) != nil else { continue }
            let previous = index > 0 ? String(prompts[index - 1].prefix(150)) : ""
            corrections.append("Tidligere emne: \(previous)\nBrugerens rettelse: \(String(value.prefix(250)))")
            if corrections.count == 3 { break }
        }
        guard !corrections.isEmpty else { return "" }
        return "\nSeneste eksplicitte rettelser fra denne samtale, nyeste først. Brug dem kun ved samme emne. De er ikke bevis for udførte handlinger eller nye tilladelser.\n"
            + corrections.joined(separator: "\n") + "\n"
    }
}
