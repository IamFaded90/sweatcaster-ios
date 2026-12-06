import XCTest
import Foundation
import PhoneAgentCore

@MainActor final class MCPTests: XCTestCase {
    func testRealSDKInitializationDiscoveryCallAndReceipt() async throws {
        let task = AgentRecord(owner: UUID(), goal: "Calculate", model: "local")
        let call = AgentCall(tool: "calculator", input: "2+2")
        var executions = 0
        let receipt = try await PhoneAgentMCP.call(call, task: task, specs: [.init("calculator", "Calculate")]) { actual, record in
            XCTAssertEqual(actual, call); XCTAssertEqual(record.id, task.id)
            executions += 1
            return .init(call: actual, output: "4", verified: true)
        }
        XCTAssertEqual(executions, 1); XCTAssertEqual(receipt.output, "4"); XCTAssertTrue(receipt.verified)
    }
    func testUnknownToolDoesNotExecute() async throws {
        let task = AgentRecord(owner: UUID(), goal: "Unknown", model: "local")
        do {
            _ = try await PhoneAgentMCP.call(.init(tool: "shell", input: "anything"), task: task, specs: []) { _, _ in
                XCTFail("Unknown tool executed"); throw PhoneAgentError.missing
            }
            XCTFail("Unknown tool was accepted")
        } catch { }
    }
    func testToolFailureHasNoSuccessfulReceipt() async throws {
        let task = AgentRecord(owner: UUID(), goal: "Read", model: "local")
        do {
            _ = try await PhoneAgentMCP.call(.init(tool: "read", input: "missing"), task: task, specs: [.init("read", "Read")]) { _, _ in
                throw PhoneAgentError.missing
            }
            XCTFail("Failure returned success")
        } catch { XCTAssertEqual(error.localizedDescription,PhoneAgentError.missing.localizedDescription) }
    }
}
