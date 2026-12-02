import XCTest
@testable import SweatCaster

final class WikipediaFilmReferenceTests: XCTestCase {
    func testRuntimeReadsFilmInfoboxOnlyAndConfirmsCreditedReleaseYear() {
        let intro = """
            {{Infobox film
            | name = Coherence
            | starring = {{plainlist|
              * [[Example Actor|Example]]
              | runtime = 24 minutes
              }}
            | released = {{Film date|2013|09|19|Austin}}
            | runtime = {{nowrap|89 minutes}}<ref name="runtime" />
            }}
            A later section mentions a 105-minute screening.
            """
        XCTAssertEqual(WikipediaFilmReference.runtimeMinutes(movie: "Coherence", year: 2013, articleTitle: "Coherence (film)", wikitext: intro), 89)
        XCTAssertNil(WikipediaFilmReference.runtimeMinutes(movie: "Coherence", year: 2014, articleTitle: "Coherence (film)", wikitext: intro))
        XCTAssertNil(WikipediaFilmReference.runtimeMinutes(movie: "Coherence 2", year: 2013, articleTitle: "Coherence (film)", wikitext: intro))
    }

    func testRuntimeRequiresSuppliedYearForDisambiguatedFilm() {
        let source = "{{Infobox film|runtime=116 min}}"
        XCTAssertEqual(WikipediaFilmReference.runtimeMinutes(movie: "Crash", year: 1996, articleTitle: "Crash (1996 film)", wikitext: source), 116)
        XCTAssertNil(WikipediaFilmReference.runtimeMinutes(movie: "Crash", year: nil, articleTitle: "Crash (1996 film)", wikitext: source))
        XCTAssertNil(WikipediaFilmReference.runtimeMinutes(movie: "Crash", year: 2004, articleTitle: "Crash (1996 film)", wikitext: source))
        XCTAssertEqual(WikipediaFilmReference.runtimeMinutes(movie: "Crash (1996)", year: nil, articleTitle: "Crash (1996 film)", wikitext: source), 116)
        XCTAssertNil(WikipediaFilmReference.runtimeMinutes(movie: "Crash (1996)", year: 2004, articleTitle: "Crash (1996 film)", wikitext: source))
    }

    func testRuntimeRejectsCompetingCutLengthsAndRuntimeOutsideInfobox() {
        for source in [
            "{{Infobox film|runtime=89 minutes|runtime=95 minutes}}",
            "{{Infobox film|runtime=89 minutes theatrical, 99 minutes extended}}",
            "{{Infobox film|director=Example Person}}\n| runtime = 89 minutes",
            "{{Infobox television|runtime=89 minutes}}",
            "{{Infobox film|other=89 minutes}}",
            "{{Infobox film|runtime=0 minutes}}"
        ] {
            XCTAssertNil(WikipediaFilmReference.runtimeMinutes(movie: "Coherence", year: nil, articleTitle: "Coherence (film)", wikitext: source), source)
        }
    }

    func testReleaseYearMustBeInFilmCredit() {
        let article = """
            {{Infobox film
            | released = {{Film date|2007|1|10}}
            | runtime = 92 minutes<ref name="runtime">Screening in 2008</ref>
            }}
            The director made another film in 2008.
            """
        XCTAssertEqual(WikipediaFilmReference.runtimeMinutes(movie: "Example", year: 2007, articleTitle: "Example", wikitext: article), 92)
        XCTAssertNil(WikipediaFilmReference.runtimeMinutes(movie: "Example", year: 2008, articleTitle: "Example", wikitext: article))
    }

