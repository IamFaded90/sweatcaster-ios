import Foundation
import Logging
import MCP
import PhoneAgentCore

/// One schema for discovery, encoding and decoding. The original, validated
/// argument stays in the journal. MCP cannot replace it by an equivalent-looking
/// string (for example changing a calendar destination or a document ID).
private struct PhoneToolArguments {
    let field: String
    let days: Int?
    let requiresURL: Bool
    let empty: Bool
    init(_ spec: AgentToolSpec) {
        days = spec.name == "calendar_list" ? 365 : spec.name == "date" ? 3650 : nil
        requiresURL = spec.name == "web_read"
        empty = spec.allowsEmptyQuery || ["reminder_list","workspace_list","list_pages"].contains(spec.name)
        switch spec.name {
        case "date", "calendar_list": field = "days"
        case "calculator": field = "expression"
        case "web_read": field = "url"
        case "contacts_find": field = "name"
        case "mail_read": field = "messageOrThreadID"
        case "memory_remember": field = "statement"
        case "web_search", "memory_search", "task_recall", "mail_find", "reminder_list": field = "query"
        case "calendar_create": field = "eventJSON"
        case "reminder_create": field = "reminderJSON"
        case "document_create": field = "document"
        case "workspace_read": field = "fileID"
        default: field = "input"
        }
    }
    var schema: [String: Any] {
        var prop: [String: Any] = ["type": "string", "minLength": empty || field == "input" ? 0 : 1]
        if let days { prop = ["type": "integer", "minimum": -days, "maximum": days] }
        if requiresURL { prop["format"] = "uri"; prop["pattern"] = "^https://" }
        return ["type": "object", "properties": [field: prop], "required": [field], "additionalProperties": false]
    }
    func encode(_ input: String) throws -> [String: MCP.Value] {
        let invalid = PhoneAgentError.invalid("Ugyldigt felt i værktøjskaldet: " + field)
        if let days {
            guard let n = Int(input), (-days...days).contains(n) else { throw invalid }
            return [field: .int(n)]
        }
        if requiresURL {
            guard let url = URL(string: input), url.scheme?.lowercased() == "https",
                  url.host?.isEmpty == false, url.user == nil, url.password == nil else { throw invalid }
        }
        if !empty && field != "input" && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw invalid }
        return [field: .string(input)]
    }
}

