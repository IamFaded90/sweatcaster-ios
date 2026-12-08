import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentAnswerDiffTests: XCTestCase {
    func testKeepsOnlyChangedLinesAndGivesStableLineNumbers() throws {
        let diff = AgentAnswerDiff.build("Maja\n14.30\nport J2\n", "Maja\n16.30\nport J2\n")
        guard case .changes(let rows) = diff else { return XCTFail("Expected changed rows") }
        XCTAssertEqual(rows.map(\.kind), [.removed, .added])
        XCTAssertEqual(rows.map(\.number), [2, 2])
        XCTAssertEqual(rows.map(\.text), ["14.30", "16.30"])
        XCTAssertEqual(Set(rows.map(\.id)).count, 2)
    }

    func testDetectsCRLFAndUnicodeNormalizationWithoutRewritingText() {
        let before = "Café\r\n"
        let after = "Cafe\u{0301}\n"
        XCTAssertEqual(AgentAnswerDiff.build(before, before), .unchanged)
        guard case .changes(let rows) = AgentAnswerDiff.build(before, after) else { return XCTFail("Expected byte-exact change") }
        XCTAssertEqual(rows.map(\.ending), ["CRLF", "LF"])
        XCTAssertNotEqual(rows.first.map { Array($0.text.utf8) }, rows.last.map { Array($0.text.utf8) })
        XCTAssertNotEqual(AgentAnswerDiff.build("a\n", "a"), .unchanged)
    }

    func testLargeInputsDoNotPretendToHaveACompleteDiff() {
        let many = String(repeating: "a\n", count: 513)
        XCTAssertEqual(AgentAnswerDiff.build(many, "a"), .tooLarge)
        XCTAssertEqual(AgentAnswerDiff.build(String(repeating: "æ", count: 32_001), "a"), .tooLarge)
        XCTAssertEqual(AgentAnswerDiff.build(String(repeating: "a\n", count: 450),
                                              String(repeating: "b\n", count: 450)), .tooLarge)
    }

    func testRetainsOwnerAndPreviousDocumentIdentityAcrossRevisions() throws {
        let owner = UUID(), previous = UUID(), current = UUID()
        var task = AgentRecord(owner: owner, goal: "Ret min tekst", model: "test")
        task.state = .completed
        task.answer = "Før"
        task.deliveredDocumentID = previous
        task = try AgentContinuation.revised(task, owner: owner, message: "Gør den kortere")
        XCTAssertNil(task.answerDiffInput(taskID: task.id, owner: owner))
        task.state = .completed
        task.answer = "Efter"
        task.deliveredDocumentID = current
        XCTAssertNotNil(task.answerDiffInput(taskID: task.id, owner: owner))
        XCTAssertNil(task.answerDiffInput(taskID: task.id, owner: UUID()))
        XCTAssertNil(task.answerDiffInput(taskID: UUID(), owner: owner))
        task.deletedResults = [previous]
        XCTAssertNil(task.answerDiffInput(taskID: task.id, owner: owner))
        task.deletedResults = [current]
        XCTAssertNil(task.answerDiffInput(taskID: task.id, owner: owner))
    }
}
