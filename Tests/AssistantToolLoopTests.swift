import XCTest
@testable import SweatCaster

final class AssistantToolLoopTests: XCTestCase {
    func testACompletedWriteIsNotRepeatedWhenTheModelRequestsItAgain() async throws {
        var writes = 0
        let result = try await AssistantToolLoop.run(first: "save", parse: { $0 == "save" ? ["save"] : nil }, resolve: { _ in
            writes += 1; return "File saved and read back"
        }, followUp: { _, _ in "save" }, display: { $0 })
        XCTAssertEqual(writes, 1); XCTAssertEqual(result, "File saved and read back")
    }
    func testFailurePreservesReceiptsInsteadOfRetryingAnUncertainAction() async throws {
        var calls = 0
        let result = try await AssistantToolLoop.run(first: "calls", parse: { _ in ["save", "network"] }, resolve: { call in
            calls += 1
            if call == "network" { throw URLError(.timedOut) }
            return "Saved locally"
        }, followUp: { _, _ in XCTFail("No retry after uncertainty"); return "" }, display: { $0 })
        XCTAssertEqual(calls, 2); XCTAssertTrue(result.contains("Saved locally")); XCTAssertTrue(result.contains("Ingen automatisk"))
    }
    func testCancellationStopsBeforeToolExecution() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await AssistantToolLoop.run(first: "call", parse: { _ in ["call"] }, resolve: { _ in
                XCTFail("Cancelled tools must not run"); return ""
            }, followUp: { _, _ in "" }, display: { $0 })
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch is CancellationError { }
    }
}

extension AssistantToolLoopTests {
    func testOfflineWorkspaceTaskUsesThreeCallsAndReturnsConfirmedOutput() async throws {
        let list = AssistantToolCatalog.ID.listFiles
        let read = AssistantToolCatalog.ID.readFiles
        let save = AssistantToolCatalog.ID.saveNote
        let original = "Find det vi besluttede i går, og gem et kort notat."
        let offered = Set(AssistantToolCatalog.discover(original, kind: nil, workspace: true,
            actions: [], web: false, automaticWorkspaceReads: true))
        var gate = AssistantToolGate()
        var calls: [AssistantToolCatalog.ID] = []
        let result = try await AssistantToolLoop.run(first: list.rawValue, parse: { raw in
            AssistantToolCatalog.ID(rawValue: raw).map { [$0] }
        }, resolve: { call in
            XCTAssertEqual(gate.admit(call, input: "fixture", offered: offered, original: original), .allowed)
            calls.append(call)
            switch call {
            case list: return "Fundet: To noter"
            case read: return "Læst: Begge noter"
            case save: return "Gemt og genlæst i arbejdsrummet: Agentnote.md"
            default: XCTFail("Unexpected tool"); return nil
            }
        }, followUp: { receipts, final in
            switch receipts.count {
            case 1: return read.rawValue
            case 2: return save.rawValue
            default:
                XCTAssertTrue(final)
                return try XCTUnwrap(receipts.last)
            }
        }, display: { $0 })
        XCTAssertEqual(calls, [list, read, save])
        XCTAssertTrue(result.contains("Gemt og genlæst"))
    }
}

extension AssistantToolLoopTests {
    @MainActor
    func testRealWorkspaceReadAndSaveStaysInThisAgentAndSurvivesReopening() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let workspace = AgentWorkspace(botID: id, root: root)
        let a = try workspace.addFile(name: "Plan", text: "Første kilde")
        let b = try workspace.addFile(name: "Status", text: "Anden kilde")
        let outsider = try AgentWorkspace(botID: UUID(), root: root).addFile(name: "Privat", text: "Anden agent")
        let runtime = AssistantToolRuntime(original: "Saml det vigtigste og gem et notat.",
            context: nil, botID: id, api: nil, automaticWorkspaceReads: true, workspaceRoot: root)
        func call(_ id: AssistantToolCatalog.ID, _ input: Any) throws -> AgentLocalTool.Request {
            let data = try JSONSerialization.data(withJSONObject: ["tool": id.rawValue, "input": input])
            return try XCTUnwrap(AgentLocalTool.requests(String(decoding: data, as: UTF8.self))?.first)
        }
        let listing = try await runtime.execute(call(.listFiles, ""))
        let sources = try await runtime.execute(call(.readFiles, [a.id.uuidString, b.id.uuidString]))
        let text = "Begge kilder er med. " + String(repeating: "Et åbent punkt. ", count: 40) + "Slut."
        let receipt = try await runtime.execute(call(.saveNote, text))
        XCTAssertTrue(listing?.contains(a.id.uuidString) == true)
        XCTAssertTrue(sources?.contains("Første kilde") == true)
        XCTAssertTrue(sources?.contains("Anden kilde") == true)
        XCTAssertEqual(receipt, runtime.verifiedNoteReceipt)
        let reopened = try AgentWorkspace(botID: id, root: root).load().files
        XCTAssertEqual(reopened.map(\.text), [a.text, b.text, text])

        let isolated = AssistantToolRuntime(original: "Opsummér, men gem ikke noget.",
            context: nil, botID: id, api: nil, automaticWorkspaceReads: true, workspaceRoot: root)
        let rejected = try await isolated.execute(call(.readFiles, [a.id.uuidString, outsider.id.uuidString]))
        let blocked = try await isolated.execute(call(.saveNote, "Må ikke gemmes"))
        XCTAssertTrue(rejected?.contains("Ingen kilder læst") == true)
        XCTAssertFalse(rejected?.contains(outsider.text) == true)
        XCTAssertTrue(blocked?.contains("Værktøjet blev ikke kørt") == true)
        XCTAssertNil(isolated.verifiedNoteReceipt)
        XCTAssertEqual(try workspace.load().files, reopened)
    }
}
