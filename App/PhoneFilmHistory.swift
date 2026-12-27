import Foundation

enum PhoneFilmHistory {
    struct Clip: Codable, Equatable {
        let filmID: String
        let position: Double
        let text: String
    }
    static let key = "fadedai.film.seen-clips.v1"
    static func clips(defaults: UserDefaults = .standard) -> [Clip] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Clip].self, from: $0) } ?? []
    }
    static func remember(_ text: String, context: PhoneFilmContext, defaults: UserDefaults = .standard) {
        guard context.position.isFinite, context.position >= 0, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var values = clips(defaults: defaults).filter { !($0.filmID == context.historyID && abs($0.position - context.position) < 1) }
        values.append(.init(filmID: context.historyID, position: context.position, text: String(text.prefix(3_200))))
        if let data = try? JSONEncoder().encode(Array(values.suffix(60))) { defaults.set(data, forKey: key) }
    }
    static func seen(through context: PhoneFilmContext, defaults: UserDefaults = .standard) -> String {
        let eligible = clips(defaults: defaults).filter { $0.filmID == context.historyID && $0.position <= context.position }
            .sorted { $0.position < $1.position }.suffix(12)
        return String(eligible.map { "Ved \(Int($0.position)) sek.: \($0.text)" }.joined(separator: "\n\n").suffix(9_000))
    }
    static func forget(_ filmID: String, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(clips(defaults: defaults).filter { $0.filmID != filmID }) { defaults.set(data, forKey: key) }
    }
}

/// Runde D (05A/05D/05E/05F): bekræftede genoptagelsespunkter oven på den
/// eksisterende PhoneFilmHistory. PhoneFilmHistory gemmer kun sete uddrag til
/// filmvennen; den har intet felt til afspilningsposition pr. enhed, så dette
/// lag tilføjes additivt i samme mønster (UserDefaults + Codable) i stedet for
/// at udskifte historikken. En position er kun "bekræftet", når den kommer fra
/// den aktive afspillers egen nowPlaying-måling (CastLibraryBridge).
enum PhoneFilmResume {
    struct Point: Codable, Equatable, Identifiable, Sendable {
        var filmID: String
        var title: String
        var episodeID: String?
        var playerID: String
        var position: Double
        var confirmed: Bool
        var updated: Date
        var id: String { filmID + "|" + (episodeID ?? "") + "|" + playerID }
    }
    static let key = "fadedai.film.resume.v1"
    static let queueKey = "fadedai.film.queue.v1"
    static let activePlayerKey = "fadedai.film.active-player.v1"

