import Foundation
import XCTest
@testable import CastBrowserFeature

final class SavedPageTests: XCTestCase {
    @MainActor func testExactEpisodeAndBookmarkRemainDistinctAfterAnotherCastAndDeletion() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = "https://example.org/series/8?episode=2"
        let saved = BrowserLink(title: "Serie S01E02", url: url)
        let next = BrowserLink(title: saved.title, url: "https://example.org/series/8?episode=3")
        defaults.set(try JSONEncoder().encode([saved, next]), forKey: "castbrowser.bookmarks")
        let links = CastLibraryBridge.linkableItems(defaults: defaults)
        XCTAssertEqual(Set(links.map(\.pageKey)).count, 2)
        let key = try XCTUnwrap(links.first?.pageKey)
        let bookmark = try XCTUnwrap(links.first)
        XCTAssertTrue(CastLibraryBridge.hasSavedBookmark(bookmark, defaults: defaults))
        XCTAssertEqual(key.count, 64)
        XCTAssertFalse(key.contains("example.org"))
        let video = VideoCandidate(url: "https://example.org/file.mp4", mime: "video/mp4", title: "Another title",
                                   pageTitle: "Page", pageURL: url, poster: nil, duration: 500,
                                   isDirect: true, subtitles: [], isHLSMaster: nil, hasAudioTrack: nil)
        let recent = RecentCast(video: video, castAt: Date(), receiverAttempt: UUID())
        defaults.set(try JSONEncoder().encode([recent]), forKey: "castbrowser.recentCasts")
        XCTAssertEqual(CastLibraryBridge.savedItem(key: key, defaults: defaults)?.title, saved.title)
        XCTAssertEqual(CastLibraryBridge.linkableItems(defaults: defaults).count, 3)
        XCTAssertEqual(CastLibraryBridge.items(defaults: defaults).count, 2)
        defaults.removeObject(forKey: "castbrowser.bookmarks")
        XCTAssertFalse(CastLibraryBridge.hasSavedBookmark(bookmark, defaults: defaults))
        XCTAssertNil(CastLibraryBridge.savedItem(key: key, defaults: defaults))
        XCTAssertNil(CastLibraryBridge.savedPageKey(forResumeID: saved.title, defaults: defaults))
    }

    func testPersistentPageRequiresMediaRouteAndSameOriginWithoutPrivateParameters() throws {
        let site = try XCTUnwrap(URL(string: "https://example.org/"))
        for (path, label) in [
            ("series/8?episode=2", "Afsnit 2"), ("series/8?episode=3", "Afsnit 3"),
            ("tv/123/season/3/episode/7#player", "S03E07"), ("watch?id=123&season=1&e=5", "S01E05")
        ] {
            XCTAssertEqual(FilmSiteSearch.episodeLabel(for: try XCTUnwrap(URL(string: site.absoluteString + path))), label)
        }
        for path in ["movie/2026", "series/3/episode/1?episode=2", "watch?id=5&token=secret", "movie/3?season=1"] {
            XCTAssertNil(FilmSiteSearch.episodeLabel(for: try XCTUnwrap(URL(string: site.absoluteString + path))))
        }
        for path in ["movie/123", "da/serie/test/episode/5", "series/8?episode=2",
                     "tv/123/season/3/episode/7#player", "watch?id=123"] {
            XCTAssertTrue(FilmSiteSearch.canLinkPage(try XCTUnwrap(URL(string: site.absoluteString + path)), on: site), path)
        }
        for path in ["", "movie", "movies/search", "film/account/reset", "watch?id=7&auth=secret",
                     "movie/123?token=redacted", "watch#access_token=secret", "film/2?episode=1&episode=2",
                     "movie/1%2Faccount", "movie/123/index.m3u8", "profile/series/1", "series/4?search=title"] {
            XCTAssertFalse(FilmSiteSearch.canLinkPage(try XCTUnwrap(URL(string: site.absoluteString + path)), on: site), path)
        }
        for raw in ["https://other.example/movie/123", "http://example.org/movie/123",
                    "https://example.org:9000/series/1", "https://login@example.org/movie/1"] {
            XCTAssertFalse(FilmSiteSearch.canLinkPage(try XCTUnwrap(URL(string: raw)), on: site), raw)
        }
    }

    @MainActor func testCannotLinkHomeSearchLoginOrCredentialPages() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sites = ["https://example.org/", "https://example.org/search/Title", "https://example.org/movie?q=other",
                     "https://example.org/login", "https://name:password@example.org/movie/1", "file:///movie/1"]
        defaults.set(try JSONEncoder().encode(sites.map { BrowserLink(title: "Title", url: $0) }),
                     forKey: "castbrowser.bookmarks")
        XCTAssertTrue(CastLibraryBridge.linkableItems(defaults: defaults).isEmpty)
    }
}
