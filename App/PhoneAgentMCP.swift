import Foundation
import Logging
import MCP
import PhoneAgentCore

/// Same MCP client as PC tools, with an in-process transport. No server, port or PC is needed.
@MainActor enum PhoneAgentMCP {
    static func call(_ call: AgentCall, task: AgentRecord, specs: [AgentToolSpec],
                     execute: @escaping @MainActor (AgentCall, AgentRecord) async throws -> AgentReceipt) async throws -> AgentReceipt {
        let client = MCP.Client(name: "FadedAI-iPhone", version: "1")
        let transport = PhoneAgentTransport(specs: specs) { name, input in
            guard name == call.tool, input == call.input else { throw PhoneAgentError.invalid("MCP-kaldet matcher ikke det gemte trin.") }
            let result = try await execute(call, task)
            return String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        }
        return try await withTaskCancellationHandler {
            do {
                try await client.connect(transport: transport)
                let available = try await client.listTools()
                guard available.tools.contains(where: { $0.name == call.tool }) else { throw PhoneAgentError.missing }
                let context = try await client.send(MCP.CallTool.request(.init(name: call.tool, arguments: ["input": .string(call.input)])))
                let result = try await context.value
                guard let text = result.content.compactMap({ item -> String? in
                          if case let .text(value, _, _) = item { return value }; return nil
                      }).first else { throw PhoneAgentError.invalid("Værktøjet gav ingen kvittering.") }
                guard result.isError != true else { throw PhoneAgentError.invalid(String(text.prefix(1_000))) }
                let receipt = try JSONDecoder().decode(AgentReceipt.self, from: Data(text.utf8))
                await client.disconnect()
                return receipt
            } catch { await client.disconnect(); throw error }
        } onCancel: { Task { await client.disconnect() } }
    }
}

private actor PhoneAgentTransport: MCP.Transport {
    nonisolated let logger = Logger(label: "fadedai.phone.mcp", factory: { _ in SwiftLogNoOpLogHandler() })
    private let stream: AsyncThrowingStream<Data, any Error>
    private let continuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let specs: [AgentToolSpec]
    private let execute: @MainActor @Sendable (String, String) async throws -> String
    private var connected = false
    init(specs: [AgentToolSpec], execute: @escaping @MainActor @Sendable (String, String) async throws -> String) {
        self.specs = specs; self.execute = execute
        let pair = AsyncThrowingStream<Data, any Error>.makeStream(bufferingPolicy: .bufferingOldest(8))
        stream = pair.stream; continuation = pair.continuation
    }
    func connect() async throws { connected = true }
    func disconnect() async { connected = false; continuation.finish() }
    func receive() -> AsyncThrowingStream<Data, any Error> { stream }
    func send(_ data: Data) async throws {
        guard connected, data.count <= 64_000,
              let request = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = request["method"] as? String else { throw PhoneAgentError.invalid("Ugyldigt MCP-kald.") }
        guard let id = request["id"] else { return } // notifications/initialized has no response
        let params = request["params"] as? [String: Any] ?? [:]
        var response: [String: Any] = ["jsonrpc": "2.0", "id": id]
        do {
            switch method {
            case "initialize":
                response["result"] = ["protocolVersion": params["protocolVersion"] as? String ?? "2025-03-26",
                    "capabilities": ["tools": [:]], "serverInfo": ["name": "FadedAI iPhone tools", "version": "1"]] as [String: Any]
            case "ping": response["result"] = [:] as [String: String]
            case "tools/list":
                response["result"] = ["tools": specs.map { spec in
                    ["name": spec.name, "description": spec.summary,
                     "inputSchema": ["type": "object", "properties": ["input": ["type": "string"]], "required": ["input"], "additionalProperties": false],
                     "annotations": ["readOnlyHint": !spec.changesData, "idempotentHint": spec.replaySafe]] as [String: Any]
                }]
            case "tools/call":
                guard let name = params["name"] as? String, specs.contains(where: { $0.name == name }),
                      let arguments = params["arguments"] as? [String: Any], arguments.count == 1,
                      let input = arguments["input"] as? String else { throw PhoneAgentError.invalid("Ugyldige værktøjsargumenter.") }
                do {
                    let text = try await execute(name, input)
                    response["result"] = ["content": [["type": "text", "text": text]], "isError": false] as [String: Any]
                } catch {
                    // A tool/domain failure is a CallToolResult, not an opaque JSON-RPC internal error.
                    response["result"] = ["content": [["type": "text", "text": String(error.localizedDescription.prefix(1_000))]], "isError": true] as [String: Any]
                }
            default: throw PhoneAgentError.invalid("Ukendt MCP-metode.")
            }
        } catch { response["error"] = ["code": -32603, "message": error.localizedDescription] as [String: Any] }
        continuation.yield(try JSONSerialization.data(withJSONObject: response))
    }
}
