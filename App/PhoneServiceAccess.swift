import Foundation
import PhoneAgentCore

/// Extra gate for personal reads inside PhoneAgent. Group/tool settings stay
/// authoritative. Task grants never survive a restart, revision or model route
/// change. Lasting grants contain only an opaque connection ID, never a key.
@MainActor enum PhoneServiceAccess {
    private static var temporary = [AgentReadGrant]()
    static let statusSource = "iPhone · Gmail-adgang"
    static let helpSource = "iPhone · Funktioner"

    /// Both chat screens answer these locally, without reading user data.
    static func localHelp(_ text: String, owner: UUID, includeAccountStatus: Bool) -> (source: String, reply: String)? {
        if AgentToolDiscovery.asksAboutCalendarTools(text) {
            guard PhoneAgentToolAccess.allowed("calendar_list", owner: owner) else {
                return (helpSource, "Kalender er slået fra for denne AI. Jeg har ikke åbnet din kalender.")
            }
            let create = PhoneAgentToolAccess.allowed("calendar_create", owner: owner)
            return (helpSource, "Med din tilladelse kan jeg vise dagens aftaler eller tjekke en bestemt dag." +
                (create ? " Jeg kan også foreslå en ny aftale, som du godkender, før den gemmes." : "") +
                " Jeg har ikke åbnet din kalender.")
        }
        guard includeAccountStatus else { return nil }
        if ChatRequestPolicy.asksAboutWeb(text) { return (helpSource, AgentInternetTools.webStatus(owner: owner)) }
        if AgentMailEvidence.asksForAccessStatus(text) { return (statusSource, gmailStatus(owner: owner)) }
        return nil
    }

    /// A snapshot of local configuration for this owner only. No account IDs,
    /// provider checks, mail reads, grants or resumption of a pending task.
    static func gmailStatus(owner: UUID) -> String {
        let direct = PhoneDirectStore.shared.gmailAccounts
        let key = AgentInternetTools.phoneAvailable
        let configured = !direct.isEmpty || key
        let searchable = PhoneAgentToolAccess.allowed("mail_find", owner: owner)
        let canRead = PhoneAgentToolAccess.allowed("mail_read", owner: owner)
        let account = saved(owner, .gmail)?.account
        let known = account.map { id in
            id.hasPrefix("google-") ? direct.contains { $0.id == id } : key
        } ?? false
        let answer: String
        if !searchable {
            answer = "Mailsøgning er slået fra for denne AI. Du kan ændre det under Værktøjer og adgang → Mail."
        } else if !configured {
            answer = "Der er ikke sat en Gmail-forbindelse op på denne iPhone. Vælg »Forbind Gmail« nedenfor."
        } else if known {
            answer = "Denne AI har gemt tilladelse til at søge i Gmail på iPhone. Kontoen bliver kontrolleret ved næste opslag."
        } else if hasTemporary(owner, .gmail) {
            answer = "Denne AI har kun midlertidig adgang i en igangværende opgave. En ny opgave kræver din tilladelse."
        } else if direct.isEmpty {
            answer = "Composio er sat op på iPhone. Jeg kan ikke bekræfte en aktiv Gmail-konto ud fra de lokale oplysninger. Denne AI har ingen fast læseadgang."
        } else {
            answer = "Gmail er sat op på iPhone, men denne AI har ingen fast læseadgang. Ved næste opslag vælger du konto og godkender læsning."
        }
        var lines = [answer, "Jeg har kun tjekket indstillingerne på iPhone. Ingen mails er hentet."]
        if searchable && configured {
            if !canRead { lines.append("Læsning af selve mailteksten er slået fra.") }
            lines.append("Spørg fx »Er der mails, jeg skal tage stilling til?« for at tjekke indbakken.")
        }
        return lines.joined(separator: "\n\n")
    }

    static let missingMailbox = "Forbind Gmail på iPhone for at fortsætte. Ingen beskeder er læst."
    enum MailboxIssue: CaseIterable {
        case tools, connection, permission

        var title: String {
            switch self {
            case .tools: return "Værktøjer og adgang"
            case .connection: return "Forbind Gmail"
            case .permission: return "Giv adgang til Gmail"
            }
        }
        var message: String {
            switch self {
            case .tools: return "Mailsøgning er slået fra for denne AI. Åbn »\(title)«, og se dine valg under Mail."
            case .connection: return "Forbind din Gmail-konto her i chatten. Opgaven venter, og jeg har endnu ikke tjekket din mail."
            case .permission: return "Jeg venter på din tilladelse til at læse Gmail. Giv adgang her, så fortsætter jeg med samme opgave."
            }
        }
        var steps: String {
            switch self {
            case .tools: return "Tryk på »\(title)«. Under Mail kan du tillade gruppen og vælge mailsøgning. Åbn derefter »Se opgave« og fortsæt."
            case .connection: return "Tryk på »\(title)«. Forbind din konto via Google eller Composio, vælg kontoen og giv læseadgang til denne opgave. Del aldrig nøgler i chatten."
            case .permission: return "Tjek kontoen nedenfor. Tryk på »Læs Gmail og fortsæt« for at give adgang kun til denne opgave. Under »Vælg konto og adgang« kan du ændre dit valg."
            }
        }

