import Foundation

// FadedAI implementation. RisuAI was reviewed for the product idea of
// query-sensitive recall only; no GPL code, vectors or runtime were imported.
enum AgentRelevantMemory {
    static func select(_ stored: [AgentFact], goal: String, recent: [String]) -> [AgentFact] {
        let turns = [goal] + Array(recent.suffix(4))
        let probes = turns.reversed().map(words)
        let overrideCurrency = turns.reversed().compactMap(explicitCurrency).first
        guard probes.contains(where: { !$0.isEmpty }) else { return [] }
        var best: [(AgentFact, Int, Int)] = []
        for (index, item) in stored.enumerated() {
            let itemWords = words(item.text)
            if let overrideCurrency, let savedCurrency = explicitCurrency(item.text),
               overrideCurrency != savedCurrency { continue }
            // One tier per turn: the newest relevant message wins, then number
            // of matching terms, then the store's existing newest-first order.
            var score = 0
            for (position, terms) in probes.enumerated() {
                let hits = terms.intersection(itemWords).count
                if hits > 0 { score = (probes.count - position) * 100 + min(hits, 50); break }
            }
            if score > 0 { best.append((item, score, index)) }
        }
        var seen = Set<String>()
        return best.sorted { $0.1 == $1.1 ? $0.2 < $1.2 : $0.1 > $1.1 }
            .compactMap { seen.insert($0.0.text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)).inserted ? $0.0 : nil }
    }

    private static let common: Set<String> = [
        "altid", "foretrækker", "ønsker", "bruger", "gerne", "bare", "skal", "ikke", "den", "det", "dem",
        "mine", "min", "mit", "med", "svar", "opgave", "dette", "denne", "lav", "find", "mine",
        "prefer", "always", "please", "this", "that", "for", "the", "what", "make", "answer", "how",
        "kan", "som", "til", "fra", "hvor", "hvad", "bliver", "have", "ville", "vis", "giv"
    ]

    private static func words(_ input: String) -> Set<String> {
        Set(input.lowercased().split { !$0.isLetter }.compactMap { fragment in
            let word = String(fragment)
            guard !common.contains(word), word.count >= 3 else { return nil }
            if ["pris", "tilbud", "fragt", "porto", "beløb", "valuta", "price", "shipping", "cost", "currency"]
                .contains(where: { word.hasPrefix($0) }) || ["dkk", "eur", "gbp", "usd", "sek", "nok", "kroner", "euro"].contains(word) {
                return "@beløb"
            }
            return word
        })
    }

    private static func explicitCurrency(_ input: String) -> String? {
        guard input.range(of: #"(?i)\b(?:ikke|not)\s+(?:i|in|til|into)\b"#, options: .regularExpression) == nil else { return nil }
        let pattern = #"(?i)\b(?:i|in|til|into)\s+(?:danske\s+kroner|(dkk|eur|gbp|usd|sek|nok|euro))\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: input, range: NSRange(input.startIndex..., in: input))
        let currencies = Set(matches.map { match in
            let value = Range(match.range(at: 1), in: input).map { String(input[$0]).uppercased() } ?? "DKK"
            return value == "EURO" ? "EUR" : value
        })
        return currencies.count == 1 ? currencies.first : nil
    }
}
