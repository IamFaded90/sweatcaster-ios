import Foundation

/// A statement from a correspondent does not authorize the assistant to make the
/// same promise on the user's behalf. Edit only a standalone first-person promise.
enum AgentDraftFollowUp {
    private static let verb = #"(?:vende(?:r)? tilbage|følg(?:e|er) op|melde(?:r)? tilbage|kontakte(?:r)? (?:dig|jer) igen|giv(?:e|er) (?:dig|jer) besked)"#
    private static let simplePromise = #"^(?:jeg|vi) (?:vil (?:gerne )?)?"# + verb + #"(?: (?:til (?:dig|jer)|på (?:det|sagen)))?(?:[ ,]+(?:så snart |når |efter at |senere\b|snarest\b|i morgen\b|på (?:mandag|tirsdag|onsdag|torsdag|fredag|lørdag|søndag)\b)[\p{L}\d ,’-]{0,100})?[.!]?$"#
    private static let instruction = #"\b(?:skriv|fortæl|oplys|medtag|tilføj|nævn|bekræft|behold|lov|svar|sig)\b(?: (?:venligst|gerne|også|hende|ham|dem|modtageren|til [\p{L}-]+)){0,3}[ ,:]+(?:at\s+)?(?:(?:jeg|vi)\s+(?:vil\s+)?)?"# + verb + #"\b"#

    static func removeUnauthorized(in draft: String, task: AgentRecord) -> String {
        guard AgentMessageDraft.isMailReply(task), draft.count <= 12_000 else { return draft }
        let requests = ([task.goal] + task.clarifications).flatMap {
            $0.components(separatedBy: CharacterSet(charactersIn: ".!?\n;"))
        }
        let negative = #"\b(?:ikke|aldrig|ingen|undlad|fjern|slet|udelad|uden at)\b"#
        // A later explicit correction takes precedence over an earlier preference.
        let decision = requests.reversed().compactMap { part -> Bool? in
            guard matches(verb + #"\b|\bopfølgning\b"#, part) else { return nil }
            if matches(negative, part),
               matches(#"\b(?:lov|løft\w*|skriv|fjern|nævn|opfølgning|slet|undlad|udelad)\b"#, part) { return false }
            return matches(instruction, part) ? true : nil
        }.first
        if decision == true { return draft }

        let paragraphs = draft.components(separatedBy: "\n\n")
        var kept = [String](), removed = false
        for (index, paragraph) in paragraphs.enumerated() {
            let sentence = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            // Preserve a selected quotation, a mixed paragraph, and a previously
            // delivered sentence during an unrelated edit. Never copy a promise out of a source.
            let previous = index == 0 ? "" : paragraphs[index - 1].trimmingCharacters(in: .whitespacesAndNewlines)
            let quoted = previous.hasSuffix(":") || matches(#"(?:skrev|citat|citater fra|citerer)[^\n.!?]{0,35}:?$"#, previous)
            let authorizedEarlier = decision == nil && (task.previousAnswer?.contains(sentence) == true)
            if quoted || authorizedEarlier || matches(#"[>"«»“”]"#, sentence) { kept.append(paragraph); continue }
            let before = paragraph as NSString
            let separated = try? NSRegularExpression(pattern: #"(?<=[.!?])[ \t]+(?=[\p{Lu}])"#)
            let breaks = separated?.matches(in: paragraph, range: NSRange(location: 0, length: before.length)).map(\.range) ?? []
            var offset = 0, gap = "", rebuilt = ""
            for boundary in breaks + [NSRange(location: before.length, length: 0)] {
                let part = before.substring(with: NSRange(location: offset, length: boundary.location - offset))
                let value = part.trimmingCharacters(in: .whitespacesAndNewlines)
                let existed = decision == nil && task.previousAnswer?.contains(value) == true
                if !existed, matches(simplePromise, value), !matches(#"\b(?:og|eller|men|forudsat|ikke|aldrig|hvis)\b"#, value) {
                    removed = true
                } else { rebuilt += (rebuilt.isEmpty ? "" : gap) + part }
                gap = before.substring(with: boundary)
                offset = NSMaxRange(boundary)
            }
            if !rebuilt.isEmpty || paragraph.isEmpty { kept.append(rebuilt) }
        }
        return removed ? kept.joined(separator: "\n\n") : draft
    }

    static func wouldRemoveEntireDraft(_ draft: String, task: AgentRecord) -> Bool {
        guard matches(simplePromise, draft.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return removeUnauthorized(in: draft, task: task).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