    static func points(defaults: UserDefaults = .standard) -> [Point] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Point].self, from: $0) } ?? []
    }
    private static func save(_ values: [Point], defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(Array(values.suffix(60))) { defaults.set(data, forKey: key) }
    }
    /// Gem seneste bekræftede position. Kaldes ved tabt forbindelse og ved
    /// enhedsskift, så positionen overlever begge dele.
    static func remember(_ point: Point, explicitSeek: Bool = false, defaults: UserDefaults = .standard) {
        guard point.confirmed, point.updated.timeIntervalSince1970.isFinite, point.position.isFinite, (point.position > 0 || (explicitSeek && point.position == 0)), !point.filmID.isEmpty, !point.playerID.isEmpty else { return }
        // Plan 5 (S12): et nyt playbackChanged med position tæt på 0 må ikke
        // overskrive et markant længere bekræftet punkt for samme
        // film+episode+afspiller — det er typisk afspillerens nulstilling ved
        // forbindelsestab, ikke et reelt nyt afspilningsforløb fra start.
        let history = points(defaults: defaults)
        let sameEpisode = history.filter { $0.filmID == point.filmID && $0.episodeID == point.episodeID && $0.confirmed }
        if let latest = sameEpisode.max(by: { $0.updated < $1.updated }) {
            guard point.updated >= latest.updated else { return }
            if !explicitSeek && latest.playerID != point.playerID && latest.position > 15 && point.position < 3 { return }
            if latest.playerID == point.playerID && latest.position == point.position { return }
        }
        if !explicitSeek, let existing = sameEpisode.first(where: { $0.playerID == point.playerID }),
           existing.position - point.position > 10, point.position < existing.position * 0.75 { return }
        var values = history.filter { $0.id != point.id }
        values.append(point)
        save(values, defaults: defaults)
    }
    static func latest(filmID: String, episodeID: String?, defaults: UserDefaults = .standard) -> Point? {
        points(defaults: defaults).filter { $0.filmID == filmID && $0.episodeID == episodeID }.max { $0.updated < $1.updated }
    }
    static func latest(filmID: String, defaults: UserDefaults = .standard) -> Point? {
        points(defaults: defaults).filter { $0.filmID == filmID }.max { $0.updated < $1.updated }
    }
    static func latestOverall(defaults: UserDefaults = .standard) -> Point? {
        points(defaults: defaults).max { $0.updated < $1.updated }
    }
    /// 05F: fjernelse fra Fortsæt returnerer det fjernede punkt, så kalderen
    /// kan tilbyde Fortryd med præcis samme data.
    @discardableResult
    static func remove(filmID: String, defaults: UserDefaults = .standard) -> [Point] {
        let removed = points(defaults: defaults).filter { $0.filmID == filmID }
        save(points(defaults: defaults).filter { $0.filmID != filmID }, defaults: defaults)
        return removed
    }
    static func restore(_ removed: [Point], defaults: UserDefaults = .standard) {
        var values = points(defaults: defaults)
        for point in removed where !values.contains(where: { $0.id == point.id }) { values.append(point) }
        save(values, defaults: defaults)
    }
    /// 05D/05E: kun én afspiller må være aktiv ad gangen. Overtagelse sker kun
    /// ved et eksplicit kald herfra; den tidligere afspiller frigives samme sted.
    static func claim(playerID: String, filmID: String, defaults: UserDefaults = .standard) -> Bool {
        guard !playerID.isEmpty, !filmID.isEmpty else { return false }
        defaults.set(playerID + "|" + filmID, forKey: activePlayerKey)
        return true
    }
    static func activePlayer(defaults: UserDefaults = .standard) -> (playerID: String, filmID: String)? {
        guard let raw = defaults.string(forKey: activePlayerKey),
              let split = raw.firstIndex(of: "|") else { return nil }
        return (String(raw[..<split]), String(raw[raw.index(after: split)...]))
    }
    static func release(playerID: String, defaults: UserDefaults = .standard) {
        if activePlayer(defaults: defaults)?.playerID == playerID { defaults.removeObject(forKey: activePlayerKey) }
    }
    /// 05B: Fortsæt-kø uden dobbeltindslag. Samme titel kan kun stå én gang;
    /// flytning bruger de faktiske indekser fra listen.
    static func queue(defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: queueKey) ?? []
    }
    static func enqueue(_ filmID: String, defaults: UserDefaults = .standard) {
        guard !filmID.isEmpty else { return }
        var values = queue(defaults: defaults)
        guard !values.contains(filmID) else { return }
        values.append(filmID)
        defaults.set(values, forKey: queueKey)
    }
    static func move(from source: Int, to destination: Int, defaults: UserDefaults = .standard) {
        var values = queue(defaults: defaults)
        guard values.indices.contains(source) else { return }
        let item = values.remove(at: source)
        values.insert(item, at: min(max(0, destination), values.count))
        defaults.set(values, forKey: queueKey)
    }
    static func dequeue(_ filmID: String, defaults: UserDefaults = .standard) {
        defaults.set(queue(defaults: defaults).filter { $0 != filmID }, forKey: queueKey)
    }
    /// Plan 5 (05F): Fortsæt-listen ejes af pakken (CastLibraryBridge), så
    /// App kan ikke slette dens poster hos tjenesten — kun skjule dem lokalt
    /// på denne iPhone. Brugerteksten skal derfor sige "Skjult på denne
    /// iPhone", aldrig antyde sletning hos tjenesten.
    static let hiddenContinueKey = "fadedai.film.hidden-continue.v1"
    static func hiddenContinueIDs(defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: hiddenContinueKey) ?? [])
    }
    static func hideContinue(_ filmID: String, defaults: UserDefaults = .standard) {
        guard !filmID.isEmpty else { return }
        defaults.set(Array(hiddenContinueIDs(defaults: defaults).union([filmID])).sorted(), forKey: hiddenContinueKey)
    }
    static func unhideContinue(_ filmID: String, defaults: UserDefaults = .standard) {
        defaults.set(Array(hiddenContinueIDs(defaults: defaults).subtracting([filmID])).sorted(), forKey: hiddenContinueKey)
    }
}


