import Foundation

/// A bounded, explicit playback command; questions about a movie are not commands.
public struct FilmPlaybackRequest: Equatable, Identifiable {
    public enum Destination: String, CaseIterable, Sendable {
        case phone, television
        public var title: String { self == .phone ? "iPhone" : "Chromecast" }
    }
    public let id: UUID
    public let title: String
    public let destination: Destination?

    public init(title: String, destination: Destination? = nil) {
        id = UUID(); self.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        self.destination = destination
    }

    public static func parse(_ input: String) -> Self? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 300, !text.contains("\n") else { return nil }
        text = text.replacingOccurrences(of: #"[.!?]+$"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"^(?i)(?:(?:kan|vil) du (?:lige |godt )?|please )"#, with: "", options: .regularExpression)
        var destination: Destination?
        let routes: [(String, Destination)] = [
            (#"(?i)\s+(?:på|on)(?: min| mit| the| my)?\s+(?:chromecast|tv(?:'et|’et|et)?|fjernsyn(?:et)?)$"#, .television),
            (#"(?i)\s+(?:på|on)(?: min| the| my)?\s+(?:iphone|telefon(?:en)?|phone)$"#, .phone)
        ]
        for (pattern, target) in routes {
            if let range = text.range(of: pattern, options: .regularExpression) {
                destination = target; text.removeSubrange(range); break
            }
        }
        let patterns = [#"(?i)^sæt(?:te)?\s+(?:filmen\s+)?(.+?)\s+på$"#,
                        #"(?i)^sæt(?:te)?\s+(?:filmen\s+)?(.+)$"#,
                        #"(?i)^(?:afspil(?:le)?|play)\s+(?:(?:filmen|the movie|movie)\s+)?(.+)$"#,
                        #"(?i)^start(?:e)?\s+(?:filmen|the movie)\s+(.+)$"#]
        var title: String?
        for (index, pattern) in patterns.enumerated() {
            if index == 1 && destination == nil { continue }
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            title = String(text[range]); break
        }
        guard let raw = title else { return nil }
        let clean = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "\"“”«»")))
        let normal = normalized(clean)
        let intent = normal.replacingOccurrences(of: #"^(?:min|mit|mine|en|et|my|the|a)\s+"#, with: "", options: .regularExpression)
        let excluded = ["alarm", "timer", "musik", "music", "sang", "song", "playlist", "podcast", "lydbog"]
        guard !clean.isEmpty, clean.count <= 200,
              !["den", "den her", "filmen", "it", "the movie"].contains(normal),
              !excluded.contains(where: { intent == $0 || intent.hasPrefix($0 + " ") }) else { return nil }
        return .init(title: clean, destination: destination)
    }

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
}

struct FilmSearchResult: Decodable, Identifiable, Equatable {
    let title: String
    let url: String
    let poster: String?
    let year: String?
    var id: String { url }

    static func validated(_ items: [Self], query: String, site: URL) -> [Self] {
        let words = FilmPlaybackRequest.normalized(query).split(separator: " ")
        guard !words.isEmpty, let host = FilmSiteSearch.host(site) else { return [] }
        var seen = Set<String>()
        return Array(items.prefix(100).filter { item in
            guard !item.title.isEmpty, item.title.count <= 250, item.url.count <= 2_000,
                  let url = URL(string: item.url), FilmSiteSearch.host(url) == host,
                  url.path != "/", !url.path.lowercased().contains("/search") else { return false }
            let title = FilmPlaybackRequest.normalized(item.title)
            return words.allSatisfy { title.contains($0) } && seen.insert(item.url).inserted
        }.prefix(20))
    }
}
