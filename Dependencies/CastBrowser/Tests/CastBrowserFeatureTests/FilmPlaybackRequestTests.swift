import Foundation
import XCTest
@testable import CastBrowserFeature

final class FilmPlaybackRequestTests: XCTestCase {
    func testDanishCommandsAndDestination() throws {
        let request = try XCTUnwrap(FilmPlaybackRequest.parse("Kan du sætte Interstellar på Chromecast?"))
        XCTAssertEqual(request.title, "Interstellar")
        XCTAssertEqual(request.destination, .television)
        XCTAssertEqual(FilmPlaybackRequest.parse("Sæt filmen Alien på")?.title, "Alien")
        XCTAssertNil(FilmPlaybackRequest.parse("Sæt filmen Alien på")?.destination)
        XCTAssertEqual(FilmPlaybackRequest.parse("Afspil Dune på min iPhone")?.destination, .phone)
        XCTAssertEqual(FilmPlaybackRequest.parse("Sæt Amélie på fjernsynet")?.title, "Amélie")
    }
    func testQuestionsAndUnrelatedActionsDoNotStartPlayback() {
        for text in ["Hvem spiller i Alien?", "Sæt en alarm", "Start opgaven", "Afspil musik", "Play music", "Afspil min musik", "Play my playlist",
                     "Hvad handler Interstellar om?", "Sæt den på", "Sæt på", String(repeating: "x", count: 400)] {
            XCTAssertNil(FilmPlaybackRequest.parse(text), text)
        }
    }
    func testSearchCardsPreserveRemakesAndExcludeExternalLinks() throws {
        let site = try XCTUnwrap(URL(string: "https://cinejoy.pk/"))
        let cards: [FilmSearchResult] = [
            .init(title: "Dune", url: "https://cinejoy.pk/movie/1", poster: nil, year: "1984"),
            .init(title: "Dune", url: "https://cinejoy.pk/movie/2", poster: nil, year: "2021"),
            .init(title: "Dune", url: "https://cinejoy.pk/movie/2", poster: nil, year: "2021"),
            .init(title: "Dune", url: "https://other.example/movie/2", poster: nil, year: nil),
            .init(title: "Alien", url: "https://cinejoy.pk/movie/3", poster: nil, year: nil),
            .init(title: "Dune", url: "javascript:alert(1)", poster: nil, year: nil),
            .init(title: "Dune", url: "https://user:pass@cinejoy.pk/movie/4", poster: nil, year: nil)
        ]
        XCTAssertEqual(FilmSearchResult.validated(cards, query: "Dune", site: site).map(\.year), ["1984", "2021"])
    }

    func testTitleAndReleaseYearSurviveThePlaybackCommand() throws {
        let value = try XCTUnwrap(FilmPlaybackRequest.parse("Sæt Dune fra 1984 på TV’et"))
        XCTAssertEqual(value.title, "Dune fra 1984")
        XCTAssertEqual(value.searchQuery.title, "Dune")
        XCTAssertEqual(value.searchQuery.year, "1984")
        XCTAssertEqual(value.destination, .television)
        XCTAssertEqual(FilmTitleQuery("Dune (2021)").year, "2021")
        XCTAssertEqual(FilmTitleQuery("1917").title, "1917")
        XCTAssertNil(FilmTitleQuery("Blade Runner 2049").year)
    }

    func testKnownReleaseYearRanksBeforeUnknownAndExcludesTheWrongRemake() throws {
        let site = try XCTUnwrap(URL(string: "https://cinejoy.pk/"))
        let cards: [FilmSearchResult] = [
            .init(title: "Dune", url: "https://cinejoy.pk/movie/no-year", poster: nil, year: nil),
            .init(title: "Dune", url: "https://cinejoy.pk/movie/remake", poster: nil, year: "2021"),
            .init(title: "Duneland", url: "https://cinejoy.pk/movie/unrelated", poster: nil, year: "1984"),
            .init(title: "Dune (1984)", url: "https://cinejoy.pk/movie/original", poster: "http://images.example/poster.jpg", year: nil)
        ]
        let matches = FilmSearchResult.validated(cards, query: "Dune (1984)", site: site)
        XCTAssertEqual(matches.map(\.url), [cards[3].url, cards[0].url])
        XCTAssertEqual(matches.first?.label, "Dune (1984)")
        XCTAssertNil(matches.first?.poster)
    }

    func testBareYearDoesNotHideTheLiteralNumericTitle() throws {
        let site = try XCTUnwrap(URL(string: "https://cinejoy.pk/"))
        let numericTitle = FilmSearchResult(title: "Wonder Woman 1984", url: "https://cinejoy.pk/movie/1", poster: nil, year: "2020")
        XCTAssertEqual(FilmSearchResult.validated([numericTitle], query: "Wonder Woman 1984", site: site), [numericTitle])
        XCTAssertTrue(FilmSearchResult.validated([numericTitle], query: "Wonder Woman (1984)", site: site).isEmpty)
    }
}
