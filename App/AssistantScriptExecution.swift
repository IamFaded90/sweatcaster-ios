import Foundation
import PhoneAgentCore

@MainActor enum AssistantScriptExecution {
    // Both agent paths always persist the result. A calculation request alone
    // grants neither a write nor access to arbitrary files in this workspace.
    static func validate(_ request: AssistantScriptRequest, task: AgentRecord,
                         listedThisTurn: Set<UUID> = []) throws {
        try PhoneAgentToolAccess.require("run_javascript", owner: task.owner)
        guard AssistantScriptRequest.authorized(task.userRequest), AgentIntent.permitsDocument(task) else {
            throw PhoneAgentError.invalid("Et script kræver en opgave med databehandling og en bestilling af en resultatfil.")
        }
        guard let fileID = request.fileID else { return }
        try PhoneAgentToolAccess.require("workspace_read", owner: task.owner)
        let prefix = AgentSourceAccess.fileEntry(id: fileID, name: "")
        let listed = listedThisTurn.contains(fileID) || task.currentReceipts.contains { receipt in
            receipt.tool == "workspace_list" && receipt.verified && !receipt.changesData &&
                !task.deletedResults.contains(receipt.id) &&
                receipt.output.split(whereSeparator: \.isNewline).contains { $0.hasPrefix(prefix) }
        }
        guard listed, AgentIntent.permitsWorkspaceLookup(task) else {
            throw PhoneAgentError.invalid("Brug kun en fil fra en bekræftet liste i en opgave med adgang til arbejdsrummet.")
        }
    }

    static func run(_ raw: String, task: AgentRecord, workspace: AgentWorkspace, id: UUID,
                    listedThisTurn: Set<UUID> = []) async throws -> String {
        guard workspace.botID == task.owner else { throw LocalCode.Failure.invalid }
        let request = try AssistantScriptRequest.decode(raw)
        try validate(request, task: task, listedThisTurn: listedThisTurn)
        let input: String
        if let fileID = request.fileID {
            guard let file = try workspace.load().files.first(where: { $0.id == fileID }) else { throw AgentWorkspace.Failure.missing }
            input = file.text
        } else { input = request.input ?? task.userRequest }
        guard input.utf8.count <= 160_000 else { throw LocalCode.Failure.invalid }
        let runner = LocalCodeRunner()
        defer { runner.stop() }
        for _ in 0..<50 {
            try Task.checkCancellation()
            if runner.ready { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard runner.ready else { throw LocalCode.Failure.timeout }
        let output = try await runner.execute(.init(name: request.name, code: request.code), input: input)
        try Task.checkCancellation()
        // The user can revoke file or script access while the worker is running.
        try validate(request, task: task, listedThisTurn: listedThisTurn)
        let file = try workspace.addFile(name: request.name, text: output, id: id)
        guard try workspace.load().files.contains(where: { $0.id == id && $0.text == output }) else { throw CocoaError(.fileReadCorruptFile) }
        return "JavaScript udført i isoleret iPhone-arbejdsrum uden net og systemadgang. Ny fil gemt og genlæst: \(file.name), UUID \(id). Originalen er bevaret.\n" + String(output.prefix(900))
    }
}
