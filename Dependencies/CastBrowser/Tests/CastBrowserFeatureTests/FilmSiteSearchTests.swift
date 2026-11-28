import Foundation
import XCTest
@testable import CastBrowserFeature

final class FilmSiteSearchTests: XCTestCase {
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
}
