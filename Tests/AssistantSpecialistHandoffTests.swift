import XCTest
@testable import SweatCaster

final class AssistantSpecialistHandoffTests: XCTestCase {
    func testModelsRunInSequenceAndShareTheActualObservation() async throws {
        var stages: [String] = []
        let result = try await AssistantSpecialistHandoff.run(observe: {
            stages.append("vision released"); return "A red apple"
        }, compose: { observation in
            XCTAssertEqual(stages, ["vision released"])
            XCTAssertEqual(observation, "A red apple")
            stages.append("chat"); return "Det er et rødt æble."
        })
        XCTAssertEqual(stages, ["vision released", "chat"]); XCTAssertEqual(result, "Det er et rødt æble.")
    }
    func testCompositionFailurePreservesTheRealSpecialistResult() async throws {
        let result = try await AssistantSpecialistHandoff.run(observe: { "Observation" }, compose: { _ in throw URLError(.timedOut) })
        XCTAssertEqual(result, "Observation")
    }
    func testCancellationNeverStartsTheConversationModel() async throws {
        let task = Task {
            try await AssistantSpecialistHandoff.run(observe: {
                withUnsafeCurrentTask { $0?.cancel() }; return "Observation"
            }, compose: { _ in XCTFail("Must not start a second model after cancellation"); return "Wrong" })
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch is CancellationError { }
    }
    func testEvidenceIsBoundedAndQuestionIsPreserved() {
        let question = "Hvad er der på billedet?"
        let output = AssistantSpecialistHandoff.prompt(question: question, observation: String(repeating: "\"🥳", count: 3_000), source: "vision")
        XCTAssertTrue(output.hasPrefix(question)); XCTAssertLessThanOrEqual(output.unicodeScalars.count, 2_000)
        XCTAssertTrue(output.contains("kildedata"))
        let long = String(repeating: "x", count: 1_950)
        XCTAssertEqual(AssistantSpecialistHandoff.prompt(question: long, observation: "yes", source: "vision"), long)
    }
}
