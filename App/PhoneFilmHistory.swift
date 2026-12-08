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
        var values = clips(defaults: defaults).filter { !($0.filmID == context.id && abs($0.position - context.position) < 1) }
        values.append(.init(filmID: context.id, position: context.position, text: String(text.prefix(3_200))))
        if let data = try? JSONEncoder().encode(Array(values.suffix(60))) { defaults.set(data, forKey: key) }
    }
    static func seen(through context: PhoneFilmContext, defaults: UserDefaults = .standard) -> String {
        let eligible = clips(defaults: defaults).filter { $0.filmID == context.id && $0.position <= context.position }
            .sorted { $0.position < $1.position }.suffix(12)
        return String(eligible.map { "Ved \(Int($0.position)) sek.: \($0.text)" }.joined(separator: "\n\n").suffix(9_000))
    }
    static func forget(_ filmID: String, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(clips(defaults: defaults).filter { $0.filmID != filmID }) { defaults.set(data, forKey: key) }
    }
}


/// A local viewing list; not a replacement for Cast bookmarks or the scene transcript.
enum PhoneFilmLibrary {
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

        var valid: Bool {
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.utf8.count <= 200 &&
                collection.utf8.count <= 80 && (year == nil || (1870...2200).contains(year ?? 0)) &&
                episodes.count <= 1_000 && Set(episodes.map(\.id)).count == episodes.count &&
                watchedEpisodes.count <= 1_000 &&
                episodes.allSatisfy { $0.id > 0 && $0.season > 0 && $0.number > 0 && $0.title.utf8.count <= 240 }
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
