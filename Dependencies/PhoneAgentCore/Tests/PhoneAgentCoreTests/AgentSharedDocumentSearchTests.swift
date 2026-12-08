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

    func testResumedSelectedPDFsKeepDistinctPageCitations() throws {
        enum Interrupted: Error { case stop }
        let owner = UUID(), a = UUID(), b = UUID(), unselected = UUID()
        let phrase = "Levering koster 50 kr."
        func extract(_ source: UUID, name: String, matchingPage: Int, interrupt: Bool) throws -> [AgentSharedPassage] {
            var data: Data?
            let fingerprint = source.uuidString
            var checkpoint = AgentPDFPageCheckpoint.restore(nil, sourceID: source, fingerprint: fingerprint, pageCount: 3)
            func read(_ page: Int, _ mayOCR: Bool) -> AgentPDFPageCheckpoint.Extraction {
                .text(page == matchingPage ? phrase : "Overskrift side \(page)", attemptedOCR: false)
            }
            if interrupt {
                XCTAssertThrowsError(try checkpoint.process(read: { page, mayOCR in
                    if page == 2 { throw Interrupted.stop }
                    return read(page, mayOCR)
                }, persist: { data = try $0.serialized() }))
                checkpoint = AgentPDFPageCheckpoint.restore(data, sourceID: source, fingerprint: fingerprint, pageCount: 3)
            }
            var reads: [Int] = []
            try checkpoint.process(read: { page, mayOCR in
                reads.append(page)
                return read(page, mayOCR)
            }, persist: { data = try $0.serialized() })
            XCTAssertEqual(reads, interrupt ? [2, 3] : [1, 2, 3])
            XCTAssertEqual(checkpoint.pages.map(\.number), [1, 2, 3])
            return checkpoint.pages.map { page in
                .init(id: source, name: name, text: page.text, page: page.number,
                      layoutPrefix: "\(name), side \(page.number)\n")
            }
        }
        let selected = try extract(a, name: "Tilbud A.pdf", matchingPage: 1, interrupt: true)
                     + extract(b, name: "Tilbud B.pdf", matchingPage: 3, interrupt: false)
        let outside = try extract(unselected, name: "Ikke valgt.pdf", matchingPage: 2, interrupt: false)
        let context = (selected + outside).map { ($0.layoutPrefix ?? "") + $0.text }.joined(separator: "\n\n")
        var task = AgentRecord(owner: owner, goal: "Find levering", model: "fixture", context: context)
        task.indexSharedPassages(selected, in: context)
        let request = try AgentSharedDocumentSearch.Request.decode(#"{"query":"levering"}"#)
        let hits = try AgentSharedDocumentSearch.search(request, in: task) { _, passages in
            XCTAssertEqual(passages.count, 6)
            return passages.indices.filter { passages[$0].contains(phrase) }
        }
        XCTAssertEqual(hits.map(\.sourceID), [a, b])
        XCTAssertEqual(hits.map(\.page), [1, 3])
        XCTAssertFalse(hits.contains { $0.sourceID == unselected })
        let call = AgentCall(tool: AgentSharedDocumentSearch.spec.name, input: "fixture")
        var receipt = AgentReceipt(call: call, output: "fixture", verified: true)
        receipt.sharedDocumentHits = hits
        task.calls = [call]; task.receipts = [receipt]
        let store = try AgentTaskStore()
        try store.save(task)
        let reopened = try store.load(task.id, owner: owner)
        XCTAssertEqual(AgentSharedDocumentSearch.verifiedHits(in: reopened, taskID: task.id, owner: owner), hits)
    }

}
