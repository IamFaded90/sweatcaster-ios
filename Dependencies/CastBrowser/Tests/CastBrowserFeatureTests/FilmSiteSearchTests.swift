import Foundation
import XCTest
@testable import CastBrowserFeature

final class FilmSiteSearchTests: XCTestCase {
    func testHomeAndPlayerUseOnlyRemainingValidBookmarks() {
        let valid = "https://example.com/film"
        let other = "https://www.cinejoy.pk/"
        let unsafe = "https://private:password@example.com"
        XCTAssertEqual(FilmSiteSearch.preferredSite(in: [unsafe, valid, other], saved: valid), valid)
        XCTAssertEqual(FilmSiteSearch.preferredSite(in: [unsafe, valid, other], saved: unsafe), other)
        XCTAssertEqual(FilmSiteSearch.preferredSite(in: [unsafe, valid], saved: other), valid)
        XCTAssertNil(FilmSiteSearch.preferredSite(in: [unsafe, "file:///a"], saved: valid))
        XCTAssertNil(FilmSiteSearch.preferredSite(in: [], saved: other))
    }

    func testCinejoyUsesOneEncodedPathSegment() throws {
        let site = try XCTUnwrap(URL(string: "https://cinejoy.pk/movie/old?track=1#player"))
        let result = try XCTUnwrap(FilmSiteSearch.directURL("  Amélie / ? # &  ", on: site))
        XCTAssertEqual(result.host, "cinejoy.pk")
        XCTAssertEqual(result.path, "/search/Amélie / ? # &")
        XCTAssertNil(URLComponents(url: result, resolvingAgainstBaseURL: false)?.query)
        XCTAssertTrue(result.absoluteString.contains("%2F"))
        XCTAssertTrue(result.absoluteString.contains("%23"))
    }
    func testOnlyKnownSiteUsesDirectRoute() throws {
        XCTAssertNil(FilmSiteSearch.directURL("test", on: try XCTUnwrap(URL(string: "https://example.com/"))))
        XCTAssertNil(FilmSiteSearch.directURL("  ", on: try XCTUnwrap(URL(string: "https://cinejoy.pk/"))))
        XCTAssertNil(FilmSiteSearch.host(try XCTUnwrap(URL(string: "https://user:secret@cinejoy.pk/"))))
        XCTAssertNil(FilmSiteSearch.host(try XCTUnwrap(URL(string: "javascript:alert(1)"))))
        XCTAssertEqual(FilmSiteSearch.query(String(repeating: "x", count: 300)).count, 200)
    }

    func testManualSelectionStaysOnTheConfirmedBookmarkAndExcludesSearchAndLogin() throws {
        let site = try XCTUnwrap(URL(string: "https://example.com/"))
        for raw in ["https://another.example/movie/1", "https://example.com:8443/movie/1",
                    "https://example.com/", "https://example.com/search/Film", "https://example.com/account/signin",
                    "https://user:pass@example.com/movie/1"] {
            XCTAssertFalse(FilmSiteSearch.canUsePage(try XCTUnwrap(URL(string: raw)), on: site), raw)
        }
        XCTAssertTrue(FilmSiteSearch.canUsePage(try XCTUnwrap(URL(string: "https://www.example.com/watch/1#player")), on: site))
    }

    func testSelectedPlayerPageIgnoresAnchorButNotDifferentEpisodeOrTitle() throws {
        let selected = try XCTUnwrap(URL(string: "https://example.com/show/1?episode=2"))
        let anchored = try XCTUnwrap(URL(string: "https://www.example.com/show/1/?episode=2#player"))
        let otherEpisode = try XCTUnwrap(URL(string: "https://example.com/show/1?episode=3"))
        let otherTitle = try XCTUnwrap(URL(string: "https://example.com/show/2?episode=2"))
        XCTAssertTrue(FilmSiteSearch.samePage(anchored, as: selected))
        XCTAssertFalse(FilmSiteSearch.samePage(otherEpisode, as: selected))
        XCTAssertFalse(FilmSiteSearch.samePage(otherTitle, as: selected))
    }
}
