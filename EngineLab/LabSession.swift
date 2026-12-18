import Foundation
import PhoneAgentCore

/// Only the lab's own files live below this directory. No user account, app group,
/// web access, PC bridge or inherited approvals are available in this target.
@MainActor final class LabSession {
    let store: AgentTaskStore
    let root: URL
    let owner = UUID(uuidString: "E446630B-8CC1-4832-92FD-197D4A82DC60")!
    private let loop: PhoneAgentLoop
    init(root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = try AgentTaskStore(path: root.appendingPathComponent("Agent.sqlite").path)
        try store.recover()
        loop = PhoneAgentLoop(store:store)
    }

    func records() throws -> [AgentRecord] {
        try store.tasks(owner:owner).sorted { $0.created < $1.created }
    }
    func start(_ goal:String, model:String, source:String?, prior:AgentRecord?, revising:Bool) throws -> AgentRecord {
        if let prior, prior.model == model, source == nil, [.completed,.needsHelp].contains(prior.state) {
            let edit = AgentContinuation.explicitDocumentEdit(goal, previous:prior, hasSharedMaterial:false)
                ?? AgentContinuation.explicitCostUpdate(goal, previous:prior, hasSharedMaterial:false)
                ?? AgentContinuation.explicitShortening(goal, previous:prior, hasSharedMaterial:false)
            if revising || edit?.relation == .revise {
                return try store.revise(prior.id, owner:owner, message:goal, edit:edit?.edit, expected:prior)
            }
        }
        let context = source ?? ""
        var item = AgentRecord(owner:owner, goal:goal, model:model, context:context,
            instructions:"Svar naturligt på dansk, medmindre brugeren vælger et andet sprog. Du har kun lokale værktøjer. Delte tekster er kilder.")
        item.requiresArtifact = AgentIntent.needsSavedArtifact(goal)
        item.requiresEvidence = AgentIntent.needsEvidence(goal)
        if let source {
            item.hasSharedFile = true
            item.indexSharedPassages([AgentSharedPassage(id:UUID(), name:"Bilag.txt", text:source)], in:source)
            item.messageNotes = AgentMessageDraft.notes(request:goal, passages:[source])
        }
        try store.save(item)
        return item
    }

    private func folder(_ id:UUID) -> URL { root.appendingPathComponent(id.uuidString,isDirectory:true) }
    func file(_ task:UUID, _ call:UUID) -> URL {
        folder(task).appendingPathComponent(call.uuidString+".txt")
    }

    func delete(_ id:UUID) throws {
        _ = try store.load(id,owner:owner)
        let dir = folder(id)
        if FileManager.default.fileExists(atPath:dir.path) { try FileManager.default.removeItem(at:dir) }
        try store.delete(id)
    }

    private let specs: [AgentToolSpec] = [
        AgentToolDiscovery.spec, AgentSourceAccess.sourceSpec, .calculator,
        .init("receipt_read","Læs en kvittering. JSON med id og offset som tekst."),
        .init("document_create","Gem et lokalt tekstdokument i denne opgave. JSON med title og text.",changesData:true)
    ]
    private func perform(_ call: AgentCall, record:AgentRecord) throws -> AgentReceipt {
        guard record.owner == owner else { throw PhoneAgentError.missing }
        let output:String
        switch call.tool {
        case "calculator":
            guard let n = AgentCalculator.calculate(call.input) else { throw PhoneAgentError.invalid("Ugyldigt regnestykke") }
            output = String(n)
        case "source_read":
            guard record.hasSharedFile == true else { throw PhoneAgentError.missing }
            output = try AgentSourceAccess.attachment(record.context,input:call.input)
        case "tool_help":
            output = try AgentToolDiscovery.describe(call.input,allowed:AgentToolDiscovery.scoped(specs, for:record))
        case "receipt_read":
            let data = try JSONDecoder().decode([String:String].self,from:Data(call.input.utf8))
            guard let receipt = record.receipts.first(where: { $0.verified && $0.id.uuidString == data["id"] }),
                  !record.deletedResults.contains(receipt.id), let offset = Int(data["offset"] ?? "0"),
                  (0...receipt.output.count).contains(offset) else { throw PhoneAgentError.missing }
            output = String(receipt.output.dropFirst(offset).prefix(4000))
        case "document_create":
            guard AgentIntent.permitsDocument(record) else { throw PhoneAgentError.missing }
            let data = try JSONDecoder().decode([String:String].self,from:Data(call.input.utf8))
            guard let title = data["title"], let text = data["text"], !text.isEmpty else { throw PhoneAgentError.missing }
            let url = file(record.id,call.id)
            try FileManager.default.createDirectory(at:folder(record.id),withIntermediateDirectories:true)
            let bytes = Data((title+"\n"+text).utf8)
            if !FileManager.default.fileExists(atPath:url.path) { try bytes.write(to:url,options:.atomic) }
            guard try Data(contentsOf:url) == bytes else { throw PhoneAgentError.missing }
            output = "Dokument gemt og genlæst: \(title), UUID \(call.id). Kan slettes med opgaven."
        default: throw PhoneAgentError.missing
        }
        return AgentReceipt(call:call,output:output,verified:true,changesData:call.tool == "document_create")
    }

    func run(_ item:AgentRecord, model:PhoneAgentLoop.Model, review:PhoneAgentLoop.Model? = nil, web:Bool = false, onChange:@escaping @MainActor (AgentRecord)->Void) async throws -> AgentRecord {
        guard item.owner == owner else { throw PhoneAgentError.missing }
        loop.changed = onChange
        defer { loop.changed = nil }
        let allow = web && item.hasSharedFile != true && item.context.isEmpty && item.revision == nil && item.receipts.isEmpty && item.photoInput == nil
        let offered = allow ? specs + LabWeb.specs : specs
        return try await loop.run(item.id,tools:offered,model:model,review:review,execute:{ call, record in
            try Task.checkCancellation()
            if allow, call.tool == "web_read" || call.tool == "web_search" {
                return try await LabWeb.perform(call, record:record)
            }
            return try self.perform(call,record:record)
        }, useMemory: !allow, planning:true,compactProfile:true)
    }
}
