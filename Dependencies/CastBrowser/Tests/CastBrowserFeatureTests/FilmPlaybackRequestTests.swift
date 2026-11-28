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
}
