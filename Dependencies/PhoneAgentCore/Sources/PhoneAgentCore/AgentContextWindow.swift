import Foundation

enum AgentContextWindow {
    // Keep the journal intact, condense only the representation sent to a model.
    static func ends(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let separator = "\n[…]\n"
        let room = max(0, limit - separator.count)
        guard room >= 2 else { return String(text.suffix(max(0,limit))) }
        if room >= 120, text.utf8.count <= 64_000,
           let excerpt = retainingDecisions(text, limit: limit) { return excerpt }
        return String(text.prefix(room / 2)) + separator + String(text.suffix(room - room / 2))
    }

    // Swift adaptation of Off Grid contextCompaction.ts's backwards
    // recent-message pass (MIT, docs/OffGridToolRouter-LICENSE.txt).
    // For task history preserve literal clauses rather than generating a
    // second model answer. The authoritative request remains in the journal.
    private static func retainingDecisions(_ text: String, limit: Int) -> String? {
        let marker = "\n[…]\n"
        let chunks = text.replacingOccurrences(of: #"(?<=[.!?;])\s+(?=\p{L})"#,
                                              with: "\n", options: .regularExpression)
            .split(whereSeparator: \.isNewline).map(String.init)
        guard chunks.count >= 3, let first = chunks.first, let last = chunks.last,
              first.count + last.count + marker.count < limit else { return nil }
        var keep: Set<Int> = [0, chunks.count - 1]
        var remaining = limit - first.count - last.count - marker.count
        let middle = chunks.indices.dropFirst().dropLast().reversed()
        let constraints = #"\b(?:ikke|aldrig|uden|ingen|skal|højst|mindst|maks\w*|behold|undlad|senest|aftalt|besluttet|godkend\w*|kun|må|never|must|do not|without|only|agreed|decided|deadline|budget)\b"#
        // Kilde SelectedMemory.workSteps keeps important items, fills
        // remaining space from the end and restores original chronology.
        for i in middle where chunks[i].count + marker.count <= remaining {
            guard chunks[i].range(of: constraints, options: [.regularExpression, .caseInsensitive]) != nil else { continue }
            keep.insert(i)
            remaining -= chunks[i].count + marker.count
        }
        guard keep.count > 2 else { return nil }
        for i in middle where !keep.contains(i) {
            let cost = chunks[i].count + marker.count
            if cost > remaining { continue }
            keep.insert(i)
            remaining -= cost
        }
        var previous = 0, result = first
        for i in keep.sorted().dropFirst() {
            result += (previous + 1 == i ? "\n" : marker) + chunks[i]
            previous = i
        }
        return result
    }

    // Kilde Hukommelse.relevanteNoter: an oversized fact must not partially
    // enter the prompt or take the place of shorter relevant facts.
    static func wholeFacts(_ facts: [AgentFact], limit: Int) -> [AgentFact] {
        var space = limit
        var chosen: [AgentFact] = []
        for item in facts {
            let cost = item.text.unicodeScalars.count + (chosen.isEmpty ? 0 : 1)
            guard cost <= space else { continue }
            space -= cost
            chosen.append(item)
            if chosen.count == 3 { break }
        }
        return chosen
    }
}
