import Foundation

/// Scope for reads in the phone task executor. Always intersect with the
/// owner's tool policy and iOS permission. Never authorizes a write.
public enum AgentReadService: String, Codable, CaseIterable, Sendable {
    case gmail, calendar, reminders, contacts

    public init?(tool: String) {
        switch tool {
        case "mail_find", "mail_read", "parcel_status": self = .gmail
        case "calendar_list": self = .calendar
        case "reminder_list": self = .reminders
        case "contacts_find": self = .contacts
        default: return nil
        }
    }

    public var title: String {
        switch self {
        case .gmail: "Gmail"
        case .calendar: "Kalender"
        case .reminders: "Påmindelser"
        case .contacts: "Kontakter"
        }
    }
}

public struct AgentReadGrant: Codable, Equatable, Sendable {
    public let owner: UUID
    public let service: AgentReadService
    public let account: String?
    public let taskID: UUID?
    public let revision: Int?
    public let provider: String?

    public init?(service: AgentReadService, owner: UUID, account: String?, taskID: UUID?,
                 revision: Int?, provider: String?) {
        guard (taskID == nil) == (revision == nil) else { return nil }
        if service == .gmail {
            guard let account, !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  account.count <= 256, !account.contains("\n") else { return nil }
        } else if account != nil { return nil }
        self.owner = owner
        self.service = service
        self.account = account
        self.taskID = taskID
        self.revision = revision
        self.provider = provider
    }

    public func matches(owner: UUID, service: AgentReadService, taskID: UUID,
                        revision: Int, provider: String?, account: String?) -> Bool {
        guard self.owner == owner, self.service == service, self.provider == provider,
              self.account == account, (service == .gmail) == (account != nil) else { return false }
        if let scope = self.taskID { return scope == taskID && self.revision == revision }
        return self.revision == nil
    }
}

/// A pre-execution interrupt: no call has left the phone. Unlike a bad tool
/// argument, preserve this precise proposal instead of asking the LLM again.
public struct AgentServiceRequired: LocalizedError, Sendable {
    /// Only meaningful while the immediately preceding task is waiting for Gmail.
    /// A status question can redisplay a grant, never authorize one.
    public static func asksForMailStatus(_ message: String) -> Bool {
        guard message.utf8.count <= 120 else { return false }
        return message.trimmingCharacters(in: .whitespacesAndNewlines).range(
            of: #"(?i)^(?:(?:var|er|kom) der (?:noget )?nyt(?: i (?:min )?(?:gmail|indbakke))?|(?:fandt|finder) du (?:noget|noget nyt)|har du (?:fundet noget|tjekket(?: den)?)|noget nyt|any (?:news|updates?))\s*[?.!]*$"#,
            options: .regularExpression) != nil
    }

    /// Only meaningful while the immediately preceding task awaits access.
    public static func asksForHelp(_ message: String) -> Bool {
        let value = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 180 else { return false }
        if value.allSatisfy({ $0 == "?" }) { return true }
        let pattern = #"(?i)^(?:hvordan(?: (?:gør jeg(?: det)?|(?:kan |skal )?jeg gøre det|(?:giver|tillader|åbner|forbinder|tilslutter|aktiverer) jeg (?:dig |den |min )?(?:adgang|gmail|det)|(?:kan |skal )jeg give (?:dig )?adgang))?|hvor(?:dan)? (?:skal jeg trykke|trykker jeg|finder jeg det|giver jeg (?:dig )?adgang)|hvad (?:gør jeg|skal jeg gøre)(?: nu)?|how(?: (?:do|can) i (?:do (?:that|it)|give (?:you )?access|connect gmail))?)(?: til (?:min )?(?:gmail|(?:e[-‑]?)?mail|indbakke))?[?!.]*$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    public let service: AgentReadService
    public init(_ service: AgentReadService) { self.service = service }
    public var errorDescription: String? { "Giv adgang til \(service.title) for at fortsætte det gemte trin." }
}
