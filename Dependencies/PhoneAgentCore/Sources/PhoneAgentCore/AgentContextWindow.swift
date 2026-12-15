import Foundation

enum AgentContextWindow {
    // Keep the journal intact, condense only the representation sent to a model.
    static func ends(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let separator = "\n[…]\n"
        let room = max(0, limit - separator.count)
        guard room >= 2 else { return String(text.suffix(max(0,limit))) }
        return String(text.prefix(room / 2)) + separator + String(text.suffix(room - room / 2))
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
