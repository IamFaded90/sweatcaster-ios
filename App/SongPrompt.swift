import Foundation

enum SongPrompt {
    struct Suggestion: Identifiable, Equatable {
        let title, text: String
        var id: String { text }
    }
    enum Category: String, CaseIterable, Identifiable {
        case genre = "Genre", melody = "Melodi", mood = "Stemning", instruments = "Instrumenter"
        var id: Self { self }
        var examples: [Suggestion] {
            let values: [(String, String)] = switch self {
            case .genre: [("Hip-hop", "hip-hop"), ("House", "house"), ("Rock", "rock"), ("Pop", "pop"),
                ("R&B", "R&B"), ("Afrobeats", "afrobeats"), ("Drum & bass", "drum and bass"),
                ("Country", "country"), ("Reggaeton", "reggaeton"), ("Jazz", "jazz"), ("Techno", "techno"), ("Lo-fi", "lo-fi")]
            case .melody: [("Fængende", "fængende melodi med et tydeligt motiv"),
                ("Melankolsk", "melankolsk melodi med bløde bevægelser"),
                ("Stort omkvæd", "et stort, sangbart omkvæd"), ("Enkel", "en enkel, gentaget melodi"),
                ("Filmisk", "en filmisk melodi, der gradvist bygger sig op")]
            case .mood: [("Mørk", "mørk og intens stemning"), ("Glad", "lys og glad stemning"),
                ("Afslappet", "rolig og afslappet stemning"), ("Energisk", "energisk og dansabel"), ("Varm", "varm og intim stemning")]
            case .instruments: [("Klaver", "akustisk klaver"), ("Guitar", "akustisk guitar"),
                ("Synth", "luftige synthesizere"), ("Strygere", "bløde strygere"),
                ("808-bas", "dyb 808-bas"), ("Live-trommer", "dynamiske live-trommer")]
            }
            return values.map { Suggestion(title: $0.0, text: $0.1) }
        }
    }
    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "da"))
    }
    private static func searchKey(_ text: String) -> String { normalized(text).filter { $0.isLetter || $0.isNumber } }
    /// Small local suggestions: no network request and no replacement of the user's draft.
    static func suggestions(for prompt: String, category: Category) -> [Suggestion] {
        let value = normalized(prompt)
        let last = value.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }).last.map(String.init) ?? ""
        let candidates = category.examples.filter { !value.contains(normalized($0.text)) }
        let matching = last.count >= 2 ? candidates.filter {
            searchKey($0.title).hasPrefix(searchKey(last)) || searchKey($0.text).hasPrefix(searchKey(last))
        } : []
        return Array((matching + candidates.filter { !matching.contains($0) }).prefix(6))
    }
    static func applying(_ suggestion: Suggestion, to prompt: String) -> String {
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized(clean).contains(normalized(suggestion.text)) else { return prompt }
        var base = clean
        if let token = clean.split(whereSeparator: \.isWhitespace).last, token.count >= 2,
           searchKey(suggestion.text).hasPrefix(searchKey(String(token))) {
            base = String(clean.dropLast(token.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let result = base.isEmpty ? suggestion.text : base + ", " + suggestion.text
        return result.count <= 1_500 ? result : prompt
    }
    /// Adds a musical starting point to short requests without overwriting explicit choices.
    static func expanded(_ prompt: String, instrumental: Bool) -> String {
        let original = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return "" }
        let words = original.split(whereSeparator: \.isWhitespace)
        guard words.count <= 25 else { return original }
        let normalized = original.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
        let genres: [(String, [String])] = [
            (#"\b(?:hip[ -]?hop|rap)\b"#, ["hip-hop production", "warm melodic texture", "defined verse and hook", "balanced, dynamic mix"]),
            (#"\btrap\b"#, ["modern trap production", "dark melodic atmosphere", "spacious arrangement", "clean low-end separation"]),
            (#"\b(?:lo[ -]?fi|lofi)\b"#, ["lo-fi production", "warm, intimate texture", "subtle variation", "gentle high frequencies"]),
            (#"\bhouse\b"#, ["house music", "gradually evolving layers", "clear arrangement with a memorable hook", "balanced club-ready mix"]),
            (#"\btechno\b"#, ["techno", "evolving rhythmic texture", "controlled transitions and tension", "clean, spacious mix"]),
            (#"\bjazz\b"#, ["jazz", "expressive phrasing", "natural room ambience", "clear interplay between instruments"]),
            (#"\brock\b"#, ["rock", "energetic arrangement with a strong hook", "dynamic verse-to-chorus contrast", "clear instrument separation"]),
            (#"\bpop\b"#, ["pop", "memorable melodic hook", "distinct verse and chorus", "polished, balanced mix"]),
            (#"\b(?:r&b|rnb|rhythm and blues)\b"#, ["R&B production", "expressive melodic phrasing", "layered harmonies", "smooth, balanced mix"]),
            (#"\bafrobeats?\b"#, ["afrobeats", "interlocking rhythmic layers", "melodic interplay", "spacious, balanced mix"]),
            (#"\b(?:drum (?:and|&) bass|dnb)\b"#, ["drum and bass", "detailed rhythmic arrangement", "evolving melodic layers", "clear low-end separation"]),
            (#"\bcountry\b"#, ["country music", "expressive phrasing", "natural acoustic texture", "clear, dynamic mix"]),
            (#"\breggaeton\b"#, ["reggaeton production", "rhythmic melodic phrases", "distinct sections", "balanced club mix"]),
            (#"\bambient\b"#, ["ambient", "slowly evolving textures", "gentle transitions", "wide, spacious sound"])
        ]
        // A combination such as country + house must keep both choices.
        var additions = genres.filter { normalized.range(of: $0.0, options: .regularExpression) != nil }.flatMap(\.1)
        let details: [(String, String)] = [
            (#"\bfængende|\bfaengende"#, "catchy melody with a clear recurring motif"),
            (#"\bmelankolsk"#, "melancholic melodic phrasing with gentle motion"),
            (#"\b(?:enkel|simpel)\b.*\bmelodi"#, "simple repeating melodic motif"),
            (#"\bfilmisk"#, "cinematic melodic development"),
            (#"\bakustisk klaver"#, "acoustic piano"),
            (#"\bakustisk guitar"#, "acoustic guitar"),
            (#"\bstryger"#, "soft string arrangement"),
            (#"\b(?:rolig|afslappet)"#, "relaxed atmosphere")]
        additions += details.filter { normalized.range(of: $0.0, options: .regularExpression) != nil }.map(\.1)
        guard !additions.isEmpty else { return original }
        let noSections = normalized.range(of: #"(?:uden|ingen|no|without)\s+(?:\w+\s+)?(?:omkvæd|omkvaed|vers|chorus|hook|verse)\b"#, options: .regularExpression) != nil
        if noSections {
            additions.removeAll { $0.contains("verse") || $0.contains("chorus") || $0.contains("hook") }
        }
        if normalized.range(of: #"\b(?:mørk|mork|kold|dark|cold|aggressiv)\w*"#, options: .regularExpression) != nil {
            additions.removeAll { $0.contains("warm") || $0.contains("gentle") }
        }
        let noDrums = normalized.range(of: #"(?:uden|ingen|no|without)\s+(?:\w+\s+)?(?:trommer|drums|beat)|drumless"#, options: .regularExpression) != nil
        let noBass = normalized.range(of: #"(?:uden|ingen|no|without)\s+(?:\w+\s+)?(?:bas|bass)\b"#, options: .regularExpression) != nil
        let hasTempo = normalized.range(of: #"\b\d{2,3}\s*(?:bpm|beats)|\b(?:langsom|hurtig|slow|fast)\w*"#, options: .regularExpression) != nil
        let hasRhythm = normalized.range(of: #"\b(?:swing|straight|lige|skæv|skaev|trommer|drums|breakbeat)\b"#, options: .regularExpression) != nil
        let hiphopOnly = normalized.range(of: genres[0].0, options: .regularExpression) != nil
            && !genres.dropFirst().contains { normalized.range(of: $0.0, options: .regularExpression) != nil }
        if hiphopOnly {
            if !hasTempo { additions.append("relaxed mid-tempo feel") }
            if !noDrums && !hasRhythm { additions.append("punchy drums with a laid-back swing") }
            if !noBass { additions.append("deep, controlled bass") }
        }
        if noDrums { additions.append("no drums or percussion") }
        if noBass { additions.append("no bass instruments") }
        if instrumental { additions.append("instrumental, no vocals or spoken words") }
        return String((original + "\n\nMusical detail: " + additions.joined(separator: "; ") + ".").prefix(1_500))
    }
}
