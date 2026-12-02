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

    var searchQuery: FilmTitleQuery { .init(title) }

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

struct FilmTitleQuery {
    let title: String
    let year: String?
    let literalTitle: String?

    init(_ input: String) {
        let value = FilmSiteSearch.query(input)
        let explicit = #"(?i)^(.+?)\s*(?:\((\d{4})\)|\s+(?:fra|from)\s+(\d{4}))$"#
        let implicit = #"^(.+?)\s+(\d{4})$"#
        for pattern in [explicit, implicit] {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
                  let titleRange = Range(match.range(at: 1), in: value),
                  let yearRange = (2..<match.numberOfRanges).compactMap({ Range(match.range(at: $0), in: value) }).first,
                  let releaseYear = Self.releaseYear(String(value[yearRange])) else { continue }
            let proposedTitle = String(value[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !proposedTitle.isEmpty else { continue }
            title = proposedTitle
            year = releaseYear
            literalTitle = pattern == implicit ? FilmPlaybackRequest.normalized(value) : nil
            return
        }
        title = value; year = nil; literalTitle = nil
    }

    static func releaseYear(_ value: String?) -> String? {
        guard let value, value.utf8.count == 4, let year = Int(value), (1888...2039).contains(year) else { return nil }
        return value
    }

    func rank(title candidate: String, year candidateYear: String?) -> Int? {
        let normalized = FilmPlaybackRequest.normalized(candidate)
        if normalized == literalTitle { return 0 }
        let wanted = FilmPlaybackRequest.normalized(title)
        let words = wanted.split(separator: " ")
        guard !words.isEmpty, Set(words).isSubset(of: Set(normalized.split(separator: " "))) else { return nil }
        let exact = normalized == wanted
        if let year {
            guard candidateYear == nil || candidateYear == year else { return nil }
            return candidateYear == year ? (exact ? 0 : 1) : (exact ? 2 : 3)
        }
        return exact ? 0 : 1
    }
}

struct FilmSearchResult: Decodable, Identifiable, Equatable {
    let title: String
    let url: String
    let poster: String?
    let year: String?
    var id: String { url }
    var label: String {
        let query = FilmTitleQuery(title)
        if query.literalTitle == nil, query.year == year { return title }
        return year.map { title + " (" + $0 + ")" } ?? title
    }

    static func validated(_ items: [Self], query: String, site: URL) -> [Self] {
        let search = FilmTitleQuery(query)
        let ranked = items.prefix(100).enumerated().compactMap { index, item -> (rank: Int, index: Int, result: Self)? in
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.count <= 250, item.url.count <= 2_000,
                  let url = URL(string: item.url), FilmSiteSearch.canUsePage(url, on: site) else { return nil }
            let titleQuery = FilmTitleQuery(title)
            let year = FilmTitleQuery.releaseYear(item.year) ?? (titleQuery.literalTitle == nil ? titleQuery.year : nil)
            guard let rank = search.rank(title: title, year: year) else { return nil }
            let poster = item.poster.flatMap { raw -> String? in
                guard raw.count <= 2_000, let url = URL(string: raw), url.scheme?.lowercased() == "https",
                      FilmSiteSearch.host(url) != nil else { return nil }
                return raw
            }
            return (rank, index, Self(title: title, url: item.url, poster: poster, year: year))
        }.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }
        var seen = Set<String>()
        return Array(ranked.map(\.result).filter { seen.insert($0.url).inserted }.prefix(20))
    }
}
