import XCTest
import PhoneAgentCore
@testable import SweatCaster

final class AssistantScriptTests: XCTestCase {
    @MainActor func testReminderValidationBeforeApproval() throws {
        let destination = AgentDestination(calendarID: "test", sourceID: "source", calendarName: "Demo", sourceName: "Fixture")
        var task = AgentRecord(owner: UUID(), goal: "Opret påmindelse", model: "local")
        let lookup = AgentCall(tool: "reminder_list", input: "")
        let snapshot = AgentDestination.Snapshot(summary: "Test", destinations: [destination])
        task.receipts = [.init(call: lookup, output: String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self), verified: true)]
        func call(_ length: Int) throws -> AgentCall {
            let input = ["calendarID":"test", "sourceID":"source", "calendarName":"Demo", "sourceName":"Fixture",
                         "due":"2099-12-01T10:00:00Z", "title":String(repeating:"Ø", count:length)]
            return AgentCall(tool: "reminder_create", input: String(decoding: try JSONEncoder().encode(input), as: UTF8.self))
        }
        XCTAssertNoThrow(try PhoneAgentTools.validate(call(160), task: task))
        for length in [161, 500] { XCTAssertThrowsError(try PhoneAgentTools.validate(call(length), task: task)) }
        task.deletedResults.insert(lookup.id)
        XCTAssertThrowsError(try PhoneAgentTools.validate(call(160), task: task))
        task.deletedResults = []
        task.revisionReceiptStart = 1
        XCTAssertThrowsError(try PhoneAgentTools.validate(call(160), task: task))
    }

    func testRequestRequiresOneBoundedInputAndSafeResultName() throws {
        let valid = AssistantScriptRequest(name: "sum.json", code: "return JSON.parse(input).reduce((a,b)=>a+b,0)", fileID: nil, input: "[1,2]")
        XCTAssertEqual(try AssistantScriptRequest.decode(String(decoding: JSONEncoder().encode(valid), as: UTF8.self)), valid)
        for invalid in [
            AssistantScriptRequest(name: "../outside", code: "return input", fileID: nil, input: nil),
            AssistantScriptRequest(name: "sum", code: "return input", fileID: UUID(), input: "secret"),
            AssistantScriptRequest(name: "sum", code: String(repeating: "a", count: 8001), fileID: nil, input: nil)
        ] {
            XCTAssertThrowsError(try AssistantScriptRequest.decode(String(decoding: JSONEncoder().encode(invalid), as: UTF8.self)))
        }
    }
    func testDiscoveryDoesNotEnableScriptsOnUnrelatedRead() {
        XCTAssertFalse(AssistantToolCatalog.discover("Læs mit dokument", kind: .document, workspace: true, actions: [], web: false).contains(.script))
        XCTAssertFalse(AssistantToolCatalog.discover("Beregn summen i min fil", kind: .document, workspace: true, actions: [], web: false).contains(.script))
        XCTAssertTrue(AssistantToolCatalog.discover("Beregn summen i min fil og gem en note", kind: .document, workspace: true, actions: [], web: false).contains(.script))
        XCTAssertFalse(AssistantToolCatalog.discover("Beregn summen", kind: nil, workspace: false, actions: [], web: false).contains(.script))
    }

    func testRediscoveredScriptCannotGrantItselfAWrite() {
        var gate = AssistantToolGate()
        for request in ["Beregn summen", "Beregn summen, men gem ikke noget"] {
            XCTAssertEqual(gate.admit(.script, input: "Gem en fil", offered: [.script], original: request), .needsSaveRequest)
        }
        XCTAssertEqual(gate.admit(.script, input: "data", offered: [.script], original: "Beregn og gem en fil"), .allowed)
    }

    @MainActor func testScriptRequiresDeliveryAndLiveFilePermissions() async throws {
        let owner = UUID()
        let payload = AssistantScriptRequest(name: "tal.txt", code: "return input", fileID: nil, input: "42")
        let call = AgentCall(tool: "run_javascript", input: String(decoding: try JSONEncoder().encode(payload), as: UTF8.self))
        let chat = AgentRecord(owner: owner, goal: "Beregn tallet", model: "local")
        XCTAssertThrowsError(try PhoneAgentTools.validate(call, task: chat))
        var task = AgentRecord(owner: owner, goal: "Beregn tallet og gem en ny fil", model: "local")
        XCTAssertNoThrow(try PhoneAgentTools.validate(call, task: task))
        task.readOnlyTurn = true
        XCTAssertThrowsError(try PhoneAgentTools.validate(call, task: task))
        task.readOnlyTurn = false
        let key = "phone-agent.denied-tools." + owner.uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(["document_create"], forKey: key)
        XCTAssertThrowsError(try PhoneAgentTools.validate(call, task: task))
    }

    @MainActor func testScriptFileMustBeInScopeAndListedInThisRevision() async throws {
        let file = UUID()
        let payload = AssistantScriptRequest(name: "sorted.csv", code: "return input", fileID: file, input: nil)
        let call = AgentCall(tool: "run_javascript", input: String(decoding: try JSONEncoder().encode(payload), as: UTF8.self))
        let list = AgentCall(tool: "workspace_list", input: "")
        let entry = AgentSourceAccess.fileEntry(id: file, name: "source.csv")
        let receipt = AgentReceipt(call: list, output: entry, verified: true)
        var task = AgentRecord(owner: UUID(), goal: "Sorter source.csv i mit arbejdsrum og gem en ny fil", model: "local")
        task.calls = [list]
        XCTAssertThrowsError(try PhoneAgentTools.validate(call, task: task))
        task.receipts = [AgentReceipt(call: list, output: entry, verified: false)]
        XCTAssertThrowsError(try PhoneAgentTools.validate(call, task: task))
        task.receipts = [AgentReceipt(call: list, output: AgentSourceAccess.fileEntry(id: UUID(), name: entry), verified: true)]
        XCTAssertThrowsError(try PhoneAgentTools.validate(call, task: task))
        task.receipts = [receipt]
        XCTAssertNoThrow(try PhoneAgentTools.validate(call, task: task))
        task.deletedResults.insert(list.id)
        XCTAssertThrowsError(try PhoneAgentTools.validate(call, task: task))
        task.deletedResults = []
        task.revisionReceiptStart = 1
        XCTAssertThrowsError(try PhoneAgentTools.validate(call, task: task))
        let legacy = AgentRecord(owner: task.owner, goal: "Sorter source.csv i mit arbejdsrum og gem en ny fil", model: "")
        XCTAssertThrowsError(try AssistantScriptExecution.validate(payload, task: legacy))
        XCTAssertNoThrow(try AssistantScriptExecution.validate(payload, task: legacy, listedThisTurn: [file]))
        var attachment = AgentRecord(owner: task.owner, goal: "Sorter den vedhæftede fil og gem en ny fil", model: "local")
        attachment.hasSharedFile = true
        attachment.receipts = [receipt]
        XCTAssertThrowsError(try PhoneAgentTools.validate(call, task: attachment))
        XCTAssertThrowsError(try AssistantScriptExecution.validate(payload, task: attachment, listedThisTurn: [file]))
        let key = "phone-agent.denied-tools." + task.owner.uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(["workspace_read"], forKey: key)
        task.revisionReceiptStart = 0
        XCTAssertThrowsError(try PhoneAgentTools.validate(call, task: task))
    }
}
