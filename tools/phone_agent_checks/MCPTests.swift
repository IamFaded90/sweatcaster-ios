import XCTest
import Foundation
import PhoneAgentCore

@MainActor final class MCPTests: XCTestCase {
    func testTypedCalendarOffsetRetainsExactCallAndRejectsMismatchedReceipt() async throws {
        let task = AgentRecord(owner: UUID(), goal: "Tjek dato", model: "local")
        let call = AgentCall(tool: "date", input: "-2")
        let specs = [AgentToolSpec("date", "Dato")]
        let result = try await PhoneAgentMCP.call(call, task: task, specs: specs) { sent, _ in
            XCTAssertEqual(sent, call)
            return .init(call: sent, output: "OK", verified: true)
        }
        XCTAssertEqual(result.id, call.id)
        do {
            _ = try await PhoneAgentMCP.call(call, task: task, specs: specs) { _, _ in
                .init(call: .init(tool: "date", input: "-2"), output: "OK", verified: true)
            }
            XCTFail("Accepted another call's result")
        } catch { XCTAssertTrue(error.localizedDescription.contains("andet trin")) }
    }
    func testInvalidArgumentsStayOutsideExecutor() async throws {
        let task = AgentRecord(owner: UUID(), goal: "Tjek dato", model: "local")
        for (name, value) in [("date", "i morgen"), ("web_read", "file:///private.txt"), ("calculator", "")] {
            do {
                _ = try await PhoneAgentMCP.call(.init(tool: name, input: value), task: task, specs: [.init(name, "Local")]) { _, _ in
                    XCTFail("Malformed argument reached the tool"); throw PhoneAgentError.missing
                }
                XCTFail("Malformed input accepted")
            } catch { }
        }
    }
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