/// A local viewing list; not a replacement for Cast bookmarks or the scene transcript.
enum PhoneFilmLibrary {
    /// Only a local page identifier travels with a card. Stream URLs, cookies and
    /// links to the metadata provider are never playback destinations.
    static func validKey(_ key: String?) -> Bool {
        guard let key else { return true }
        return key.utf8.count == 64 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    struct Target: Identifiable, Equatable, Sendable {
        let entryID: UUID
        let kind: Kind
        let title: String
        let year: Int?
        let showID: Int?
        let episodeID: Int?
        let episodeLabel: String?
        let pageKey: String?

        var id: String { entryID.uuidString + "-" + (episodeID.map { String($0) } ?? "title") }
        var query: String {
            let suffix = (episodeLabel.map { " " + $0 } ?? "") + (year.map { " (\($0))" } ?? "")
            return String(title.prefix(max(0, 200 - suffix.count))) + suffix
        }
        var label: String { episodeLabel ?? (kind == .movie ? "filmen" : "serien") }
    }

    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case movie, series
        var id: String { rawValue }
        var title: String { self == .movie ? "Film" : "Serie" }
    }

    struct Episode: Codable, Equatable, Identifiable, Sendable {
        let id: Int
        let season: Int
        let number: Int
        let title: String
        let airsAt: Date?
        let airDate: String?
        var pageKey: String?

        func canMarkSeen(at now: Date) -> Bool {
            if let airsAt { return airsAt <= now }
            guard let airDate else { return true }
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            let fields = utc.dateComponents([.year, .month, .day], from: now)
            guard let year = fields.year, let month = fields.month, let day = fields.day,
                  airDate.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
            else { return true }
            return airDate <= String(format: "%04d-%02d-%02d", year, month, day)
        }
    }

    struct Entry: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var title: String
        var kind: Kind
        var year: Int?
        var favorite = false
        var collection = ""
        var movieWatchedAt: Date?
        var minutes: Int?
        var reference: URL?
        var showID: Int?
        var episodes: [Episode] = []
        var watchedEpisodes: [Int: Date] = [:]
        var reminderEpisode: Int?
        // A small local thumbnail, deleted atomically with its shelf entry.
        // Older lists decode without a poster. Never store the full photo.
        var posterJPEG: Data?
        var pageKey: String?

        var valid: Bool {
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.utf8.count <= 200 &&
                collection.utf8.count <= 80 && (year == nil || (1870...2200).contains(year ?? 0)) &&
                episodes.count <= 1_000 && Set(episodes.map(\.id)).count == episodes.count &&
                watchedEpisodes.count <= 1_000 && (posterJPEG?.count ?? 0) <= 64_000 &&
                PhoneFilmLibrary.validKey(pageKey) &&
                episodes.allSatisfy {
                    $0.id > 0 && $0.season > 0 && $0.number > 0 && $0.title.utf8.count <= 240 &&
                        PhoneFilmLibrary.validKey($0.pageKey)
                }
        }

        var titleTarget: Target {
            Target(entryID: id, kind: kind, title: title, year: year, showID: showID,
                   episodeID: nil, episodeLabel: nil, pageKey: pageKey)
        }

        func target(for episode: Episode) -> Target {
            let label = "S" + (episode.season < 10 ? "0" : "") + String(episode.season)
                + "E" + (episode.number < 10 ? "0" : "") + String(episode.number)
            return Target(entryID: id, kind: kind, title: title, year: year, showID: showID,
                          episodeID: episode.id, episodeLabel: label, pageKey: episode.pageKey)
        }

        func cardTarget(asOf now: Date) -> Target {
            guard let next = nextEpisode(asOf: now) else { return titleTarget }
            return target(for: next)
        }

        func contains(_ target: Target) -> Bool {
            if let episodeID = target.episodeID {
                guard kind == .series, let episode = episodes.first(where: { $0.id == episodeID }) else { return false }
                return self.target(for: episode) == target
            }
            return titleTarget == target
        }

        mutating func setPageKey(_ key: String?, for target: Target) throws {
            guard contains(target), PhoneFilmLibrary.validKey(key) else { throw Failure.invalid }
            if let episodeID = target.episodeID {
                guard let index = episodes.firstIndex(where: { $0.id == episodeID }) else { throw Failure.invalid }
                episodes[index].pageKey = key
            } else {
                pageKey = key
            }
        }

