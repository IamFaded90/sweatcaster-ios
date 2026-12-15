import XCTest
@testable import PhoneAgentCore

final class AgentWorkTimelineTests: XCTestCase {
    func testReadsAreIndependentAndHaveStableIDsAfterRecovery() throws {
        var task = AgentRecord(owner: UUID(), goal: "Sammenlign", model: "test")
        let first = AgentCall(tool: "web_read", input: "a")
        let second = AgentCall(tool: "web_read", input: "b")
        task.receipts = [.init(call: first, output: "A", verified: true),
                         .init(call: second, output: "B", verified: false)]
        task.pending = second
        task.state = .queued
        XCTAssertEqual(task.workTimeline.map(\.phase), [.verified, .waiting])
        task.state = .running
        task.executing = true
        let saved = try JSONDecoder().decode(AgentRecord.self, from: JSONEncoder().encode(task))
        XCTAssertEqual(saved.workTimeline.map(\.phase), [.verified, .running])
        XCTAssertEqual(saved.workTimeline.map(\.id), [first.id.uuidString, second.id.uuidString])
        task.revisionReceiptStart = 2
        task.pending = nil
        XCTAssertTrue(task.workTimeline.isEmpty)
    }
}
