import Foundation
import PhoneAgentCore

/// File adapter for the development probe. Use the same on-disk, per-owner
/// workspace journal as the iPhone app in an isolated temporary directory.
struct ProbeWorkspace {
    let root: URL
    let owner: UUID
    let inputs: [UUID: String]

    init(root: URL, owner: UUID, files: [String: String]) throws {
        self.root = root.appendingPathComponent("workspaces", isDirectory: true)
        self.owner = owner
        let imports = root.appendingPathComponent("imports", isDirectory: true)
        try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)
        let workspace = AgentWorkspace(botID: owner, root: self.root)
        var inputs: [UUID: String] = [:]
        for (name, body) in files.sorted(by: { $0.key < $1.key }) {
            guard name == (name as NSString).lastPathComponent, name.hasSuffix(".txt") else {
                throw PhoneAgentError.invalid("Expected a text fixture filename")
            }
            let url = imports.appendingPathComponent(name)
            try Data(body.utf8).write(to: url, options: .atomic)
            let file = try workspace.addFile(name: name, text: String(contentsOf: url, encoding: .utf8))
            inputs[file.id] = body
        }
        self.inputs = inputs
    }

    func call(_ call: AgentCall, owner: UUID) throws -> String? {
        let workspace = AgentWorkspace(botID: owner, root: root)
        switch call.tool {
        case "workspace_list":
            let found = try workspace.load().files.filter {
                call.input.isEmpty || $0.name.localizedCaseInsensitiveContains(call.input) || $0.text.localizedCaseInsensitiveContains(call.input)
            }
            return found.isEmpty ? "Ingen filer matcher." : found.prefix(15).map { AgentSourceAccess.fileEntry(id: $0.id, name: $0.name) }.joined(separator: "\n")
        case "workspace_read":
            guard let id = UUID(uuidString: call.input),
                  let file = try workspace.load().files.first(where: { $0.id == id }) else { throw PhoneAgentError.missing }
            return "Fil \(file.id) · \(file.name)\n" + String(file.text.prefix(10_000))
        case "document_create":
            let document = try AgentDocumentInput.decode(call.input)
            if let file = try workspace.load().files.first(where: { $0.id == call.id }) {
                guard file.name == document.title, file.text == document.text else { throw PhoneAgentError.missing }
            } else {
                _ = try workspace.addFile(name: document.title, text: document.text, id: call.id)
            }
            guard try workspace.load().files.contains(where: { $0.id == call.id && $0.text == document.text }) else { throw PhoneAgentError.missing }
            return "Dokument gemt og genlæst: \(document.title), UUID \(call.id). Find og slet det under Arbejdsrum → Filer."
        default: return nil
        }
    }

    func checks(stages: [AgentRecord], last: AgentRecord, store: AgentTaskStore) throws -> ([String], [String: Bool]) {
        let allFiles = try AgentWorkspace(botID: owner, root: root).load().files
        let outputs = allFiles.filter { inputs[$0.id] == nil }
        let otherOwner = UUID()
        let other = AgentWorkspace(botID: otherOwner, root: root)
        let marker = try other.addFile(name: "Anden AI.txt", text: "Privat testfil")
        let otherFiles = try other.load().files
        let sourceIDsRead = Set(last.calls.filter { item in
            item.tool == "workspace_read" && last.receipts.contains { $0.id == item.id && $0.verified }
        }.compactMap { UUID(uuidString: $0.input) })
        func delivered(_ task: AgentRecord) -> Bool {
            guard let id = task.deliveredDocumentID, let file = outputs.first(where: { $0.id == id }),
                  task.currentReceipts.contains(where: { $0.id == id && $0.tool == "document_create" && $0.verified }) else { return false }
            return task.answer == file.name + "\n\n" + file.text
        }
        var deniedTask = false, deniedFile = false
        do { _ = try store.load(last.id, owner: otherOwner) }
        catch PhoneAgentError.missing { deniedTask = true }
        // A read-only answer must not create a dummy file just to test isolation.
        // Probe every owned input and result by ID as the unrelated test owner.
        deniedFile = !allFiles.isEmpty
        for file in allFiles {
            do {
                _ = try call(AgentCall(tool: "workspace_read", input: file.id.uuidString), owner: otherOwner)
                deniedFile = false
            } catch PhoneAgentError.missing {}
        }
        let completed = stages.filter { $0.state == .completed }
        let deliveries = completed.compactMap(\.deliveredDocumentID)
        let readOnly = !completed.isEmpty && completed.allSatisfy {
            $0.requiresArtifact != true && $0.deliveredDocumentID == nil &&
                $0.calls.allSatisfy { !["document_create", "run_javascript"].contains($0.tool) }
        } && outputs.isEmpty
        return (outputs.map { $0.name + "\n" + $0.text }, [
            "workspaceInputsReadByModel": sourceIDsRead.isSuperset(of: inputs.keys),
            "sourceFilesUnchanged": inputs.allSatisfy { id, text in allFiles.contains { $0.id == id && $0.text == text } },
            "allDeliveredFilesMatchReceiptAndID": readOnly || (!completed.isEmpty && completed.allSatisfy(delivered)
                && Set(deliveries).count == completed.count && Set(outputs.map(\.id)) == Set(deliveries)),
            "oneOwnedTaskAcrossAllTurns": try store.tasks(owner: owner).map(\.id) == [last.id] && stages.allSatisfy { $0.id == last.id && $0.owner == owner },
            "otherAgentCannotLoadTaskByID": deniedTask,
            "otherAgentCannotReadResultByID": deniedFile,
            "otherAgentListsOnlyItsOwnData": try otherFiles.map(\.id) == [marker.id] && store.tasks(owner: otherOwner).isEmpty,
        ])
    }

    func costProof(for task: AgentRecord) throws -> String? {
        guard task.owner == owner, let id = task.deliveredDocumentID,
              let file = try AgentWorkspace(botID: owner, root: root).load().files.first(where: { $0.id == id })
        else { return nil }
        return task.verifiedCostSummary(fileText: file.text, fileID: file.id)
    }
}