        var status: String {
            switch self {
            case .tools: return "Jeg har ikke kunnet tjekke din mail endnu. Mailsøgning er slået fra for denne AI."
            case .connection: return "Jeg har endnu ikke tjekket din mail. Forbind Gmail nedenfor for at fortsætte."
            case .permission: return "Jeg afventer stadig læseadgang. Når du giver den nedenfor, fortsætter jeg med dit oprindelige spørgsmål."
            }
        }
    }

    static func mailboxIssue(_ task: AgentRecord) -> MailboxIssue? {
        guard mailboxLookup(task) else { return nil }
        if !PhoneAgentToolAccess.allowed("mail_find", owner: task.owner) { return .tools }
        if !AgentInternetTools.phoneMailAvailable { return .connection }
        return existing(task, .gmail) == nil ? .permission : nil
    }

    static func waitingForMailbox(_ task: AgentRecord) -> Bool {
        guard task.state == .needsHelp || task.state == .paused,
              !task.executing, task.approved == nil,
              task.message == missingMailbox || task.message.hasPrefix("Denne AI mangler læseadgang til Gmail.") ||
              task.message.hasPrefix("Composio er ikke sat op på denne iPhone.") ||
              task.message.hasPrefix("Tryk på »Forbind Gmail«. Vælg »Brug Composio-nøgle«") ||
              task.message.hasPrefix("Tryk på »Giv adgang til Gmail« og så »Kontrollér konto«. ") ||
              MailboxIssue.allCases.contains(where: {
                  task.message == $0.message || task.message == $0.steps || task.message == $0.status
              }) else { return false }
        return mailboxLookup(task)
    }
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

    static func revokeMailbox(_ id: String) {
        removeMailboxGrants { $0 == id }
    }

    static func revokeComposioMailboxes() {
        removeMailboxGrants { !$0.hasPrefix("google-") }
    }

    private static func removeMailboxGrants(where matches: (String) -> Bool) {
        for owner in owners {
            let stored = saved(owner, .gmail)?.account.map(matches) == true
            let count = temporary.count
            temporary.removeAll { $0.owner == owner && $0.service == .gmail && $0.account.map(matches) == true }
            if stored { UserDefaults.standard.removeObject(forKey: key(owner, .gmail)) }
            if stored || count != temporary.count { PhoneAgentCoordinator.shared.stopReading(.gmail, owner: owner) }
        }
    }

    static func hasTemporary(_ owner: UUID, _ service: AgentReadService) -> Bool {
        temporary.contains { $0.owner == owner && $0.service == service }
    }

    static func existing(_ task: AgentRecord, _ service: AgentReadService) -> AgentReadGrant? {
        let prior = temporary.last { $0.taskID == task.id && $0.service == service }
        for grant in [prior, saved(task.owner, service)].compactMap({ $0 }) {
            if service == .gmail, let account = grant.account {
                if account.hasPrefix("google-") {
                    guard task.pending?.tool != "parcel_status",
                          PhoneDirectStore.shared.gmailAccounts.contains(where: { $0.id == account }) else { continue }
                } else if !AgentInternetTools.phoneAvailable { continue }
            }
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

    static func grantForResume(_ task: AgentRecord, service: AgentReadService, account: String?,
                               persistent: Bool, resume: () -> Bool) throws {
        let storageKey = key(task.owner, service)
        let original = UserDefaults.standard.data(forKey: storageKey)
        let previous = temporary
        try grant(task, service: service, account: account, persistent: persistent)
        guard resume() else {
            temporary = previous
            if persistent { UserDefaults.standard.set(original, forKey: storageKey) }
            throw PhoneAgentError.invalid("Opgaven kunne ikke fortsætte. Åbn opgaven og prøv igen.")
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

    /// Only prompt for setup on a fresh, explicit lookup.
    static func mailboxLookup(_ task: AgentRecord) -> Bool {
        guard task.owner != VillageBot.lumiID, task.pending == nil, !task.hasUncertainChange,
              task.isSharedExcerpt != true, task.readOnlyTurn != true, task.contextOnlyTurn != true,
              task.hasSharedFile != true, task.photoInput == nil, task.messageNotes?.isEmpty != false,
              !task.hasIndexedFilePassages, task.receipts.isEmpty,
              task.clarifications.isEmpty, (task.revision ?? 0) == 0,
              !PhoneConnectionRules.outlookOnly(task.goal), AgentMailEvidence.requestsLookup(task.goal),
              let spec = PhoneAgentTools.specs.first(where: { $0.name == "mail_find" }),
              !AgentToolDiscovery.scoped([spec], for: task).isEmpty else { return false }
        return true
    }

    static func eligible(_ task: AgentRecord) -> AgentReadService? {
        guard task.state == .needsHelp || task.state == .paused,
              !task.hasUncertainChange, !task.executing, task.approved == nil,
              task.isSharedExcerpt != true, task.owner != VillageBot.lumiID else { return nil }
        if waitingForMailbox(task), PhoneAgentToolAccess.allowed("mail_find", owner: task.owner) { return .gmail }
        guard let call = task.pending, let service = AgentReadService(tool: call.tool),
              !task.receipts.contains(where: { $0.id == call.id }),
              PhoneAgentToolAccess.allowed(call.tool, owner: task.owner) else { return nil }
        return service
    }
}
