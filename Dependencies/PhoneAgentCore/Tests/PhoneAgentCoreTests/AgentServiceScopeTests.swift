import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentServiceScopeTests: XCTestCase {
    func testScopedGrantExcludesOtherAIAccountTaskRevisionRouteAndWrites() throws {
        let owner = UUID(), id = UUID()
        let once = try XCTUnwrap(AgentReadGrant(service: .gmail, owner: owner, account: "id-1", taskID: id,
                                                revision: 1, provider: "cloud-A"))
        func matches(_ user: UUID, _ account: String, _ task: UUID, _ revision: Int, _ route: String?) -> Bool {
            once.matches(owner: user, service: .gmail, taskID: task, revision: revision, provider: route, account: account)
        }
        XCTAssertTrue(matches(owner,"id-1",id,1,"cloud-A"))
        XCTAssertFalse(matches(UUID(),"id-1",id,1,"cloud-A"))
        XCTAssertFalse(matches(owner,"id-2",id,1,"cloud-A"))
        XCTAssertFalse(matches(owner,"id-1",UUID(),1,"cloud-A"))
        XCTAssertFalse(matches(owner,"id-1",id,2,"cloud-A"))
        XCTAssertFalse(matches(owner,"id-1",id,1,nil))
        XCTAssertFalse(matches(owner,"id-1",id,1,"cloud-B"))
        XCTAssertNil(AgentReadGrant(service: .gmail, owner: owner, account: "", taskID: nil, revision: nil, provider: nil))
        XCTAssertNil(AgentReadGrant(service: .gmail, owner: owner, account: "id", taskID: id, revision: nil, provider: nil))
        for tool in ["mail_send","parcel_follow","calendar_create","reminder_create","unknown"] {
            XCTAssertNil(AgentReadService(tool: tool))
        }
        let saved = try XCTUnwrap(AgentReadGrant(service: .calendar, owner: owner, account: nil, taskID: nil,
                                                 revision: nil, provider: nil))
        let restored = try JSONDecoder().decode(AgentReadGrant.self, from: JSONEncoder().encode(saved))
        XCTAssertTrue(restored.matches(owner: owner, service: .calendar, taskID: UUID(), revision: 9, provider: nil, account: nil))
        XCTAssertFalse(restored.matches(owner: owner, service: .contacts, taskID: id, revision: 0, provider: nil, account: nil))
    }

    @MainActor func testPauseBeforeReadAndResumeTheSameStep() async throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Tjek min kalender i dag", model: "phone")
        let call = AgentCall(tool: "calendar_list", input: "0")
        task.pending = call
        try store.save(task)
        let tools = [AgentToolSpec(call.tool, "Kalender")]
        let waiting = try await PhoneAgentLoop(store: store).run(task.id, tools: tools,
            model: { _, _ in XCTFail("Already planned"); return "" },
            execute: { _, _ in XCTFail("No consent"); throw PhoneAgentError.missing },
            validate: { _, _ in throw AgentServiceRequired(.calendar) }, limit: 1)
        XCTAssertEqual(waiting.state, .needsHelp)
        XCTAssertFalse(waiting.executing)
        XCTAssertNil(waiting.approved)
        XCTAssertEqual(waiting.pending, call)
        XCTAssertTrue(waiting.receipts.isEmpty)
        XCTAssertFalse(try store.events(task.id).contains { $0.type == "TOOL_CALL_START" })
        let resumed = try await PhoneAgentLoop(store: store).run(task.id, tools: tools,
            model: { _, _ in XCTFail("No replanning"); return "" }, execute: { chosen, record in
                XCTAssertEqual(chosen, call)
                XCTAssertEqual(record.owner, task.owner)
                return .init(call: chosen, output: "Ingen aftaler", verified: true)
            }, limit: 1)
        XCTAssertEqual(resumed.receipts.map(\.id), [call.id])
        XCTAssertEqual(try store.events(task.id).filter { $0.type == "TOOL_CALL_START" }.count, 1)
    }
}
