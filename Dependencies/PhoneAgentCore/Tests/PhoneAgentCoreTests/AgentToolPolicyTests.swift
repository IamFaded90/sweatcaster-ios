import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentToolPolicyTests: XCTestCase {
    func testCatalogSeparatesPhoneNetworkAndConnectedMail() {
        let specs = ["date", "unknown", "web_search", "mail_find", "source_read", "tool_help"].map { AgentToolSpec($0, "") }
        let policy = AgentToolPolicy(deniedGroups: [], deniedTools: [])
        XCTAssertEqual(policy.catalog(specs, web: false, mail: false).map(\.name), ["date", "source_read", "tool_help"])
        XCTAssertEqual(policy.catalog(specs, web: true, mail: false).map(\.name), ["date", "web_search", "source_read", "tool_help"])
        XCTAssertEqual(policy.catalog(specs, web: false, mail: true).map(\.name), ["date", "mail_find", "source_read", "tool_help"])
        XCTAssertFalse(policy.allows("unknown"))
    }

    func testGranularRestrictionsSurviveGroupToggleAndBlockIndirectAccess() {
        let denied: Set<String> = ["mail_read", "source_read", "get_page", "document_create", "calendar_list", "workspace_read"]
        let off = AgentToolPolicy(deniedGroups: ["Mail"], deniedTools: denied)
        let on = AgentToolPolicy(deniedGroups: [], deniedTools: off.deniedTools)
        XCTAssertFalse(off.allows("mail_find"))
        XCTAssertTrue(on.allows("mail_find"))
        XCTAssertTrue(on.allows("workspace_list"))
        for name in ["mail_read", "parcel_status", "parcel_follow", "source_search", "set_page_schedule",
                     "update_page", "run_javascript", "calendar_create", "workspace_read"] {
            XCTAssertFalse(on.allows(name), name)
        }
    }

    func testReadMustMatchCallAndThisAnswer() {
        var task = AgentRecord(owner: UUID(), goal: "Tjek kilder", model: "local")
        let first = "https://example.org/a", second = "https://example.org/b"
        let search = AgentCall(tool: "web_search", input: "kilder")
        let open = AgentCall(tool: "web_read", input: first)
        let mismatched = AgentCall(tool: "web_read", input: second)
        task.calls = [search, open, mismatched]
        var hits = AgentReceipt(call: search, output: "Resultater", verified: true)
        hits.sourceURLs = [first, second, first]
        let read = AgentReceipt(call: open, output: #"{"url":"https://example.org/a","text":"Kildetekst"}"#, verified: true)
        let other = AgentReceipt(call: mismatched, output: read.output, verified: true)
        task.receipts = [hits, read, other]
        XCTAssertNil(AgentWebEvidence.readURL(other, in: task))
        let evidence = AgentWebEvidence(task: task, owner: task.owner)
        XCTAssertEqual(evidence.read, [first])
        XCTAssertEqual(evidence.foundOnly, [second])
        XCTAssertTrue(AgentWebEvidence(task: task, owner: UUID()).read.isEmpty)
        task.deletedResults.insert(open.id)
        XCTAssertEqual(AgentWebEvidence(task: task, owner: task.owner).foundOnly, [first, second])
        task.revisionReceiptStart = 2
        let next = AgentWebEvidence(task: task, owner: task.owner)
        XCTAssertTrue(next.read.isEmpty && next.foundOnly.isEmpty)
    }

    func testWorkspaceFallbackPreservesDuplicateFilesAndDoesNotGuessShortQueries() {
        let files = ["Køb ventetid", "Kvittering", "Kvittering", "Tilbud"]
        XCTAssertEqual(AgentWorkspaceSearch.fallback(query: "KVT", names: files), [1, 2, 0])
        XCTAssertEqual(AgentWorkspaceSearch.fallback(query: "kvt", names: files, limit: 1), [1])
        XCTAssertEqual(AgentWorkspaceSearch.fallback(query: "køb", names: files), [0])
        XCTAssertTrue(AgentWorkspaceSearch.fallback(query: "kv", names: files).isEmpty)
        XCTAssertTrue(AgentWorkspaceSearch.fallback(query: "abc", names: files).isEmpty)
    }
}
