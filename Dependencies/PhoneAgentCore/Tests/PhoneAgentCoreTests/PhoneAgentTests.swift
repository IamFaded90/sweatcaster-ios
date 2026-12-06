import Foundation
import XCTest
@testable import PhoneAgentCore

@MainActor final class PhoneAgentTests: XCTestCase {
    private let owner = UUID()
    private func setup() throws -> (AgentTaskStore, PhoneAgentLoop, AgentRecord) {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: owner, goal: "Beregn og gem en plan", model: "local")
        try store.save(task)
        return (store, PhoneAgentLoop(store: store), task)
    }
    private func finish(_ task: AgentRecord) -> String {
        let ids = task.receipts.filter(\.verified).map { "\"\($0.id)\"" }.joined(separator: ",")
        return "{\"finish\":\"Resultatet er gemt\",\"evidence\":[\(ids)]}"
    }
    func testRealFileWorkflowBeyondThreeSteps() async throws {
        let (store, loop, task) = try setup()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var index = 0
        let done = try await loop.run(task.id, tools: [.init("save", "Save", changesData: true)], model: { _, _ in
            index += 1
            return index <= 5 ? "{\"tool\":\"save\",\"input\":\"\(index)\"}" : self.finish(try store.load(task.id))
        }, execute: { call, _ in
            let file = folder.appendingPathComponent(call.id.uuidString)
            try Data(call.input.utf8).write(to: file)
            let read = try String(contentsOf: file, encoding: .utf8)
            return .init(call: call, output: read, verified: read == call.input, changesData: true)
        })
        XCTAssertEqual(done.state, .completed); XCTAssertTrue(done.resultsChecked)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 5)
        XCTAssertEqual(done.receipts.count, 5)
    }
    func testApprovalBoundToExactCallAndNoWriteBeforeApproval() async throws {
        let (store, loop, task) = try setup()
        let spec = [AgentToolSpec("calendar", "Add", changesData: true, approval: true)]
        var count = 0
        let model: PhoneAgentLoop.Model = { _, _ in
            let value = try store.load(task.id)
            return value.receipts.isEmpty ? "{\"tool\":\"calendar\",\"input\":\"tomorrow\"}" : self.finish(value)
        }
        let execute: PhoneAgentLoop.Execute = { call, _ in count += 1; return .init(call: call, output: "read back", verified: true, changesData: true) }
        let waiting = try await loop.run(task.id, tools: spec, model: model, execute: execute)
        XCTAssertEqual(waiting.state, .awaitingApproval); XCTAssertEqual(count, 0)
        XCTAssertThrowsError(try loop.approve(task.id, callID: UUID()))
        try loop.approve(task.id, callID: XCTUnwrap(waiting.pending).id)
        let done = try await loop.run(task.id, tools: spec, model: model, execute: execute)
        XCTAssertEqual(done.state, .completed); XCTAssertEqual(count, 1)
    }
    func testCrashRecoveryReusesSameOperationID() async throws {
        let (store, loop, original) = try setup()
        var task = original
        let call = AgentCall(tool: "save", input: "kept")
        task.state = .running; task.pending = call; task.executing = true
        try store.save(task); try store.recover()
        XCTAssertEqual(try store.load(task.id).state, .paused)
        var observed: UUID?
        let done = try await loop.run(task.id, tools: [.init("save", "save", changesData: true)], model: { _, _ in self.finish(try store.load(task.id)) }, execute: { request, _ in
            observed = request.id; return .init(call: request, output: "existing file reread", verified: true, changesData: true)
        })
        XCTAssertEqual(observed, call.id); XCTAssertEqual(done.state, .completed)
    }
    func testUnknownExternalWriteIsNeverReplayed() async throws {
        let (store, loop, original) = try setup()
        var task = original; task.pending = .init(tool: "send", input: "mail"); task.executing = true
        try store.save(task)
        var count = 0
        let result = try await loop.run(task.id, tools: [.init("send", "send", changesData: true, replaySafe: false)], model: { _, _ in XCTFail("No inference before recovery"); return "" }, execute: { call, _ in
            count += 1; return .init(call: call, output: "", verified: false, changesData: true)
        })
        XCTAssertEqual(result.state, .needsHelp); XCTAssertEqual(count, 0)
    }
    func testFabricatedEvidenceCannotFinish() async throws {
        let (_, loop, task) = try setup()
        let result = try await loop.run(task.id, tools: [], model: { _, _ in "{\"finish\":\"Done\",\"evidence\":[\"\(UUID())\"]}" }, execute: { _, _ in throw PhoneAgentError.missing }, limit: 3)
        XCTAssertEqual(result.state, .paused); XCTAssertTrue(result.answer.isEmpty)
    }
    func testFailedWriteNotReportedAsDone() async throws {
        let (store, loop, task) = try setup()
        var index = 0
        let result = try await loop.run(task.id, tools: [.init("save", "Save", changesData: true)], model: { _, _ in
            index += 1
            return index == 1 ? "{\"tool\":\"save\",\"input\":\"x\"}" : self.finish(try store.load(task.id))
        }, execute: { call, _ in .init(call: call, output: "file mismatch", verified: false, changesData: true) }, limit: 3)
        XCTAssertNotEqual(result.state, .completed)
    }
    func testInterruptedReadPersistsCheckpoint() async throws {
        let (store, loop, task) = try setup()
        let result = try await loop.run(task.id, tools: [.init("read", "Read")], model: { _, _ in "{\"tool\":\"read\",\"input\":\"x\"}" }, execute: { _, _ in throw CancellationError() })
        XCTAssertEqual(result.state, .paused); XCTAssertEqual(try store.load(task.id).pending?.tool, "read")
    }
    func testGRDBReopenAndDeleteCascadesLogsAndMemory() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let task = AgentRecord(owner: owner, goal: "Husk te", model: "local")
        do {
            let store = try AgentTaskStore(path: url.path)
            try store.save(task, events: [.init("STATE_SNAPSHOT", task: task)])
            try store.remember(.init(id: UUID(), taskID: task.id, text: "Jeg drikker te"))
        }
        let reopened = try AgentTaskStore(path: url.path)
        XCTAssertEqual(try reopened.load(task.id).goal, task.goal)
        XCTAssertEqual(try reopened.memories(query: "drikker").count, 1)
        XCTAssertEqual(try reopened.events(task.id).count, 1)
        try reopened.delete(task.id)
        XCTAssertTrue(try reopened.memories().isEmpty); XCTAssertTrue(try reopened.events(task.id).isEmpty)
        XCTAssertThrowsError(try reopened.load(task.id))
    }
    func testMalformedModelDoesNotRunTools() async throws {
        let (_, loop, task) = try setup()
        let result = try await loop.run(task.id, tools: [], model: { _, _ in "Done!" }, execute: { _, _ in XCTFail(); throw PhoneAgentError.missing })
        XCTAssertEqual(result.state, .paused); XCTAssertTrue(result.receipts.isEmpty)
    }
    func testPlainConversationIsNotLabelledVerified() async throws {
        let (store, loop, original) = try setup()
        var task = original; task.requiresEvidence = false; try store.save(task)
        let result = try await loop.run(task.id, tools: [], model: { _, _ in "{\"finish\":\"Hej\",\"evidence\":[]}" }, execute: { _, _ in throw PhoneAgentError.missing })
        XCTAssertEqual(result.state, .completed); XCTAssertFalse(result.resultsChecked)
    }
    func testAGUIEventOrderingAndJSON() async throws {
        let (store, loop, task) = try setup()
        var count = 0
        _ = try await loop.run(task.id, tools: [.init("read", "read")], model: { _, _ in
            count += 1; return count == 1 ? "{\"tool\":\"read\",\"input\":\"x\"}" : self.finish(try store.load(task.id))
        }, execute: { call, _ in .init(call: call, output: "x", verified: true) })
        let events = try store.events(task.id)
        let types = events.map(\.type).filter { $0 != "STATE_SNAPSHOT" }
        XCTAssertEqual(types, ["RUN_STARTED", "TOOL_CALL_START", "TOOL_CALL_ARGS", "TOOL_CALL_END", "TOOL_CALL_RESULT", "RUN_FINISHED"])
        for event in events { XCTAssertEqual(try JSONDecoder().decode(AgentUIEvent.self, from: JSONEncoder().encode(event)), event) }
    }
    func testCannotDeleteActiveTask() throws {
        let (store, _, original) = try setup()
        var task = original; task.state = .running; try store.save(task)
        XCTAssertThrowsError(try store.delete(task.id))
    }
    func testFollowUpIsConsumedAtomicallyAndOnlyOnce() throws {
        let (store, _, original) = try setup()
        var task = original; task.state = .completed; task.followUp = Date(); task.followUpText = "Tjek planen"
        try store.save(task)
        let child = try XCTUnwrap(store.takeFollowUp(task.id))
        XCTAssertEqual(child.goal, "Tjek planen"); XCTAssertNil(try store.takeFollowUp(task.id))
        XCTAssertEqual(try store.tasks().count, 2)
    }
    func testOnlyCompletedDueFollowUpsStartAutomatically() throws {
        let (store, _, original) = try setup()
        var task = original; task.followUp = Date(timeIntervalSince1970: 100); task.followUpText = "Tjek planen"
        try store.save(task)
        XCTAssertTrue(try store.dueFollowUps(at: Date(timeIntervalSince1970: 200)).isEmpty)
        task.state = .completed; try store.save(task)
        XCTAssertTrue(try store.dueFollowUps(at: Date(timeIntervalSince1970: 50)).isEmpty)
        XCTAssertEqual(try store.dueFollowUps(at: Date(timeIntervalSince1970: 200)).map(\.id), [task.id])
        _ = try store.takeFollowUp(task.id)
        XCTAssertTrue(try store.dueFollowUps(at: Date(timeIntervalSince1970: 200)).isEmpty)
    }
    func testQueryCannotLeakDataFromDocumentsOrToolOutput() {
        XCTAssertTrue(AgentIntent.publicQuery("tog Aalborg Aarhus", original: "Find tog fra Aalborg til Aarhus"))
        XCTAssertFalse(AgentIntent.publicQuery("hemmelig journal123", original: "Find tog fra Aalborg til Aarhus"))
        XCTAssertFalse(AgentIntent.publicQuery("sk-private", original: "Søg efter sk-private"))
        XCTAssertTrue(AgentIntent.needsEvidence("Gem resultatet som dokument"))
        XCTAssertFalse(AgentIntent.needsEvidence("Hej med dig"))
    }
    func testDuplicateWriteAcrossIntermediateReadIsNotRepeated() async throws {
        let (store, loop, task) = try setup()
        var rounds = 0, writes = 0
        let result = try await loop.run(task.id, tools: [.init("write", "write", changesData: true), .init("read", "read")], model: { _, _ in
            rounds += 1
            switch rounds {
            case 1, 3: return "{\"tool\":\"write\",\"input\":\"same\"}"
            case 2: return "{\"tool\":\"read\",\"input\":\"check\"}"
            default: return self.finish(try store.load(task.id))
            }
        }, execute: { call, _ in
            if call.tool == "write" { writes += 1 }
            return .init(call: call, output: "ok", verified: true, changesData: call.tool == "write")
        })
        XCTAssertEqual(writes, 1); XCTAssertEqual(result.state, .completed)
    }
    func testReadFailureCanBeReplannedWithoutConfirmation() async throws {
        let (store, loop, task) = try setup()
        var rounds = 0
        let result = try await loop.run(task.id, tools: [.init("read", "read")], model: { _, _ in
            rounds += 1
            return rounds <= 2 ? "{\"tool\":\"read\",\"input\":\"\(rounds)\"}" : self.finish(try store.load(task.id))
        }, execute: { call, _ in
            if call.input == "1" { throw PhoneAgentError.missing }
            return .init(call: call, output: "found", verified: true)
        })
        XCTAssertEqual(result.state, .completed); XCTAssertEqual(result.receipts.count, 2)
    }
    func testActionRequestCannotFinishWithoutEvidence() async throws {
        let (_, loop, task) = try setup()
        let result = try await loop.run(task.id, tools: [], model: { _, _ in "{\"finish\":\"Jeg har gemt filen\",\"evidence\":[]}" }, execute: { _, _ in throw PhoneAgentError.missing }, limit: 2)
        XCTAssertNotEqual(result.state, .completed)
    }
    func testBadArgumentsAreCorrectedBeforeEffects() async throws {
        let (store, loop, task) = try setup()
        var rounds = 0, calls = 0
        let result = try await loop.run(task.id, tools: [.init("write", "write", changesData: true)], model: { _, _ in
            rounds += 1
            return rounds <= 2 ? "{\"tool\":\"write\",\"input\":\"\(rounds)\"}" : self.finish(try store.load(task.id))
        }, execute: { call, _ in calls += 1; return .init(call: call, output: "ok", verified: true, changesData: true) }, validate: { call, _ in
            if call.input == "1" { throw PhoneAgentError.invalid("bad arguments") }
        })
        XCTAssertEqual(calls, 1); XCTAssertEqual(result.state, .completed)
    }
    func testPromptBudgetKeepsWholeGoalAndReceiptIdentifiers() {
        var task = AgentRecord(owner: owner, goal: String(repeating: "a", count: 4_000), model: "local", context: String(repeating: "x", count: 20_000))
        task.clarifications = [String(repeating: "b", count: 800)]
        task.exchanges = [String(repeating: "z", count: 24_000)]
        task.receipts = (0..<10).map { _ in .init(call: .init(tool: "read", input: "x"), output: String(repeating: "c", count: 12_000), verified: true) }
        let text = PhoneAgentLoop.prompt(task, memories: String(repeating: "y", count: 5_000))
        XCTAssertLessThanOrEqual(text.unicodeScalars.count, 9_500)
        XCTAssertTrue(text.contains(task.goal))
        for correction in task.clarifications { XCTAssertTrue(text.contains(correction)) }
        for result in task.receipts { XCTAssertTrue(text.contains(result.id.uuidString)) }
    }
}
