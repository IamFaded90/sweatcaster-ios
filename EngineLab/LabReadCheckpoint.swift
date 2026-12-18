import Foundation
import PhoneAgentCore

/// Stored with the task, never an authorization. Reopening must obtain a new
/// grant and resolve the same Keychain account and unchanged tool definition.
struct LabReadCheckpoint: Codable, Equatable {
    struct Step: Codable, Equatable {
        let account:UUID
        let tool:LabMCPTool
        let arguments:String
        let alias:String
    }
    let task:UUID
    let owner:UUID
    let thread:UUID
    let steps:[Step]

    @MainActor init(record:AgentRecord, grant:LabServiceGrant) throws {
        guard grant.hasDynamicReads, let conversation = record.conversationID,
              grant.owner == record.owner, record.revision == nil else { throw DirectError.changed }
        task = record.id
        owner = record.owner
        thread = conversation
        steps = try grant.parts.enumerated().map { index,part in
            let row = try LabServices.current(record.owner,part.id)
            guard let tool = part.tool, row.tools.contains(tool),
                  !LabSkill.containsSecret(part.arguments) else { throw DirectError.invalid }
            let alias = row.mode == .mcp ? "mcp_read" : "catalog_read"
            return Step(account:part.id,tool:tool,arguments:try tool.canonical(part.arguments),
                        alias:grant.count == 1 ? alias : alias + "_\(index+1)")
        }
    }

    func missing(_ item:AgentRecord) -> [Step] {
        let done = Set(item.currentReceipts.filter(\.verified).map(\.tool))
        return steps.filter { !done.contains($0.alias) }
    }
    @MainActor func renew(_ record:AgentRecord) throws -> LabServiceGrant {
        guard record.id == task, record.owner == owner, record.conversationID == thread,
              (1...3).contains(steps.count), record.revision == nil, !missing(record).isEmpty else { throw DirectError.changed }
        var result:LabServiceGrant?
        for step in steps {
            let row = try LabServices.current(owner,step.account)
            guard row.dynamic, row.tools.contains(step.tool), step.tool.accepts(step.arguments) else { throw DirectError.changed }
            let part = LabServiceGrant(owner:owner,row:row,tool:step.tool,arguments:step.arguments)
            result = try result?.appending(part) ?? part
        }
        guard let result, try LabReadCheckpoint(record:record,grant:result) == self else { throw DirectError.changed }
        return result
    }
}

struct LabReadReview {
    let task:AgentRecord
    let request:LabReadCheckpoint
    let grant:LabServiceGrant
}

extension LabSession {
    private func readURL(_ task:UUID) -> URL {
        root.appendingPathComponent(task.uuidString,isDirectory:true).appendingPathComponent("reads-v1.json")
    }
    func checkpoint(_ item:AgentRecord) throws -> LabReadCheckpoint? {
        guard belongs(item) else { throw PhoneAgentError.missing }
        let url = readURL(item.id)
        guard item.revision == nil, FileManager.default.fileExists(atPath:url.path) else { return nil }
        let plan = try JSONDecoder().decode(LabReadCheckpoint.self,from:Data(contentsOf:url))
        guard plan.task == item.id, plan.thread == thread, plan.owner == owner else { throw DirectError.changed }
        return plan
    }
    func rememberReads(_ plan:LabReadCheckpoint) throws {
        let url = readURL(plan.task)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        #if canImport(UIKit)
        let options:Data.WritingOptions = [.atomic,.completeFileProtection]
        #else
        let options:Data.WritingOptions = [.atomic]
        #endif
        try JSONEncoder().encode(plan).write(to:url,options:options)
    }
}
