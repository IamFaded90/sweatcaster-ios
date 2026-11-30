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
}
