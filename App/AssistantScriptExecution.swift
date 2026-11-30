import Foundation

@MainActor enum AssistantScriptExecution {
    static func run(_ raw: String, original: String, workspace: AgentWorkspace, id: UUID) async throws -> String {
        guard AssistantScriptRequest.authorized(original) else { throw LocalCode.Failure.invalid }
        let request = try AssistantScriptRequest.decode(raw)
        let input: String
        if let fileID = request.fileID {
            guard let file = try workspace.load().files.first(where: { $0.id == fileID }) else { throw AgentWorkspace.Failure.missing }
            input = file.text
        } else { input = request.input ?? original }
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
        let file = try workspace.addFile(name: request.name, text: output, id: id)
        guard try workspace.load().files.contains(where: { $0.id == id && $0.text == output }) else { throw CocoaError(.fileReadCorruptFile) }
        return "JavaScript udført i isoleret iPhone-arbejdsrum uden net og systemadgang. Ny fil gemt og genlæst: \(file.name), UUID \(id). Originalen er bevaret.\n" + String(output.prefix(900))
    }
}
