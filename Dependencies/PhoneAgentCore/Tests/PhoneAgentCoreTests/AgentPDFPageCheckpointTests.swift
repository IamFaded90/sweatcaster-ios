import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentPDFPageCheckpointTests: XCTestCase {
    func testResumesAtLastSavedPageAndRetainsOCRBudget() throws {
        enum Interrupted: Error { case stop }
        let source = UUID()
        var saved: Data?
        var checkpoint = AgentPDFPageCheckpoint.restore(nil, sourceID: source, fingerprint: "pdf-a", pageCount: 6)
        var firstRead: [Int] = []
        XCTAssertThrowsError(try checkpoint.process(read: { page, _ in
            firstRead.append(page)
            if page == 3 { throw Interrupted.stop }
            return .text("Side \(page)", attemptedOCR: true)
        }, persist: { saved = try $0.serialized() }))
        XCTAssertEqual(firstRead, [1, 2, 3])
        var reopened = AgentPDFPageCheckpoint.restore(saved, sourceID: source, fingerprint: "pdf-a", pageCount: 6)
        var resumed: [Int] = []
        try reopened.process(read: { page, mayOCR in
            resumed.append(page)
            if page == 3 { XCTAssertTrue(mayOCR); return .text("Side tre", attemptedOCR: true) }
            XCTAssertFalse(mayOCR)
            return .unavailable
        }, persist: { saved = try $0.serialized() })
        XCTAssertEqual(resumed, [3, 4, 5, 6])
        XCTAssertEqual(reopened.pages.prefix(3).map(\.text), ["Side 1", "Side 2", "Side tre"])
        XCTAssertTrue(reopened.truncated)
        XCTAssertTrue(AgentPDFPageCheckpoint.restore(saved, sourceID: source, fingerprint: "other-pdf", pageCount: 6).pages.isEmpty)
        XCTAssertTrue(AgentPDFPageCheckpoint.restore(saved, sourceID: UUID(), fingerprint: "pdf-a", pageCount: 6).pages.isEmpty)
    }

    func testSaveFailureNeverAdvancesAndLimitsStayInPlace() throws {
        let source = UUID()
        var checkpoint = AgentPDFPageCheckpoint.restore(nil, sourceID: source, fingerprint: "long", pageCount: 90)
        XCTAssertThrowsError(try checkpoint.process(read: { _, _ in .text("Text", attemptedOCR: false) },
                                                    persist: { _ in throw CocoaError(.fileWriteUnknown) }))
        XCTAssertTrue(checkpoint.pages.isEmpty)
        var written = 0
        try checkpoint.process(read: { _, _ in .text(String(repeating: "ø", count: 25_000), attemptedOCR: false) },
                               persist: { _ in written += 1 })
        XCTAssertEqual(written, 1)
        XCTAssertEqual(checkpoint.pages.first?.text.count, 24_000)
        XCTAssertTrue(checkpoint.truncated)
    }
}
