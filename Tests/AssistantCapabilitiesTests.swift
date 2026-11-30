import XCTest
@testable import SweatCaster

final class AssistantCapabilitiesTests: XCTestCase {
    func testEvidenceUsesSpaceWithoutTruncatingQuestion() {
        let question = String(repeating: "æ", count: 900)
        let evidence = AssistantToolEvidence.make([String(repeating: "x", count: 4000)], question: question)
        XCTAssertLessThanOrEqual((question + evidence).unicodeScalars.count, 2000)
        XCTAssertGreaterThan(evidence.count, 1000)
    }
    func testInstalledDoesNotBypassMemoryOrBusy() {
        XCTAssertEqual(AssistantCapabilities.modelState(installed: true, requiredMiB: 7100, headroomMiB: 6057, busy: false), .lowMemory)
        XCTAssertEqual(AssistantCapabilities.modelState(installed: false, requiredMiB: 1, headroomMiB: 6000, busy: true), .missing)
        XCTAssertEqual(AssistantCapabilities.modelState(installed: true, requiredMiB: 4000, headroomMiB: 6000, busy: true), .busy)
    }
    func testStaleAndUnknownAreNotUsable() throws {
        let date = Date(timeIntervalSince1970: 100)
        let snapshot = AssistantCapabilities(measuredAt: date, headroomMiB: 6000, freeDiskMiB: nil, items: [
            .init(id: "pc", name: "PC", location: "PC", state: .ready, detail: ""),
            .init(id: "gmail", name: "Gmail", location: "PC", state: .unknown, detail: "")
        ])
        XCTAssertTrue(snapshot.usable("pc", now: date.addingTimeInterval(59)))
        XCTAssertFalse(snapshot.usable("pc", now: date.addingTimeInterval(60)))
        XCTAssertFalse(snapshot.usable("gmail", now: date))
        XCTAssertFalse(snapshot.usable("pc", now: date.addingTimeInterval(-1)))
        XCTAssertEqual(try JSONDecoder().decode(AssistantCapabilities.self, from: JSONEncoder().encode(snapshot)), snapshot)
    }
}