/// Same MCP client as PC tools, with an in-process transport. No server, port or PC is needed.
@MainActor enum PhoneAgentMCP {
    static func call(_ call: AgentCall, task: AgentRecord, specs: [AgentToolSpec],
                     execute: @escaping @MainActor (AgentCall, AgentRecord) async throws -> AgentReceipt) async throws -> AgentReceipt {
        let client = MCP.Client(name: "FadedAI-iPhone", version: "1")
        guard let spec = specs.first(where: { $0.name == call.tool }) else { throw PhoneAgentError.missing }
        let args = try PhoneToolArguments(spec).encode(call.input)
        let transport = PhoneAgentTransport(specs: specs) { name, input in
            guard name == call.tool, input == args else { throw PhoneAgentError.invalid("MCP-kaldet matcher ikke det gemte trin.") }
            try Task.checkCancellation()
            let result = try await execute(call, task)
            guard result.id == call.id, result.tool == call.tool else { throw PhoneAgentError.invalid("Kvitteringen tilhører et andet trin.") }
            return String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        }
        return try await withTaskCancellationHandler {
            do {
                try await client.connect(transport: transport)
                let available = try await client.listTools()
                guard available.tools.contains(where: { $0.name == call.tool }) else { throw PhoneAgentError.missing }
                let context = try await client.send(MCP.CallTool.request(.init(name: call.tool, arguments: args)))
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
    private let execute: @MainActor @Sendable (String, [String: MCP.Value]) async throws -> String
    private var connected = false
    init(specs: [AgentToolSpec], execute: @escaping @MainActor @Sendable (String, [String: MCP.Value]) async throws -> String) {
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
                     "inputSchema": PhoneToolArguments(spec).schema,
                     "annotations": ["readOnlyHint": !spec.changesData, "idempotentHint": spec.replaySafe]] as [String: Any]
                }]
            case "tools/call":
                guard let name = params["name"] as? String, specs.contains(where: { $0.name == name }),
                      let arguments = params["arguments"] as? [String: Any], arguments.count == 1,
                      let input = try? JSONDecoder().decode([String: MCP.Value].self, from: JSONSerialization.data(withJSONObject: arguments))
                else { throw PhoneAgentError.invalid("Ugyldige værktøjsargumenter.") }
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

/// A disposable, in-memory run of the production Swift loop and MCP transport.
/// The only data source is a fixed fixture. No app account, files, network,
/// preferences or action tools are reachable through this executor.
@MainActor enum PhoneLocalAgentTrial {
    enum Sample: String, CaseIterable {
        case arithmetic = "Beregning"
        case attachment = "Bilag og beregning"
        case resume = "Genoptagelse"
        var goal: String {
            switch self {
            case .arithmetic: return "Brug en beregning til at gange 37 med 84. Svar kun med tallet uden tusindtalsseparator."
            case .attachment: return "Læs bilaget og beregn samlet pris med levering. Svar kun med tallet i kroner."
            case .resume: return "Beregn 28 gange 31. Svar kun med tallet."
            }
        }
        var expected: Int {
            switch self {
            case .arithmetic: return 3108
            case .attachment: return 643
            case .resume: return 868
            }
        }
        var steps: [String] {
            self == .attachment ? ["source_read", "calculator"] : ["calculator"]
        }
    }

    struct Outcome {
        let correct: Bool
        let modelSelectedSteps: Bool
        let resumed: Bool
        let reason: String
    }

    static func run(_ sample: Sample, model: String, generate: PhoneAgentLoop.Model) async throws -> Outcome {
        let store = try AgentTaskStore()
        let input = sample == .attachment ? "Lampen koster 596 kr. Levering koster 47 kr." : ""
        var start = AgentRecord(owner: UUID(), goal: sample.goal, model: model, context: input, instructions: "Svar på dansk.")
        start.hasSharedFile = !input.isEmpty
        start.requiresEvidence = true
        try store.save(start)
        let id = start.id, owner = start.owner
        let tools: [AgentToolSpec] = sample == .attachment ? [AgentSourceAccess.sourceSpec, .calculator] : [.calculator]
        var chosen = Set<UUID>()
        var interrupted = false
        var calls = 0
        func execute() async throws -> AgentRecord {
            let loop = PhoneAgentLoop(store: store)
            loop.selectedCall = { chosen.insert($0) }
            return try await loop.run(id, tools: tools, model: { prompt, rules in
                try Task.checkCancellation()
                let current = try store.load(id, owner: owner)
                if sample == .resume && !interrupted && current.receipts.contains(where: { $0.verified && $0.tool == "calculator" }) {
                    interrupted = true
                    throw CancellationError()
                }
                calls += 1
                guard calls <= 10 else { throw PhoneAgentError.invalid("Grænsen for modelkald er nået.") }
                return try await generate(prompt, rules)
            }, execute: { call, task in
                try Task.checkCancellation()
                guard task.id == id, task.owner == owner else { throw PhoneAgentError.missing }
                return try await PhoneAgentMCP.call(call, task: task, specs: tools) { action, _ in
                    let output: String
                    switch action.tool {
                    case "source_read" where sample == .attachment:
                        output = try AgentSourceAccess.attachment(input, input: action.input)
                    case "calculator":
                        guard let value = AgentCalculator.calculate(action.input) else { throw PhoneAgentError.missing }
                        output = String(value)
                    default: throw PhoneAgentError.missing
                    }
                    return AgentReceipt(call: action, output: output, verified: true)
                }
            }, useMemory: false, planning: true, compactProfile: true)
        }
        var task = try await execute()
        try Task.checkCancellation()
        var resumed = false
        if interrupted, task.state == .paused, let saved = task.currentReceipts.first,
           try store.load(id, owner: owner) == task {
            task = try await execute()
            try Task.checkCancellation()
            resumed = task.currentReceipts.filter { $0.id == saved.id } == [saved]
        }
        let work = task.currentReceipts
        let exact = work.map(\.tool) == sample.steps && work.allSatisfy { $0.verified && !$0.changesData }
        let selected = exact && work.allSatisfy { chosen.contains($0.id) }
        let value = work.last.flatMap { Double($0.output) }
        let correct = task.state == .completed && task.id == id && task.owner == owner &&
            exact && value == Double(sample.expected) &&
            task.answer.trimmingCharacters(in: .whitespacesAndNewlines) == String(sample.expected) &&
            (sample != .resume || resumed)
        let reason: String
        if task.state != .completed { reason = String(task.message.prefix(120)) }
        else if !exact { reason = "Afvigende værktøjstrin" }
        else if sample == .resume && !resumed { reason = "Genoptagelse ikke bekræftet" }
        else if !correct { reason = "Afvigende tal eller svarformat" }
        else { reason = selected ? "Modellen valgte trinene" : "Motoren hjalp med trinene" }
        return Outcome(correct: correct, modelSelectedSteps: selected, resumed: resumed, reason: reason)
    }
}
