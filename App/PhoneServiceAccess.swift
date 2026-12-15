import Foundation
import PhoneAgentCore

/// Extra gate for personal reads inside PhoneAgent. Group/tool settings stay
/// authoritative. Task grants never survive a restart, revision or model route
/// change. Lasting grants contain only an opaque connection ID, never a key.
@MainActor enum PhoneServiceAccess {
    private static var temporary = [AgentReadGrant]()
    static let missingMailbox = "Forbind Gmail på iPhone for at fortsætte. Ingen beskeder er læst."
    private static func key(_ owner: UUID, _ service: AgentReadService) -> String {
        "phone-agent.service-grant.v1." + owner.uuidString + "." + service.rawValue
    }

    static func saved(_ owner: UUID, _ service: AgentReadService) -> AgentReadGrant? {
        guard let data = UserDefaults.standard.data(forKey: key(owner, service)),
              let grant = try? JSONDecoder().decode(AgentReadGrant.self, from: data),
              grant.owner == owner, grant.service == service, grant.taskID == nil,
              grant.revision == nil, grant.provider == nil,
              let checked = AgentReadGrant(service: service, owner: owner, account: grant.account,
                                           taskID: nil, revision: nil, provider: nil) else { return nil }
        return checked
    }

    static func release(_ id: UUID) { temporary.removeAll { $0.taskID == id } }

    static func prune(_ records: [AgentRecord]) {
        guard !temporary.isEmpty else { return }
        temporary.removeAll { grant in
            !records.contains { record in
                record.id == grant.taskID && record.owner == grant.owner && record.state != .completed
                    && (record.revision ?? 0) == grant.revision && record.cloudProvider == grant.provider
            }
        }
    }

    static var owners: Set<UUID> {
        let prefix = "phone-agent.service-grant.v1."
        let stored = UserDefaults.standard.dictionaryRepresentation().keys.compactMap { key -> UUID? in
            guard key.hasPrefix(prefix) else { return nil }
            return UUID(uuidString: String(key.dropFirst(prefix.count).prefix(36)))
        }
        return Set(stored).union(temporary.map(\.owner))
    }

    static func revoke(_ owner: UUID, _ service: AgentReadService) {
        UserDefaults.standard.removeObject(forKey: key(owner, service))
        temporary.removeAll { $0.owner == owner && $0.service == service }
        PhoneAgentCoordinator.shared.stopReading(service, owner: owner)
    }

    static func hasTemporary(_ owner: UUID, _ service: AgentReadService) -> Bool {
        temporary.contains { $0.owner == owner && $0.service == service }
    }

    static func existing(_ task: AgentRecord, _ service: AgentReadService) -> AgentReadGrant? {
        let prior = temporary.last { $0.taskID == task.id && $0.service == service }
        for grant in [prior, saved(task.owner, service)].compactMap({ $0 }) {
            if grant.matches(owner: task.owner, service: service, taskID: task.id, revision: task.revision ?? 0,
                             provider: task.cloudProvider, account: grant.account) { return grant }
        }
        return nil
    }

    static func grant(_ task: AgentRecord, service: AgentReadService, account: String?, persistent: Bool) throws {
        guard !persistent || task.cloudProvider == nil,
              let grant = AgentReadGrant(service: service, owner: task.owner, account: account,
                                          taskID: persistent ? nil : task.id,
                                          revision: persistent ? nil : (task.revision ?? 0),
                                          provider: task.cloudProvider) else { throw PhoneAgentError.missing }
        if service == .gmail { try checkSource(task, account: account) }
        temporary.removeAll { $0.taskID == task.id && $0.service == service }
        if persistent {
            UserDefaults.standard.set(try JSONEncoder().encode(grant), forKey: key(task.owner, service))
        } else {
            temporary.append(grant)
        }
    }

    static func checkSource(_ task: AgentRecord, account: String?) throws {
        if let source = try AgentMailEvidence.boundAccount(in: task), source != account {
            throw AgentPhoneMail.Failure.changed
        }
        for receipt in task.receipts where receipt.tool == "parcel_status" && receipt.verified {
            let fields = try JSONDecoder().decode([String:String].self, from: Data(receipt.output.utf8))
            guard let bound = fields["accountID"], bound == account else { throw AgentPhoneMail.Failure.changed }
        }
    }

    static func require(_ call: AgentCall, task: AgentRecord) throws {
        guard let service = AgentReadService(tool: call.tool) else { return }
        try PhoneAgentToolAccess.require(call.tool, owner: task.owner)
        guard let grant = existing(task, service) else { throw AgentServiceRequired(service) }
        if service == .gmail {
            do { try checkSource(task, account: grant.account) }
            catch { throw AgentServiceRequired(.gmail) }
        }
    }

    static func mailbox(_ task: AgentRecord) throws -> String {
        guard let id = existing(task, .gmail)?.account else { throw AgentServiceRequired(.gmail) }
        try checkSource(task, account: id)
        return id
    }

    /// With no local Composio key the model cannot see mail_find. Offer setup
    /// only for an explicit lookup. Never turn a mail draft or pasted thread
    /// into a request for account access.
    static func mailboxLookup(_ task: AgentRecord) -> Bool {
        guard task.owner != VillageBot.lumiID, task.pending == nil, !task.hasUncertainChange,
              task.isSharedExcerpt != true, task.readOnlyTurn != true, task.contextOnlyTurn != true,
              task.hasSharedFile != true, task.photoInput == nil, task.messageNotes?.isEmpty != false,
              task.filePassageIndex?.isEmpty != false, task.receipts.isEmpty,
              task.clarifications.isEmpty, (task.revision ?? 0) == 0,
              PhoneAgentToolAccess.allowed("mail_find", owner: task.owner),
              let spec = PhoneAgentTools.specs.first(where: { $0.name == "mail_find" }),
              !AgentToolDiscovery.scoped([spec], for: task).isEmpty else { return false }
        return task.goal.range(of: #"(?i)\b(?:læs|find|gennemgå|gennemse|tjek|hent|søg|åbn|read|check|fetch|search)\b"#, options: .regularExpression) != nil
    }

    static func eligible(_ task: AgentRecord) -> AgentReadService? {
        guard task.state == .needsHelp || task.state == .paused,
              !task.hasUncertainChange, !task.executing, task.approved == nil,
              task.isSharedExcerpt != true, task.owner != VillageBot.lumiID else { return nil }
        if task.message == missingMailbox && mailboxLookup(task) { return .gmail }
        guard let call = task.pending, let service = AgentReadService(tool: call.tool),
              !task.receipts.contains(where: { $0.id == call.id }),
              PhoneAgentToolAccess.allowed(call.tool, owner: task.owner) else { return nil }
        return service
    }
}
