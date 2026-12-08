import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentSharedDocumentSearchTests: XCTestCase {
    func testMultipleDocumentsKeepPickerIdentityAndLocationsAfterReopening() throws {
        let owner = UUID(), a = UUID(), b = UUID()
        let first = AgentSharedPassage(id: a, name: "Tilbud A.pdf", text: "Levering koster 50 kr.", page: 2, layoutPrefix: "A side 2\n")
        let second = AgentSharedPassage(id: b, name: "Tilbud B.xlsx", text: "Levering koster 50 kr.", location: "Ark 1, celle B2", layoutPrefix: "B celle B2\n")
        let block = first.layoutPrefix! + first.text + "\n\n" + second.layoutPrefix! + second.text
        let context = "Ikke en fil: Levering koster 50 kr.\n\n" + block
        var task = AgentRecord(owner: owner, goal: "Sammenlign levering", model: "test", context: context)
        task.indexSharedPassages([first, second], in: context)
        let request = try AgentSharedDocumentSearch.Request.decode(#"{"query":"levering","limit":900}"#)
        let hits = try AgentSharedDocumentSearch.search(request, in: task) { _, text in
            XCTAssertEqual(text.count, 2)
            return [1, 0, 0, 3, -1]
        }
        XCTAssertEqual(hits.map(\.sourceID), [b, a])
        XCTAssertEqual(hits.map(\.page), [nil, 2])
        XCTAssertEqual(hits.map(\.location), ["Ark 1, celle B2", nil])
        XCTAssertGreaterThan(hits[0].offset, hits[1].offset)
        XCTAssertGreaterThan(hits[1].offset, 40)
        XCTAssertTrue(try AgentSourceAccess.attachment(context, input: "\(hits[1].offset)").contains(first.text))
        let call = AgentCall(tool: AgentSharedDocumentSearch.spec.name, input: "fixture")
        var receipt = AgentReceipt(call: call, output: "fixture", verified: true)
        receipt.sharedDocumentHits = hits
        task.calls = [call]; task.receipts = [receipt]
        let store = try AgentTaskStore()
        try store.save(task)
        task = try store.load(task.id, owner: owner)
        XCTAssertEqual(AgentSharedDocumentSearch.verifiedHits(in: task, taskID: task.id, owner: owner), hits)
        XCTAssertTrue(AgentSharedDocumentSearch.verifiedHits(in: task, taskID: task.id, owner: UUID()).isEmpty)
        task.deletedResults.insert(b)
        XCTAssertEqual(AgentSharedDocumentSearch.verifiedHits(in: task, taskID: task.id, owner: owner).map(\.sourceID), [a])
        task.deletedResults.insert(call.id)
        XCTAssertTrue(AgentSharedDocumentSearch.verifiedHits(in: task, taskID: task.id, owner: owner).isEmpty)
    }

    func testPlainUserTextAndUnchosenMaterialAreNotDocumentSources() throws {
        var task = AgentRecord(owner: UUID(), goal: "Find shipping", model: "test", context: "shipping")
        let request = try AgentSharedDocumentSearch.Request.decode(#"{"query":"shipping"}"#)
        XCTAssertThrowsError(try AgentSharedDocumentSearch.Request.decode(#"{"query":" "}"#))
        task.indexSharedPassages([.init(id: UUID(), name: "not a file", text: "shipping", layoutPrefix: "Absent\n")], in: "shipping")
        XCTAssertTrue(try AgentSharedDocumentSearch.search(request, in: task) { _, _ in
            XCTFail("Unbound inputs must not be sent to a ranker")
            return [0]
        }.isEmpty)
    }
}