    func testCastSectionExtractsNamedAndSingleNameActorsWithoutRoles() {
        let source = """
        == Cast ==
        * [[Tom Hardy]] as [[Bane (DC Comics)|Bane]]
        * [[Zendaya]] as a character
        * [[Tom Hardy|Tom Hardy]] (additional credit)
        <ref>[[A different article]]</ref>
        """
        XCTAssertEqual(WikipediaFilmReference.castNames(source), ["Tom Hardy", "Zendaya"])
    }
    func testOrdinaryPlotParagraphDoesNotBecomeCast() {
        XCTAssertTrue(WikipediaFilmReference.castNames("The final scene includes [[Someone Else]].").isEmpty)
    }
    func testFilmographyCanFollowItsSeparateCreditsArticle() {
        XCTAssertEqual(WikipediaFilmReference.filmographyReference("{{Main|Tom Hardy filmography}}"), "Tom Hardy filmography")
        XCTAssertEqual(WikipediaFilmReference.filmographyReference("{{see also|List of awards}}\n{{main | Zendaya filmography }}"), "Zendaya filmography")
    }
    func testOnlyFilmographyArticlesAreFollowed() {
        XCTAssertNil(WikipediaFilmReference.filmographyReference("{{Main|Final scene}}"))
        XCTAssertNil(WikipediaFilmReference.filmographyReference("{{Main|File:Actor filmography}}"))
        XCTAssertNil(WikipediaFilmReference.filmographyReference("{{Main|Actor filmography#Plot}}"))
    }

    func testRuntimeResolvesFilmWhenSearchAlsoReturnsAnotherArticleWithSameName() async throws {
        let runtime = try await WikipediaFilmReference.resolveRuntime(
            movie: "Coherence", year: 2013, titles: ["Coherence (film)", "Coherence", "Emily Baldoni"]
        ) { title in
            let source = title == "Coherence (film)" ? """
            {{Infobox film
            | released = {{Film date|2013|09|19|[[Austin Fantastic Fest]]|2014|6|20|United States}}
            | runtime = 89 minutes<ref name="BOM" />
            }}
            """ : "{{Infobox concept | name = Coherence}}"
            return (title, source)
        }
        XCTAssertEqual(runtime.minutes, 89)
        XCTAssertEqual(runtime.url.lastPathComponent, "Coherence_(film)")
    }

    func testFilmAdvisorFiltersAlreadySuggestedTitlesAndKeepsYearForSearch() {
        let response = """
        ```json
        [
          {"title":"Dune (2021)","year":2021,"reason":"En episk oplevelse"},
          {"title":"  Locke  ","year":"2013","reason":"Intens og tæt på én karakter."},
          {"title":"LOCKE","year":2013,"reason":"Samme film."},
          {"title":"https://example.com","year":2020,"reason":"Link"},
          {"title":"Coherence","year":false,"reason":"En lille film med stor spænding."}
        ]
        ```
        """
        let suggestions = FilmAdvisorSuggestion.decode(response, excluding: ["Dune"])
        XCTAssertEqual(suggestions.map(\.searchTitle), ["Locke (2013)", "Coherence"])
        XCTAssertEqual(FilmAdvisorSuggestion.recentTitles(["Locke (2013)", "locke", " ", "https://example.com"]), ["Locke (2013)"])
    }

    func testFilmAdvisorDistinguishesStrictAndInclusiveTimeLimits() {
        XCTAssertEqual(FilmAdvisorSuggestion.runtimeLimit(in: "Thriller under 100 minutter"), 99)
        XCTAssertEqual(FilmAdvisorSuggestion.runtimeLimit(in: "Højst 100 min."), 100)
        XCTAssertEqual(FilmAdvisorSuggestion.runtimeLimit(in: "At most 95 minutes"), 95)
        XCTAssertNil(FilmAdvisorSuggestion.runtimeLimit(in: "En film fra 1995"))
    }

    func testFilmAdvisorFiltersModelSuggestionsBySourcedRuntime() async {
        let guesses = [
            FilmAdvisorSuggestion(title: "Long", year: 2005, reason: "A thriller"),
            FilmAdvisorSuggestion(title: "Short", year: 2009, reason: "A mystery"),
            FilmAdvisorSuggestion(title: "Unknown", year: nil, reason: "A mystery")
        ]
        let checked = await FilmAdvisorSuggestion.checkedRuntime(guesses, maximum: 99) { title, _ in
            let url = URL(string: "https://en.wikipedia.org/wiki/Example")!
            switch title {
            case "Long": return .init(minutes: 118, url: url)
            case "Short": return .init(minutes: 91, url: url)
            default: throw WikipediaFilmReference.Failure.unavailable
            }
        }
        XCTAssertEqual(checked.map(\.searchTitle), ["Short (2009)"])
        XCTAssertEqual(checked.first?.runtime?.minutes, 91)
    }
}
