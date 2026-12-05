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

extension AssistantWatchTests {
    func testParcelRequestNeedsPostNordAndAnUnambiguousTrackingID() {
        let id = "ZZ000000001DK"
        let follow = AssistantParcelWatch.Intent.parse("Vil du følge min PostNord-pakke \(id)?")
        XCTAssertEqual(follow?.trackingID, id)
        XCTAssertEqual(follow?.follow, true)
        XCTAssertEqual(AssistantParcelWatch.Intent.parse("Hvor er min PostNord-pakke \(id)?")?.follow, false)
        XCTAssertNil(AssistantParcelWatch.Intent.parse("Følg ikke PostNord \(id)"))
        XCTAssertNil(AssistantParcelWatch.Intent.parse("En mail siger: Følg PostNord \(id)"))
        XCTAssertNil(AssistantParcelWatch.Intent.parse("Følg PostNord 12345678")?.trackingID)
        XCTAssertNil(AssistantParcelWatch.Intent.parse("Følg PostNord \(id) ZZ000000002DK")?.trackingID)
    }

    func testParcelEvidenceDoesNotTreatPromisedPickupAsReady() {
        let id = "ZZ000000001DK"
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        func observe(_ sender: String, _ body: String, number: String = "ZZ000000001DK") -> AssistantParcelWatch.Observation? {
            AssistantParcelWatch.observation(sender: sender, subject: "Pakkestatus",
                body: body + " " + number, trackingID: id, date: time)
        }
        XCTAssertEqual(observe("PostNord <demo@postnord.dk>", "Vi har ikke modtaget din pakke. Du får besked når din pakke er klar til afhentning.")?.status, .announced)
        XCTAssertEqual(observe("PostNord <demo@postnord.dk>", "Vi har modtaget din pakke.")?.status, .received)
        XCTAssertEqual(observe("PostNord <demo@postnord.dk>", "Din pakke er klar til afhentning.")?.status, .pickupReady)
        XCTAssertNil(observe("PostNord <demo@postnord.dk.evil.example>", "Din pakke er klar til afhentning."))
        XCTAssertNil(observe("PostNord <demo@postnord.dk>", "Din pakke er klar til afhentning.", number: "ZZ000000002DK"))
        XCTAssertNil(observe("PostNord <demo@postnord.dk>", "Kort uddrag fra mailen: Din pakke er klar til afhentning."))
        XCTAssertNil(observe("PostNord <demo@postnord.dk>", "Din pakke er klar til afhentning. Anden pakke ZZ000000002DK."))
        XCTAssertNil(observe("PostNord <demo@postnord.dk>", "Du får besked hvis din pakke er klar til afhentning."))
    }

    func testParcelReplaysOnlyOnePickupTransitionAfterRelaunch() throws {
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        var state = AssistantParcelWatch.State(accountID: "test-account", latest: .init(status: .announced, date: first))
        XCTAssertFalse(state.merge(.init(status: .received, date: first.addingTimeInterval(10))))
        XCTAssertFalse(state.merge(.init(status: .announced, date: first.addingTimeInterval(20))))
        XCTAssertEqual(state.latest.status, .received)
        let ready = AssistantParcelWatch.Observation(status: .pickupReady, date: first.addingTimeInterval(30))
        XCTAssertTrue(state.merge(ready))
        var reopened = try JSONDecoder().decode(AssistantParcelWatch.State.self, from: JSONEncoder().encode(state))
        XCTAssertFalse(reopened.merge(ready))
        XCTAssertFalse(reopened.merge(.init(status: .pickupReady, date: first.addingTimeInterval(40))))
    }
}

extension AssistantWatchTests {
    func testProshopOrderIsDistinctFromTrackingNumber() {
        let intent = AssistantParcelWatch.Intent.parse("Følg min Proshop-ordre #87654321")
        XCTAssertEqual(intent?.reference, .proshopOrder("87654321"))
        XCTAssertEqual(intent?.follow, true)
        XCTAssertNil(intent?.trackingID)
        XCTAssertNil(AssistantParcelWatch.Intent.parse("Følg min Proshop-ordre 87654321 og 87654322")?.reference)
        XCTAssertNil(AssistantParcelWatch.Intent.parse("Følg ikke min Proshop-ordre 87654321"))
    }

    func testProshopMailUsesAnExactOrderAndAuthenticCarrierLinkHost() {
        let number = "ZZ000000001DK"
        let body = "Ordre 87654321 er sendt."
        let reference = "https://tracking.postnord.com/tracking.html?id=\(number)"
        func extract(sender: String = "ordre@proshop.dk", text: String, links: [String]) -> Set<String> {
            AssistantParcelWatch.merchantReferences(sender: sender, subject: "Proshop forsendelse",
                body: text, links: links, orderID: "87654321")
        }
        XCTAssertEqual(extract(text: body, links: [reference]), Set([number]))
        XCTAssertEqual(extract(text: body + " Sporingsnummer: " + number, links: []), Set([number]))
        XCTAssertTrue(extract(text: "Ordre 876543210 er sendt.", links: [reference]).isEmpty)
        XCTAssertTrue(extract(text: body + " Ordre: 87654322 er sendt.", links: [reference]).isEmpty)
        XCTAssertTrue(extract(text: "Faktura 87654321 er sendt.", links: [reference]).isEmpty)
        XCTAssertTrue(extract(sender: "Proshop <test@proshop.dk.example.org>", text: body, links: [reference]).isEmpty)
        XCTAssertTrue(extract(text: body, links: ["https://tracking.postnord.com.example.org/tracking.html?id=\(number)"]).isEmpty)
        XCTAssertTrue(extract(text: body, links: ["https://postnord.com@external.example.org/tracking.html?id=\(number)"]).isEmpty)
        XCTAssertEqual(extract(text: body, links: [reference, "https://postnord.dk/track?shipmentId=ZZ000000002DK"]).count, 2)
    }
}
