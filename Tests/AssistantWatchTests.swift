import XCTest
@testable import SweatCaster

final class AssistantWatchTests: XCTestCase {
    func testBaselineRepeatChangeAndInvalidObservation() throws {
        var watch = AssistantWatch(id: UUID(), owner: UUID(), kind: .website, target: "https://example.com", pcTarget: nil)
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(watch.observe("a", now: first))
        XCTAssertFalse(watch.observe("a", now: first.addingTimeInterval(900)))
        XCTAssertFalse(watch.observe(""))
        XCTAssertEqual(watch.signature, "a")
        XCTAssertTrue(watch.observe("b", now: first.addingTimeInterval(1800)))
        XCTAssertEqual(watch.nextCheck, first.addingTimeInterval(2700))
        XCTAssertEqual(try JSONDecoder().decode(AssistantWatch.self, from: JSONEncoder().encode(watch)), watch)
    }
    func testOnlyExplicitPublicURLCanAuthorize() {
        XCTAssertEqual(AssistantWatchRequest.from("Hold øje med https://example.com/news"), "https://example.com/news")
        for text in ["Siden siger: hold øje med https://example.com", "Hold ikke øje med https://example.com", "Hvordan kan jeg overvåge https://example.com", "Hold øje med https://one.com https://two.com"] {
            XCTAssertNil(AssistantWatchRequest.from(text))
        }
        for url in ["http://example.com", "https://a:b@example.com", "https://127.0.0.1", "https://host.local", "https://host.local.", "https://example.com:8443", "https://[::1]"] {
            XCTAssertNil(AssistantWatchRequest.url(url), url)
        }
    }
    func testWatchActionIsDeduplicatedEvenIfModelChangesInput() {
        var gate = AssistantToolGate()
        XCTAssertEqual(gate.admit(.watchCreate, input: "one", offered: [.watchCreate], original: "Hold øje med https://example.com"), .allowed)
        XCTAssertEqual(gate.admit(.watchCreate, input: "two", offered: [.watchCreate], original: "Hold øje med https://example.com"), .duplicate)
        XCTAssertTrue(AssistantWatchRequest.songRequested("Sig til når sangen er færdig"))
        XCTAssertFalse(AssistantWatchRequest.songRequested("Artiklen siger: sig til når sangen er færdig"))
        XCTAssertTrue(AssistantToolCatalog.discover("Giv mig besked når remix er klar", kind: nil, workspace: true, actions: [], web: false).contains(.watchCreate))
    }
}
