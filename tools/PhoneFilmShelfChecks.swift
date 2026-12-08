
import Foundation

@main struct PhoneFilmShelfChecks {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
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
        print("PASS: view list, duplicate protection, preserved episode history, future/past separation, reminders and exact spoiler-safe context")
    }
}
