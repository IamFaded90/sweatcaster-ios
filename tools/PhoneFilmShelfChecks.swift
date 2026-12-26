
import Foundation

@main struct PhoneFilmShelfChecks {
    private static func reject(_ key: String?, _ target: PhoneFilmLibrary.Target,
                               in entry: inout PhoneFilmLibrary.Entry) throws {
        let before = entry
        do {
            try entry.setPageKey(key, for: target)
            fatalError("Invalid or stale page binding accepted")
        } catch PhoneFilmLibrary.Failure.invalid {}
        precondition(entry == before, "Rejected callback mutated the shelf")
    }

    private static func checkTargets(now: Date) throws {
        typealias Entry = PhoneFilmLibrary.Entry
        typealias Episode = PhoneFilmLibrary.Episode
        let seriesKey = String(repeating: "a1", count: 32)
        let episodeKey = String(repeating: "b2", count: 32)
        let otherKey = String(repeating: "c3", count: 32)
        let pilot = Episode(id: 101, season: 1, number: 2, title: "Pilot", airsAt: now, airDate: nil)
        let later = Episode(id: 102, season: 1, number: 4, title: "Later",
                            airsAt: now.addingTimeInterval(30), airDate: nil)
        let unknown = Episode(id: 100, season: 1, number: 1, title: "Unknown", airsAt: nil, airDate: nil)
        var entry = Entry(title: "Demo", kind: .series, year: 2026)
        entry.refreshEpisodes([later, unknown, pilot], show: 41)
        let original = entry.titleTarget
        let first = entry.cardTarget(asOf: now)
        precondition(first == entry.target(for: pilot) && first.episodeID == 101 && first.showID == 41)
        precondition(first.id != original.id && first.query == "Demo S01E02 (2026)")
        precondition(original.query == "Demo (2026)" && original.episodeID == nil)
        precondition(entry.cardTarget(asOf: now.addingTimeInterval(-1)) == original)
        let legacy = try JSONEncoder().encode(PhoneFilmLibrary.Shelf(entries: [entry]))
        precondition(!String(decoding: legacy, as: UTF8.self).contains("pageKey"))
        var shelf = try JSONDecoder().decode(PhoneFilmLibrary.Shelf.self, from: legacy)
        precondition(shelf.entries == [entry] && shelf.valid)
        let chat = shelf.companionContext(exactTitle: "Demo")

        for invalid in ["", String(seriesKey.dropLast()), seriesKey + "a", seriesKey.uppercased(),
                        String(repeating: "z", count: 64), "https://example.invalid/watch?secret=123"] {
            try reject(invalid, original, in: &entry)
            try reject(invalid, first, in: &entry)
        }
        try entry.setPageKey(seriesKey, for: original)
        precondition(entry.cardTarget(asOf: now).pageKey == nil)
        try entry.setPageKey(episodeKey, for: first)
        let linked = entry.cardTarget(asOf: now)
        precondition(linked.pageKey == episodeKey && entry.titleTarget.pageKey == seriesKey)
        try reject(nil, first, in: &entry)
        try reject(otherKey, original, in: &entry)
        var other = entry
        other.id = UUID()
        try reject(otherKey, linked, in: &other)
        other = entry
        other.year = 1999
        try reject(otherKey, linked, in: &other)
        try reject(nil, entry.titleTarget, in: &other)

        try shelf.replace(entry)
        let bytes = try JSONEncoder().encode(shelf)
        let roundTrip = try JSONDecoder().decode(PhoneFilmLibrary.Shelf.self, from: bytes)
        precondition(roundTrip == shelf && roundTrip.valid)
        precondition(roundTrip.companionContext(exactTitle: "Demo") == chat)
        precondition(roundTrip.entries[0].episodes.first(where: { $0.id == later.id })?.pageKey == nil)
        try entry.setPageKey(nil, for: linked)
        precondition(entry.cardTarget(asOf: now).pageKey == nil && entry.pageKey == seriesKey)
        try reject(otherKey, linked, in: &entry)
        precondition(roundTrip.entries[0].cardTarget(asOf: now) == linked)
        entry = roundTrip.entries[0]
        try entry.setPageKey(nil, for: entry.titleTarget)
        precondition(entry.pageKey == nil && entry.cardTarget(asOf: now) == linked)
        entry.markEpisode(pilot.id, at: now)
        precondition(entry.cardTarget(asOf: now) == entry.titleTarget)
        precondition(entry.upcoming(asOf: now)?.id == later.id)
        precondition(entry.cardTarget(asOf: now.addingTimeInterval(30)).episodeID == later.id)

        // Incoming metadata must never supply a saved page, even with a valid-looking key.
        var injected = pilot
        injected.pageKey = otherKey
        entry = roundTrip.entries[0]
        entry.refreshEpisodes([injected, later], show: 41)
        precondition(entry.cardTarget(asOf: now) == linked)
        for changed in [
            Episode(id: 101, season: 2, number: 2, title: "Pilot", airsAt: now, airDate: nil),
            Episode(id: 101, season: 1, number: 3, title: "Pilot", airsAt: now, airDate: nil),
            Episode(id: 777, season: 1, number: 2, title: "Pilot", airsAt: now, airDate: nil)
        ] {
            other = entry
            other.refreshEpisodes([changed], show: 41)
            precondition(other.cardTarget(asOf: now).pageKey == nil)
            try reject(episodeKey, linked, in: &other)
        }
        entry.refreshEpisodes([injected], show: 42)
        precondition(entry.showID == 42 && entry.cardTarget(asOf: now).pageKey == nil)
        try reject(otherKey, linked, in: &entry)
        var movie = Entry(title: "Demo", kind: .movie)
        precondition(movie.titleTarget.query == "Demo")
        movie.year = 1999
        try movie.setPageKey(otherKey, for: movie.titleTarget)
        precondition(movie.cardTarget(asOf: now).query == "Demo (1999)" && movie.pageKey == otherKey)
        try shelf.add(movie)
        precondition(shelf.entries[1].pageKey == seriesKey && shelf.entries[0].pageKey == otherKey)
        movie.title = String(repeating: "A", count: 200)
        precondition(movie.titleTarget.query.count == 200 && movie.titleTarget.query.hasSuffix(" (1999)"))
        print("PASS: exact title/year and episode targets, release boundary, stale callbacks, metadata refresh, legacy pages, persistence, isolation and unlink")
    }

    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try checkTargets(now: now)
        let old = now.addingTimeInterval(-120)
        let future = now.addingTimeInterval(1_200)
        var show = PhoneFilmLibrary.Entry(title: "Demo", kind: .series, year: 2026)
        show.episodes = [
            .init(id: 5, season: 2, number: 2, title: "Future", airsAt: future, airDate: nil),
            .init(id: 1, season: 1, number: 1, title: "Pilot", airsAt: old, airDate: nil),
            .init(id: 3, season: 1, number: 3, title: "Missing prior number", airsAt: old, airDate: nil),
            .init(id: 4, season: 2, number: 1, title: "Unknown date", airsAt: nil, airDate: nil)
        ]
        precondition(show.nextEpisode(asOf: now)?.id == 1)
        show.markEpisode(1, at: now)
        precondition(show.nextEpisode(asOf: now)?.id == 3)
        precondition(show.upcoming(asOf: now)?.id == 5)
        show.markEpisode(5, at: now)
        precondition(show.watchedEpisodes[5] == nil)
        let dated = PhoneFilmLibrary.Episode(id: 8, season: 4, number: 1, title: "Future date only",
                                            airsAt: nil, airDate: "2099-12-30")
        precondition(!dated.canMarkSeen(at: now))
        show.markEpisode(3, at: now)
        precondition(show.nextEpisode(asOf: now) == nil)
        show.favorite = true
        show.collection = "Weekend"
        var shelf = PhoneFilmLibrary.Shelf()
        try shelf.add(show)
        do {
            try shelf.add(.init(title: " demo ", kind: .series, year: 2026))
            fatalError("Duplicated season item")
        } catch PhoneFilmLibrary.Failure.duplicate {}
        precondition(shelf.companionContext(exactTitle: "Demo")?.contains("S1 E1") == true)
        precondition(shelf.companionContext(exactTitle: "Demo")?.contains("S2 E2") == false)
        precondition(shelf.companionContext(exactTitle: "Other Demo") == nil)
        try shelf.add(.init(title: "Demo", kind: .movie, year: 1999))
        precondition(shelf.companionContext(exactTitle: "Demo") == nil)
        precondition(shelf.filtered(favorites: true, collection: "Weekend").map(\.id) == [show.id])
        let restored = try JSONDecoder().decode(PhoneFilmLibrary.Shelf.self, from: JSONEncoder().encode(shelf))
        precondition(restored == shelf && restored.valid && restored.entries[1].reminderID == show.reminderID)
        // Old shelves have no poster field. A poster must never enter chat context.
        let legacy = try JSONEncoder().encode(restored)
        precondition(!String(decoding: legacy, as: UTF8.self).contains("posterJPEG"))
        var withArt = try JSONDecoder().decode(PhoneFilmLibrary.Shelf.self, from: legacy)
        precondition(withArt.entries.allSatisfy { $0.posterJPEG == nil })
        withArt.entries.removeFirst()
        let context = withArt.companionContext(exactTitle: "Demo")
        withArt.entries[0].posterJPEG = Data(repeating: 123, count: 64_000)
        precondition(withArt.valid && withArt.companionContext(exactTitle: "Demo") == context)
        let reloaded = try JSONDecoder().decode(PhoneFilmLibrary.Shelf.self, from: JSONEncoder().encode(withArt))
        precondition(reloaded == withArt)
        withArt.entries[0].posterJPEG = Data(repeating: 123, count: 64_001)
        precondition(!withArt.valid)
        withArt.entries[0].posterJPEG = nil
        let cleared = try JSONEncoder().encode(withArt)
        precondition(withArt.valid && !String(decoding: cleared, as: UTF8.self).contains("posterJPEG"))
        print("PASS: optional poster, legacy data, size limit, removal, persistence and isolation from chat")
        print("PASS: view list, duplicate protection, preserved episode history, future/past separation, reminders and exact spoiler-safe context")
    }
}
