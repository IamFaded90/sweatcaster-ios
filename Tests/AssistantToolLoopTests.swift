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
