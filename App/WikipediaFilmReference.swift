import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Public article metadata; no film plot is fetched for cast or actor questions.
enum WikipediaFilmReference {
    struct Page {
        let title: String; let url: URL; let text: String; let names: [String]
        var relatedURLs: [URL] = []
    }
    struct FilmRuntime: Sendable {
        let minutes: Int
        let url: URL
    }

    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { "Filmoplysningerne kunne ikke hentes lige nu. Prøv igen eller ret navnet/titlen." }
    }
    static func runtime(movie: String, year: Int?) async throws -> FilmRuntime {
        guard let requested = requestedFilm(movie, year: year) else { throw Failure.unavailable }
        let (name, year) = requested
        let query = [name, year.map(String.init), "film"].compactMap { $0 }.joined(separator: " ")
        let titles = try await search(query)
        return try await resolveRuntime(movie: name, year: year, titles: titles) {
            try await wikitextPage($0, section: "0")
        }
    }

    static func resolveRuntime(movie: String, year: Int?, titles: [String],
                               page: @escaping @Sendable (String) async throws -> (title: String?, text: String)) async throws -> FilmRuntime {
        let candidates = Set(titles.filter { sameFilmTitle(movie: movie, year: year, articleTitle: $0) })
        if year == nil && candidates.contains(where: { filmTitleParts($0).year != nil }) { throw Failure.unavailable }
        return try await withThrowingTaskGroup(of: FilmRuntime?.self) { group in
            for candidate in candidates {
                group.addTask {
                    let result = try await page(candidate)
                    guard let title = result.title,
                          let minutes = runtimeMinutes(movie: movie, year: year, articleTitle: title, wikitext: result.text)
                    else { return nil }
                    return FilmRuntime(minutes: minutes, url: article(title))
                }
            }
            var matches: [URL: FilmRuntime] = [:]
            for try await match in group {
                if let match { matches[match.url] = match }
            }
            guard matches.count == 1, let match = matches.values.first else { throw Failure.unavailable }
            return match
        }
    }

    static func runtimeMinutes(movie: String, year: Int?, articleTitle: String, wikitext: String) -> Int? {
        guard let (movie, year) = requestedFilm(movie, year: year),
              sameFilmTitle(movie: movie, year: year, articleTitle: articleTitle),
              let fields = filmInfoboxFields(wikitext) else { return nil }
        let titleYear = filmTitleParts(articleTitle).year
        if year == nil, titleYear != nil { return nil }
        if let year, titleYear == nil {
            let datedFields = fields.filter { ["released", "release_date", "release date"].contains($0.name) }
            guard datedFields.count == 1, releaseYear(datedFields[0].value) == year else { return nil }
        }
        let runtimes = fields.filter { $0.name == "runtime" }
        guard runtimes.count == 1 else { return nil }
        let raw = runtimes[0].value
        let value = captures(#"(?is)^\{\{\s*nowrap\s*\|\s*([^{}|]+?)\s*\}\}$"#, in: raw)?.first ?? raw
        guard let number = captures(#"(?i)^(\d{1,3})(?:\s*min(?:utes?|s)?\.?)?$"#, in: value)?.first,
              let minutes = Int(number), minutes > 0 else { return nil }
        return minutes
    }

    private static func requestedFilm(_ movie: String, year: Int?) -> (title: String, year: Int?)? {
        let title = movie.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(title.count), year.map({ (1870...2100).contains($0) }) != false else { return nil }
        guard let parts = captures(#"^(.+?)\s+\(((?:18|19|20)\d{2}|2100)\)$"#, in: title),
              parts.count == 2, let hintedYear = Int(parts[1]) else { return (title, year) }
        guard year == nil || year == hintedYear else { return nil }
        return (parts[0], hintedYear)
    }

    private static func sameFilmTitle(movie: String, year: Int?, articleTitle: String) -> Bool {
        let parts = filmTitleParts(articleTitle)
        guard normalizedFilmTitle(movie) == normalizedFilmTitle(parts.title) else { return false }
        if let disambiguated = parts.year, let year { return disambiguated == year }
        return true
    }

    private static func filmTitleParts(_ title: String) -> (title: String, year: Int?) {
        guard let parts = captures(#"(?i)^(.+?)\s+\((?:(\d{4})\s+(?:[a-z]+\s+){0,3})?film\)$"#, in: title),
              let base = parts.first else { return (title, nil) }
        return (base, parts.count > 1 ? Int(parts[1]) : nil)
    }

    private static func normalizedFilmTitle(_ title: String) -> String {
        title.replacingOccurrences(of: "’", with: "'").precomposedStringWithCanonicalMapping.lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func releaseYear(_ value: String) -> Int? {
        let template = #"(?i)^\{\{\s*(?:film[ _]date|start[ _]date)(?:\s+and\s+age)?\s*\|\s*(?:df\s*=\s*[yn]\s*\|\s*)?(\d{4})\s*(?:\||\}\})"#
        let date = #"(?i)^(?:(?:[a-z]+\s+\d{1,2},?\s+|\d{1,2}\s+[a-z]+\s+))?(\d{4})(?:-\d{2}-\d{2})?$"#
        return (captures(template, in: value)?.first ?? captures(date, in: value)?.first).flatMap(Int.init)
    }

    private static func captures(_ pattern: String, in value: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
        return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: value).map { String(value[$0]) } ?? "" }
    }

    private static func filmInfoboxFields(_ wikitext: String) -> [(name: String, value: String)]? {
        let text = wikitext.replacingOccurrences(of: #"(?is)<!--.*?-->|<ref\b[^>]*?(?:/\s*>|>.*?</ref\s*>)"#,
                                                with: "", options: .regularExpression)
        guard let start = text.range(of: #"(?im)^\s*\{\{\s*infobox[ _]+film(?=\s*[|}])"#,
                                     options: .regularExpression) else { return nil }
        let trailer = text[start.upperBound...]
        var cursor = trailer.startIndex
        var fieldStart = cursor
        var templates = 0
        var links = 0
        var fields: [(name: String, value: String)] = []
        func storeField(until end: String.Index) {
            let sides = trailer[fieldStart..<end].split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard sides.count == 2 else { return }
            fields.append((sides[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                           sides[1].trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        while cursor < trailer.endIndex {
            let next = trailer.index(after: cursor)
            if next < trailer.endIndex {
                switch (trailer[cursor], trailer[next]) {
                case ("{", "{"): templates += 1
                case ("}", "}"):
                    if templates == 0 { storeField(until: cursor); return fields }
                    templates -= 1
                case ("[", "["): links += 1
                case ("]", "]"): links = max(0, links - 1)
                default:
                    if trailer[cursor] == "|", templates == 0, links == 0 {
                        storeField(until: cursor)
                        fieldStart = next
                    }
                    cursor = next
                    continue
                }
                cursor = trailer.index(after: next)
            } else {
                cursor = next
            }
        }
        return nil
    }

    static func cast(movie: String) async throws -> Page {
        let title = try await find(String(movie.prefix(200)) + " film")
        let section = try await section(title, matching: ["cast", "voice cast", "cast and characters"])
        let text = try await wikitext(title, section: section)
        let names = castNames(text)
        guard !names.isEmpty else { throw Failure.unavailable }
        return .init(title: title, url: article(title), text: text, names: names)
    }
    static func actor(_ name: String) async throws -> Page {
        let title = try await find(String(name.prefix(120)) + " actor")
        let result = try await get(["action": "query", "prop": "extracts", "titles": title, "redirects": "1", "exintro": "1", "explaintext": "1"])
        let pages = (result["query"] as? [String: Any])?["pages"] as? [String: Any] ?? [:]
        let intro = pages.values.compactMap { ($0 as? [String: Any])?["extract"] as? String }.first ?? ""
        guard !intro.isEmpty else { throw Failure.unavailable }
        var films = ""
        var related: [URL] = []
        if let index = try? await section(title, matching: ["filmography", "selected filmography"]) {
            films = (try? await wikitext(title, section: index)) ?? ""
            if let linked = filmographyReference(films), linked != title,
               let credits = try? await wikitext(linked) {
                films = credits
                related = [article(linked)]
            }
        }
        return .init(title: title, url: article(title), text: String(intro.prefix(4_000)) + "\n\nFilmografi:\n" + String(films.prefix(8_000)), names: [], relatedURLs: related)
    }
    static func filmographyReference(_ source: String) -> String? {
        let pattern = #"(?i)\{\{\s*(?:main|see also|further)\s*\|\s*([^|}\n]{1,160})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let range = Range(match.range(at: 1), in: source) else { continue }
            let title = source[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if title.lowercased().contains("filmography"), !title.contains(":"), !title.contains("#"), !title.contains("[") {
                return title
            }
        }
        return nil
    }
    static func castNames(_ source: String) -> [String] {
        let pattern = #"(?m)^\s*\*+\s*(?:'{2,3})?\[\[([^\]|#:\n]{1,120})(?:\|([^\]\n]{1,100}))?\]\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var seen = Set<String>()
        return Array(regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap { match in
            let chosen = match.range(at: 2).location == NSNotFound ? 1 : 2
            guard let range = Range(match.range(at: chosen), in: source) else { return nil }
            let display = String(source[range]).components(separatedBy: " (")[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard (2...100).contains(display.count), seen.insert(display.lowercased()).inserted else { return nil }
            return display
        }.prefix(20))
    }
    private static func search(_ query: String) async throws -> [String] {
        let value = try await get(["action": "query", "list": "search", "srsearch": query, "srnamespace": "0", "srlimit": "3"])
        guard let rows = (value["query"] as? [String: Any])?["search"] as? [[String: Any]] else { throw Failure.unavailable }
        return rows.prefix(3).compactMap { $0["title"] as? String }
    }
    private static func find(_ query: String) async throws -> String {
        guard let title = try await search(query).first else { throw Failure.unavailable }
        return title
    }
    private static func section(_ title: String, matching names: [String]) async throws -> String {
        let value = try await get(["action": "parse", "page": title, "prop": "sections", "redirects": "1"])
        guard let rows = (value["parse"] as? [String: Any])?["sections"] as? [[String: Any]],
              let row = rows.first(where: { names.contains(($0["line"] as? String ?? "").lowercased()) }),
              let index = row["index"] as? String, index.range(of: #"^\d+$"#, options: .regularExpression) != nil else { throw Failure.unavailable }
        return index
    }
    private static func wikitext(_ title: String, section: String? = nil) async throws -> String {
        try await wikitextPage(title, section: section).text
    }
    private static func wikitextPage(_ title: String, section: String?) async throws -> (title: String?, text: String) {
        var arguments = ["action": "parse", "page": title, "prop": "wikitext", "redirects": "1"]
        if let section { arguments["section"] = section }
        let value = try await get(arguments)
        guard let result = value["parse"] as? [String: Any], let item = result["wikitext"] as? [String: Any], let text = item["*"] as? String else { throw Failure.unavailable }
        return (result["title"] as? String, String(text.prefix(20_000)))
    }
    private static func article(_ title: String) -> URL { URL(string: "https://en.wikipedia.org/wiki/")!.appendingPathComponent(title.replacingOccurrences(of: " ", with: "_")) }
    private static func get(_ input: [String: String]) async throws -> [String: Any] {
        var components = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        var args = input; args["format"] = "json"
        components.queryItems = args.sorted { $0.key < $1.key }.map { .init(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw Failure.unavailable }
        var request = URLRequest(url: url); request.timeoutInterval = 15
        request.setValue("FadedAI/1.0 (personal iOS film companion; https://github.com/IamFaded90/sweatcaster-ios)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.host == "en.wikipedia.org", data.count < 1_000_000,
              let value = try JSONSerialization.jsonObject(with: data) as? [String: Any], value["error"] == nil else { throw Failure.unavailable }
        return value
    }
}
