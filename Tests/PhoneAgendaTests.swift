import XCTest
@testable import SweatCaster

final class PhoneAgendaTests: XCTestCase {
    #if canImport(UIKit)
    func testOneReceiverFollowsTheSamePairedPCBetweenWiFiAndTailscale() throws {
        let home = try LiveAPI(server: Server("192.168.1.20"), token: "fixture-a")
        let away = try LiveAPI(server: Server("100.100.1.20"), token: "fixture-a")
        let another = try LiveAPI(server: Server("192.168.1.20"), token: "fixture-b")
        XCTAssertEqual(home.phoneAgendaPairID, away.phoneAgendaPairID)
        XCTAssertNotEqual(home.queueTargetID, away.queueTargetID)
        XCTAssertNotEqual(home.phoneAgendaPairID, another.phoneAgendaPairID)
    }
    #endif

    private func item(_ kind: String = "reminder", _ start: String? = nil, _ end: String? = nil) -> PhoneAgendaItem {
        PhoneAgendaItem(id: UUID(), kind: kind, title: "Ring til Anna", start: start, end: end,
                        location: "", allowOverlap: false)
    }

    func testAbsoluteTimesAndUndatedReminders() {
        XCTAssertEqual(item().action, .reminder(nil))
        let value = item("event", "2027-01-21T11:00:00Z", "2027-01-21T13:00:00+01:00")
        guard case let .event(from, to) = value.action else { return XCTFail("Expected event") }
        XCTAssertEqual(to.timeIntervalSince(from), 3_600)
        XCTAssertNil(item("event", "2027-01-21T11:00:00Z", "2027-01-21T11:00:00Z").action)
        XCTAssertNil(item("reminder", "invalid").action)
        XCTAssertNil(item("shell").action)
    }

    @MainActor func testInterruptedWriteBecomesReviewWithoutInsertingAgain() async throws {
        let value = item()
        var stored: PhoneAgendaRecord?
        try await PhoneAgendaTransfer.complete(value, claim: { false },
            save: { XCTFail("Ambiguous write must never run twice"); return .matched },
            persist: { stored = $0 }, acknowledge: { XCTAssertEqual(stored, $0) })
        XCTAssertEqual(stored, PhoneAgendaRecord(id: value.id, receipt: .interrupted))
    }

    @MainActor func testReceiptIsOnDiskBeforeNetworkAcknowledgement() async throws {
        struct Disconnected: Error {}
        let value = item()
        var journal: Data?
        do {
            try await PhoneAgendaTransfer.complete(value, claim: { true }, save: { .matched },
                persist: { journal = try? JSONEncoder().encode($0) },
                acknowledge: { _ in throw Disconnected() })
            XCTFail("Delivery simulation must disconnect")
        } catch is Disconnected {}
        let receipt = try JSONDecoder().decode(PhoneAgendaRecord.self, from: XCTUnwrap(journal))
        XCTAssertEqual(receipt, PhoneAgendaRecord(id: value.id, receipt: .matched))
    }
}
