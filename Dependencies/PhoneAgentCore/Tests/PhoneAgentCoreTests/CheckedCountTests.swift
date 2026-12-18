import Foundation
import XCTest
@testable import PhoneAgentCore

final class CheckedCountTests: XCTestCase {
    private func sample(_ expressions: [String]) throws -> AgentRecord {
        var task = AgentRecord(owner: UUID(), goal: "Jeg køber 8 poser med 12 bolde i hver og mister 4. Hvor mange er der nu?", model: "phone")
        for expression in expressions {
            let call = AgentCall(tool: "calculator", input: expression)
            task.calls.append(call)
            let total = try XCTUnwrap(AgentCalculator.calculate(expression))
            task.receipts.append(.init(call:call, output:String(total), verified:true))
        }
        return task
    }

    func testOneVerifiedExpressionRepairsOnlyTheCount() throws {
        let task = try sample(["8*12-4"])
        let proof = Set(task.receipts.map(\.id))
        XCTAssertEqual(AgentResultReview.checkedCount("Der er 88 bolde tilbage.",task:task,evidence:proof), .corrected("Der er 92 bolde tilbage."))
        for text in ["Der er 92 bolde tilbage.", "Ca. 88 bolde.", "8 poser, 88 bolde", "Der er 12 kasser.", "88,15", "88-92 bolde"] {
            XCTAssertEqual(AgentResultReview.checkedCount(text,task:task,evidence:proof), .unchanged, text)
        }
    }

    func testNeverSubstituteIntermediateOrAmbiguousCalculation() throws {
        for expressions in [["8*12"], ["8*12", "96-4"], ["8*12-4", "8*12"]] {
            let task = try sample(expressions)
            XCTAssertEqual(AgentResultReview.checkedCount("Der er 88 bolde tilbage.", task:task, evidence:Set(task.receipts.map(\.id))), .needsProof)
        }
        var task = try sample(["8*12-4"])
        let proof = Set(task.receipts.map(\.id))
        task.deletedResults.formUnion(proof)
        XCTAssertEqual(AgentResultReview.checkedCount("88",task:task,evidence:proof), .unchanged)
    }
}
