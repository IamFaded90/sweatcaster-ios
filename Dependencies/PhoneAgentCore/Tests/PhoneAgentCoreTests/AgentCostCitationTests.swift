import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentCostCitationTests: XCTestCase {
    func testStrictLabelsDoNotTrustNamesOrBareNumbers() {
        XCTAssertEqual(AgentCitationLinker.labels(in: "S1, S2"), [1, 2])
        for raw in ["1", "S01", "S1: Aster", "S1,", "S0", "S1000", "S1, ukendt", ""] {
            XCTAssertNil(AgentCitationLinker.labels(in: raw), raw)
        }
    }

    func testIdenticalShippingStillUsesTheRightSourcePerVersionAfterReopen() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = try AgentTaskStore(path: path)
        let owner = UUID(), aster = UUID(), ceder = UUID()
        var task = AgentRecord(owner: owner, goal: "Sammenlign de to tilbud og find laveste leverede pris", model: "test")
        for (id, name, amount) in [(aster, "Aster", 830), (ceder, "Ceder", 900)] {
            let call = AgentCall(tool: "workspace_read", input: id.uuidString)
            task.calls.append(call)
            task.receipts.append(.init(call: call, output: "Fil \(id) · \(name).txt\nPris \(amount) kr. Fragt oplyses senere.", verified: true))
        }
        task.clarifications = ["Fragten for Aster er 25 kr.", "Fragten for Ceder er 25 kr."]
        func complete(_ task: inout AgentRecord) throws {
            task.state = .completed
            task.answer = try XCTUnwrap(AgentCostEvidence.comparison(in: task)?.summary)
            task.recordVerifiedCostCitations()
        }
        try complete(&task)
        try store.save(task)
        task = try store.revise(task.id, owner: owner, message: "Fragten for Aster er 240 kr.")
        try complete(&task)
        try store.save(task)
        let reopen = try AgentTaskStore(path: path)
        var loaded = try reopen.load(task.id, owner: owner)
        let versions = loaded.visibleCostCitations(taskID: task.id, owner: owner)
        XCTAssertEqual(versions.map(\.id), [1, 0])
        let first = try XCTUnwrap(versions.first)
        let original = try XCTUnwrap(versions.last)
        XCTAssertEqual(first.rows.map(\.token), ["S1", "S2"])
        XCTAssertEqual(first.rows.map { $0.source?.title }, ["Aster.txt", "Ceder.txt"])
        XCTAssertEqual(first.rows.map(\.correction), ["Fragten for Aster er 240 kr.", "Fragten for Ceder er 25 kr."])
        XCTAssertEqual(original.rows.map(\.correction), ["Fragten for Aster er 25 kr.", "Fragten for Ceder er 25 kr."])
        XCTAssertTrue(loaded.visibleCostCitations(taskID: UUID(), owner: owner).isEmpty)
        XCTAssertTrue(loaded.visibleCostCitations(taskID: task.id, owner: UUID()).isEmpty)
        try reopen.reconcileWorkspaceResults(owner: owner, existingFileIDs: [ceder])
        loaded = try reopen.load(task.id, owner: owner)
        XCTAssertNil(loaded.visibleCostCitations(taskID: task.id, owner: owner).first?.rows.first?.source)
        XCTAssertEqual(loaded.visibleCostCitations(taskID: task.id, owner: owner).first?.rows.last?.source?.title, "Ceder.txt")
        loaded.deletedResults.insert(try XCTUnwrap(loaded.receipts.last?.id))
        XCTAssertNil(loaded.visibleCostCitations(taskID: task.id, owner: owner).first?.rows.last?.source)
    }

    @MainActor func testCompletedLoopRecordsCostSourcesWithoutExtraCalls() async throws {
        let store = try AgentTaskStore()
        let owner = UUID()
        var task = AgentRecord(owner: owner, goal: "Sammenlign de to tilbud og find laveste leverede pris", model: "test")
        for (name, amount) in [("Aster", 830), ("Ceder", 900)] {
            let fileID = UUID(), call = AgentCall(tool: "workspace_read", input: fileID.uuidString)
            task.calls.append(call)
            task.receipts.append(.init(call: call, output: "Fil \(fileID) · \(name).txt\nPris \(amount) kr. Gratis fragt.", verified: true))
        }
        let answer = try XCTUnwrap(AgentCostEvidence.comparison(in: task)?.summary)
        try store.save(task)
        let raw = try JSONSerialization.data(withJSONObject: ["finish": answer, "evidence": task.receipts.map { $0.id.uuidString }])
        let done = try await PhoneAgentLoop(store: store).run(task.id, tools: [], model: { _, _ in
            String(decoding: raw, as: UTF8.self)
        }, execute: { _, _ in
            XCTFail("No new tool call is required for citations")
            throw PhoneAgentError.missing
        }, useMemory: false)
        XCTAssertEqual(done.state, .completed)
        XCTAssertEqual(try store.load(task.id, owner: owner).visibleCostCitations(taskID: task.id, owner: owner)
            .first?.rows.compactMap { $0.source?.title }, ["Aster.txt", "Ceder.txt"])
    }

    func testSharedFileSourceMustStillHaveAVerifiedRead() throws {
        let owner = UUID(), first = UUID(), second = UUID()
        let x = "Pris 830 kr. Gratis fragt."
        let y = "Pris 900 kr. Gratis fragt."
        let context = "\(x)\n\(y)"
        var task = AgentRecord(owner: owner, goal: "Sammenlign mine tilbud", model: "test", context: context)
        task.indexSharedPassages([.init(id: first, name: "Aster.txt", text: x),
                                  .init(id: second, name: "Ceder.txt", text: y)], in: context)
        let call = AgentCall(tool: "source_read", input: "0")
        task.calls = [call]
        task.receipts = [.init(call: call, output: try AgentSourceAccess.attachment(context, input: "0"), verified: true)]
        task.state = .completed
        task.answer = try XCTUnwrap(AgentCostEvidence.comparison(in: task)?.summary)
        task.recordVerifiedCostCitations()
        XCTAssertEqual(task.visibleCostCitations(taskID: task.id, owner: owner).first?.rows.map { $0.source?.title }, ["Aster.txt", "Ceder.txt"])
        task.deletedResults.insert(call.id)
        XCTAssertEqual(task.visibleCostCitations(taskID: task.id, owner: owner).first?.rows.compactMap(\.source).count, 0)
    }
}