        mutating func refreshEpisodes(_ updated: [Episode], show: Int) {
            let existing = Dictionary(episodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let sameSeries = showID == show
            episodes = updated.map { value in
                var result = value
                result.pageKey = nil
                if sameSeries, let old = existing[value.id], old.season == value.season, old.number == value.number {
                    result.pageKey = old.pageKey
                }
                return result
            }
            showID = show
        }

        // Adapted from Cronica's EpisodeHelper.swift at
        // f1bc461547ba4b490a48431653a73143d25c0c11, MIT (see docs/CRONICA-LICENSE.txt).
        // Instead of assuming consecutive episode numbers, use the actual catalogue
        // and refuse future or undated episodes when choosing something to watch.
        func nextEpisode(asOf now: Date) -> Episode? {
            guard kind == .series else { return nil }
            let candidates = episodes.filter { episode in
                watchedEpisodes[episode.id] == nil && episode.airsAt.map { $0 <= now } == true
            }
            return candidates.min { ($0.season, $0.number, $0.id) < ($1.season, $1.number, $1.id) }
        }

        func upcoming(asOf now: Date) -> Episode? {
            guard kind == .series else { return nil }
            return episodes.filter { watchedEpisodes[$0.id] == nil && $0.airsAt.map { $0 > now } == true }
                .min { ($0.airsAt ?? .distantFuture, $0.id) < ($1.airsAt ?? .distantFuture, $1.id) }
        }

        var reminderID: String { "fadedai.film.release." + id.uuidString.lowercased() }

        mutating func markEpisode(_ id: Int, at date: Date) {
            guard kind == .series, episodes.contains(where: {
                $0.id == id && $0.canMarkSeen(at: date)
            }) else { return }
            if watchedEpisodes[id] == nil { watchedEpisodes[id] = date }
            else { watchedEpisodes[id] = nil }
        }
    }

    struct Shelf: Codable, Equatable {
        var entries: [Entry] = []

        var valid: Bool {
            entries.count <= 120 && entries.allSatisfy(\.valid) && Set(entries.map(\.id)).count == entries.count
        }

        func filtered(favorites: Bool, collection: String?) -> [Entry] {
            entries.filter { (!favorites || $0.favorite) && (collection == nil || collection == $0.collection) }
        }


        func companionContext(exactTitle: String) -> String? {
            let name = exactTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let matches = entries.filter { $0.title.caseInsensitiveCompare(name) == .orderedSame }
            guard matches.count == 1, let item = matches.first else { return nil }
            if item.kind == .movie {
                return item.movieWatchedAt == nil ? "Filmen er på brugerens se-liste og ikke markeret som set."
                    : "Brugeren har markeret filmen som set. Det siger intet om den aktuelle afspilningsposition."
            }
            let seen = item.episodes.filter { item.watchedEpisodes[$0.id] != nil }
                .sorted { ($0.season, $0.number) < ($1.season, $1.number) }.suffix(8)
            if seen.isEmpty { return "Serien er på brugerens se-liste, men ingen afsnit er markeret som set." }
            return "Afsnit, brugeren selv har markeret som set: "
                + seen.map { "S\($0.season) E\($0.number)" }.joined(separator: ", ")
                + ". Det siger intet om handlingen eller den aktuelle afspilningsposition."
        }

        mutating func add(_ entry: Entry) throws {
            guard entry.valid, entries.count < 120 else { throw Failure.invalid }
            let identity = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entries.contains(where: { existing in
                existing.kind == entry.kind && existing.year == entry.year &&
                    existing.title.caseInsensitiveCompare(identity) == .orderedSame
            }) else { throw Failure.duplicate }
            var clean = entry
            clean.title = identity
            entries.insert(clean, at: 0)
        }

        mutating func replace(_ entry: Entry) throws {
            guard entry.valid, let index = entries.firstIndex(where: { $0.id == entry.id }) else { throw Failure.invalid }
            entries[index] = entry
        }
    }

    enum Failure: LocalizedError {
        case invalid, duplicate, unavailable, reminder
        var errorDescription: String? {
            switch self {
            case .invalid: "Titlen eller listen kan ikke gemmes."
            case .duplicate: "Titlen er allerede på din se-liste."
            case .unavailable: "Kunne ikke hente sikre oplysninger for den valgte titel."
            case .reminder: "Påmindelsen kunne ikke oprettes. Tjek notifikationstilladelsen."
            }
        }
    }
}
