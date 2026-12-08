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

    func testPickerCheckpointRetainsItsOCRPolicyAndExactTextLimit() throws {
        let owner = UUID(), fingerprint = "selected-pdf"
        var data: Data?
        var checkpoint = AgentPDFPageCheckpoint.restore(nil, sourceID: owner, fingerprint: fingerprint,
                                                        pageCount: 6, ocrPageLimit: 30)
        enum Interrupt: Error { case now }
        XCTAssertThrowsError(try checkpoint.process(continueAtTextLimit: true, read: { page, mayOCR in
            XCTAssertTrue(mayOCR)
            if page == 5 { throw Interrupt.now }
            return .text(String(repeating: "x", count: 6_000), attemptedOCR: true)
        }, persist: { data = try $0.serialized() }))
        XCTAssertTrue(AgentPDFPageCheckpoint.restore(data, sourceID: owner, fingerprint: fingerprint, pageCount: 6).pages.isEmpty)
        XCTAssertTrue(AgentPDFPageCheckpoint.restore(data, sourceID: UUID(), fingerprint: fingerprint,
                                                     pageCount: 6, ocrPageLimit: 30).pages.isEmpty)
        var reopened = AgentPDFPageCheckpoint.restore(data, sourceID: owner, fingerprint: fingerprint,
                                                      pageCount: 6, ocrPageLimit: 30)
        var read: [Int] = []
        try reopened.process(continueAtTextLimit: true, read: { page, mayOCR in
            XCTAssertTrue(mayOCR)
            read.append(page)
            return .text("", attemptedOCR: true)
        }, persist: { _ in })
        XCTAssertEqual(read, [5, 6])
        XCTAssertEqual(reopened.pages.map(\.number), [1, 2, 3, 4, 5, 6])
    }

    func testCoverageSeparatesUnreadPagesFromPartialTextAndPageLimit() throws {
        let id = UUID()
        var bounded = AgentPDFPageCheckpoint.restore(nil, sourceID: id, fingerprint: "coverage", pageCount: 34)
        try bounded.process(read: { number, _ in
            if (2...4).contains(number) { return .unavailable }
            return .text("Side \(number)", attemptedOCR: false)
        }, persist: { _ in })
        XCTAssertEqual(bounded.coverageNotice, "Ingen læsbar tekst fra side: 2–4, 31–34.")
        var truncated = AgentPDFPageCheckpoint.restore(nil, sourceID: id, fingerprint: "partial", pageCount: 3)
        try truncated.process(read: { _, _ in .text(String(repeating: "x", count: 25_001), attemptedOCR: false) },
                              persist: { _ in })
        XCTAssertEqual(truncated.coverageNotice, "Ingen læsbar tekst fra side: 2–3. Kun delvist læst: side 1.")
        var complete = AgentPDFPageCheckpoint.restore(nil, sourceID: id, fingerprint: "complete", pageCount: 1)
        try complete.process(read: { _, _ in .text("Hele siden", attemptedOCR: false) }, persist: { _ in })
        XCTAssertNil(complete.coverageNotice)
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
