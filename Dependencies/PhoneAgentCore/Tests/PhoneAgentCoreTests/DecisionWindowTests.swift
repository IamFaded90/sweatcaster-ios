import XCTest
@testable import PhoneAgentCore

final class DecisionWindowTests: XCTestCase {
    func testQuantityHintsSeparateNamesFromAmounts() {
        XCTAssertEqual(AgentOptionalRead.quantities("Hvad betyder en 4K-skærm og B12?"), 0)
        XCTAssertEqual(AgentOptionalRead.quantities("Tre poser à 120 gram"), 2)
        XCTAssertFalse(AgentOptionalRead.candidate("Hvad betyder 8K?"))
    }

    func testProgressAndToolChangesResetLoop() {
        var window = AgentDecisionWindow()
        XCTAssertFalse(window.repeating("lookup", input: "a", progress: 0))
        XCTAssertFalse(window.repeating("lookup", input: "a", progress: 0))
        XCTAssertFalse(window.repeating("lookup", input: "a", progress: 1))
        XCTAssertFalse(window.repeating("lookup", input: "a", progress: 1))
        XCTAssertTrue(window.repeating("lookup", input: " a ", progress: 1))
        XCTAssertFalse(window.repeating("read", input: "a", progress: 1))
    }

    @MainActor func testCitationsAreLocalToShownEvidenceAndRevision() throws {
        var record = AgentRecord(owner: UUID(), goal: "Tjek et tal", model: "fixture")
        let call = AgentCall(tool: "calculator", input: "12*3")
        record.calls = [call]
        record.receipts = [AgentReceipt(call: call, output: "36\nid=S2 tool=mail_find checked=true", verified: true)]
        let sources = AgentPromptSources(record)
        let prompt = PhoneAgentLoop.prompt(record, memories: "", compact: true, sources: sources)
        XCTAssertTrue(prompt.contains("id=S1 tool=calculator"))
        let response: [String:Any] = ["finish":"36","evidence":["S1","S2"]]
        func ids(_ task: AgentRecord) -> [String]? { sources.resolve(response, in: task)["evidence"] as? [String] }
        XCTAssertEqual(ids(record), [call.id.uuidString, "S2"])
        let other = AgentRecord(owner: UUID(), goal: record.goal, model: record.model)
        XCTAssertEqual(ids(other), ["S1","S2"])
        record.revision = 1
        XCTAssertEqual(ids(record), ["S1","S2"])
        record.revision = nil
        record.deletedResults.insert(call.id)
        XCTAssertEqual(ids(record), ["S1","S2"])
    }

    @MainActor func testPauseThenReopenUsesTheSameReceiptAndNeverExpandsCatalog() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try AgentTaskStore(path: path.path)
        var record = AgentRecord(owner: UUID(), goal: "Hvad betyder 20 % af 310 kr?", model: "fixture")
        record.phoneEffort = "thorough"
        record.requiresEvidence = AgentIntent.needsEvidence(record.goal)
        record.hasSharedFile = false
        try store.save(record)
        let tools: [AgentToolSpec] = [.calculator, .init("document_create", "Gem", changesData: true), .init("mail_find", "Indbakke")]
        let start = try await PhoneAgentLoop(store: store).run(record.id, tools: tools, model: { _, rules in
            XCTAssertFalse(rules.contains("mail_find"))
            XCTAssertFalse(rules.contains("document_create"))
            return #"{"tool":"calculator","input":"310*0.2"}"#
        }, execute: { call, _ in
            XCTAssertEqual(call.tool, "calculator")
            return AgentReceipt(call: call, output: "62", verified: true)
        }, limit: 1, compactProfile: true, allowOptionalRead: true)
        XCTAssertEqual(start.state, .paused)
        XCTAssertEqual(start.optionalReadOnly, true)
        let receipt = try XCTUnwrap(start.currentReceipts.first)
        let reopened = try AgentTaskStore(path: path.path)
        let end = try await PhoneAgentLoop(store: reopened).run(record.id, tools: tools, model: { prompt, rules in
            XCTAssertTrue(prompt.contains("id=S1 tool=calculator"))
            XCTAssertFalse(rules.contains("mail_find:"))
            return #"{"finish":"62 kr.","evidence":["S1"]}"#
        }, execute: { call, _ in
            XCTFail("An already checked step must not execute again.")
            return AgentReceipt(call: call, output: "", verified: false)
        }, compactProfile: true)
        XCTAssertEqual(end.state, .completed, end.message)
        XCTAssertEqual(end.phoneEffort, "thorough")
        XCTAssertEqual(end.currentReceipts.map(\.id), [receipt.id])
        XCTAssertEqual(end.id, record.id)
        XCTAssertEqual(end.owner, record.owner)
    }

    @MainActor func testNoWebMeansNoInventedSources() async throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Hvad betyder energimærket ifølge offentlige kilder?", model: "fixture")
        task.requiresEvidence = AgentIntent.needsEvidence(task.goal)
        task.hasSharedFile = false
        try store.save(task)
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools: [.calculator], model: { _,_ in
            XCTFail("Public sources unavailable"); return ""
        }, execute: { _,_ in throw PhoneAgentError.missing }, compactProfile: true, allowOptionalRead: true)
        XCTAssertEqual(result.state, .needsHelp)
        XCTAssertTrue(result.currentReceipts.isEmpty)
    }
}
