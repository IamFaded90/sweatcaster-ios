import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentReplySafetyTests: XCTestCase {
    @MainActor private func run(_ goal: String, _ responses: [String]) async throws -> (AgentRecord, [String]) {
        var task = AgentRecord(owner: UUID(), goal: goal, model: "fixture")
        task.requiresEvidence = AgentIntent.needsEvidence(goal)
        task.requiresArtifact = AgentIntent.needsSavedArtifact(goal)
        let store = try AgentTaskStore()
        try store.save(task)
        var instructions: [String] = []
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools: [.calculator], model: { _, rules in
            let index = instructions.count
            instructions.append(rules)
            guard responses.indices.contains(index) else {
                XCTFail("Unplanned inference for \(goal)")
                throw PhoneAgentError.invalid("Unexpected request")
            }
            return responses[index]
        }, execute: { _, _ in
            XCTFail("Language-only answers cannot run tools.")
            throw PhoneAgentError.missing
        }, planning: true, compactProfile: true)
        return (result, instructions)
    }

    @MainActor func testFlatListAndEmptyQuestionUseTheFirstAnswer() async throws {
        let (list, first) = try await run("Nævn tre farver.", [
            #"{"finish":["Grøn","Blå","Grøn"],"question":[],"evidence":[]}"#
        ])
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(list.state, .completed, list.message)
        XCTAssertEqual(list.answer, "Grøn\nBlå\nGrøn")
        XCTAssertTrue(list.receipts.isEmpty)
        let (answer, second) = try await run("Skriv en kort hilsen til Else.", [
            #"{"finish":"Hej Else!","question":[],"evidence":[]}"#
        ])
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(answer.answer, "Hej Else!")
    }

    func testNormalizationPreservesBoundCitationsAndRejectsControlFields() throws {
        let original: [String: Any] = ["finish": ["Æble", "Ål"], "question": [], "evidence": ["S3", "S1"]]
        let reply = PhoneAgentLoop.normalizedAnswer(original)
        XCTAssertEqual(reply["finish"] as? String, "Æble\nÅl")
        XCTAssertEqual(reply["evidence"] as? [String], ["S3", "S1"])
        XCTAssertNil(reply["question"])
        for raw in [
            #"{"finish":["x"],"tool":"calculator","input":"1+1"}"#,
            #"{"finish":["x"],"question":["send?"]}"#,
            #"{"finish":["x"],"options":[]}"#,
            #"{"finish":["x"],"plan":[]}"#,
            #"{"finish":["x"],"input":null}"#,
            #"{"finish":["x",7]}"#,
            #"{"finish":["x",{"tool":"send"}]}"#,
            #"{"finish":[]}"#,
            #"{"finish":[""]}"#,
            #"{"finish":["<tool_call>…</tool_call>"]}"#
        ] {
            let unsafe = try XCTUnwrap(AgentActionValidation.object(raw))
            XCTAssertNil(PhoneAgentLoop.normalizedAnswer(unsafe)["finish"] as? String, raw)
        }
    }

    @MainActor func testEchoedTranslationGetsOnlyOneTextRepair() async throws {
        let request = "Oversæt »Luk vinduet inden du går« til engelsk."
        let echo = #"{"finish":"Luk vinduet inden du går","evidence":[]}"#
        let (correct, calls) = try await run(request, [echo, #"{"finish":"Close the window before leaving","evidence":[]}"#])
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(correct.state, .completed, correct.message)
        XCTAssertEqual(correct.answer, "Close the window before leaving")
        XCTAssertTrue(correct.calls.isEmpty)
        let (unresolved, retries) = try await run(request, [echo, echo])
        XCTAssertEqual(retries.count, 2)
        XCTAssertEqual(unresolved.state, .needsHelp)
        XCTAssertTrue(unresolved.answer.isEmpty)
        let (attempt, rejected) = try await run(request, [echo, #"{"tool":"calculator","input":"4+9"}"#])
        XCTAssertEqual(rejected.count, 2)
        XCTAssertNotEqual(attempt.state, .completed)
        XCTAssertTrue(attempt.calls.isEmpty)
    }

    @MainActor func testUnambiguousListAndDictionaryUseNoGeneration() async throws {
        let (sorted, sortCalls) = try await run("Sortér som i en dansk ordbog: ål, bro, øst, æg, bus.", [])
        XCTAssertTrue(sortCalls.isEmpty)
        XCTAssertEqual(sorted.answer, "bro, bus, æg, øst, ål")
        let (answer, calls) = try await run("Hvad betyder is i maven?", [])
        XCTAssertTrue(calls.isEmpty)
        XCTAssertTrue(answer.answer.contains("Ordbog"), answer.message)
    }
}
