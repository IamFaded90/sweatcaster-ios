import XCTest
@testable import SweatCaster

final class AssistantVisualReportTests: XCTestCase {
    func testReviewRequiresConcreteEvidenceAndKnownOutcomes() throws {
        let report = try AssistantVisualReport.decode(#"{"findings":[{"requirement":"Blå baggrund","outcome":"missed","evidence":"Baggrunden i Efter er grøn"}]}"#)
        XCTAssertEqual(report.findings.first?.outcome, .missed)
        XCTAssertTrue(report.receipt(model: "Vision", scope: "Tre prøver").contains("Mulig mangel"))
        for text in [
            #"{"findings":[]}"#,
            #"{"findings":[{"requirement":"x","outcome":"met","evidence":""}]}"#,
            #"{"findings":[{"requirement":"x","outcome":"perfect","evidence":"yes"}]}"#
        ] { XCTAssertThrowsError(try AssistantVisualReport.decode(text)) }
    }
    func testUncertaintyRemainsVisibleWithoutAutomaticRerender() throws {
        let report = try AssistantVisualReport.decode(#"{"findings":[{"requirement":"Langsom bevægelse","outcome":"uncertain","evidence":"Tre stillbilleder viser ikke hastigheden"}]}"#)
        let receipt = report.receipt(model: "Vision", scope: "Stikprøver")
        XCTAssertTrue(receipt.contains("Usikkert")); XCTAssertTrue(receipt.contains("intet er automatisk"))
    }

    func testVideoChecksRemainSeparateAndUseMeasuredTimes() throws {
        let report = try VideoVisualReport.decode(videoReply, sampleTimes: [1: 0.53, 2: 1.27, 3: 2.92], hasPrompt: true)
        XCTAssertEqual(report.findings.map(\.area), [.noise, .prompt, .continuity])
        XCTAssertEqual(report.findings.map(\.outcome), [.issue, .issue, .clear])
        XCTAssertEqual(report.findings.map(\.times), [[0.53], [1.27], [0.53, 2.92]])
        XCTAssertEqual(report.revisedPrompt(from: "Et blåt motiv."), "Et blåt motiv.\nHold motivet midt i billedet.")
        XCTAssertNil(report.revisedPrompt(from: "Hold motivet midt i billedet."))
        XCTAssertNil(report.revisedPrompt(from: String(repeating: "a", count: 990)))
    }

    func testVideoReviewWithoutSavedPromptDoesNotInventComparison() throws {
        let report = try VideoVisualReport.decode(videoReply, sampleTimes: [1: 0.53, 2: 1.27, 3: 2.92], hasPrompt: false)
        XCTAssertEqual(report.findings[1].outcome, .uncertain)
        XCTAssertTrue(report.findings[1].times.isEmpty)
        XCTAssertNil(report.correction)
    }

    func testVideoReviewRejectsUnsupportedConclusionsPerCategory() throws {
        let report = try VideoVisualReport.decode(videoReply, sampleTimes: [1: 0.53, 3: 0.53], hasPrompt: true)
        XCTAssertEqual(report.findings.map(\.outcome), [.issue, .uncertain, .uncertain])
        XCTAssertTrue(report.findings[1].times.isEmpty)
        XCTAssertTrue(report.findings[2].times.isEmpty)
        XCTAssertNil(report.correction)
        XCTAssertThrowsError(try VideoVisualReport.decode(videoReply, sampleTimes: [1: .infinity], hasPrompt: true))
        XCTAssertThrowsError(try VideoVisualReport.decode("Alt ser fint ud", sampleTimes: [1: 0.53], hasPrompt: true))
    }

    private let videoReply = """
    {"noise":{"state":"issue","frames":[1],"note":"Synlige blokke i baggrunden"},
     "prompt":{"state":"issue","frames":[2],"note":"Motivet ses helt i kanten"},
     "continuity":{"state":"clear","frames":[3,1,1],"note":"Samme motiv i begge billeder"},
     "fix":"Hold motivet midt i billedet."}
    """
}
