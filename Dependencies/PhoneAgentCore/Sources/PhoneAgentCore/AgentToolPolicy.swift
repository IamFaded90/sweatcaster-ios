import Foundation

/// One snapshot for one owner. Like Kilde's AgentVaerktoej.antalAktive and
/// Kode/02's disabledTools, keep individual choices when toggling a whole group.
public struct AgentToolPolicy: Sendable {
    public enum Location: String, Sendable {
        case local = "iPhone"
        case internet = "Internet"
        case mailbox = "Internet · Gmail"
    }

    public static let groups = ["Filer", "Hukommelse", "Kalender", "Påmindelser", "Kontakter", "Web", "Mail", "Pages", "Opfølgning", "Forbindelser"]

    public static func group(_ name: String) -> String? {
        switch name {
        case "workspace_list", "workspace_read", "source_read", "source_search", "receipt_read", "document_create", "run_javascript": "Filer"
        case "memory_search", "memory_remember", "task_recall": "Hukommelse"
        case "calendar_list", "calendar_create": "Kalender"
        case "reminder_list", "reminder_create": "Påmindelser"
        case "contacts_find": "Kontakter"
        case "web_search", "web_read", "card_identity", "card_sales": "Web"
        case "mail_find", "mail_read", "parcel_status", "parcel_follow": "Mail"
        case "list_pages", "get_page", "create_page", "update_page", "set_page_schedule": "Pages"
        case "follow_up": "Opfølgning"
        case "connected_read": "Forbindelser"
        default: nil
        }
    }

    public static func location(_ name: String) -> Location {
        switch name {
        case "web_search", "web_read", "connected_read": .internet
        case "mail_find", "mail_read", "parcel_status", "parcel_follow": .mailbox
        default: .local
        }
    }

    /// A combined tool must not restore a narrower permission the owner revoked.
    private static let required: [String: [String]] = [
        "workspace_read": ["workspace_list"],
        "source_search": ["source_read"],
        "run_javascript": ["document_create"],
        "calendar_create": ["calendar_list"],
        "reminder_create": ["reminder_list"],
        "mail_read": ["mail_find"],
        "parcel_status": ["mail_find", "mail_read"],
        "parcel_follow": ["mail_find", "mail_read", "parcel_status"],
        "update_page": ["get_page"],
        "create_page": ["list_pages"],
        "set_page_schedule": ["get_page", "update_page"]
    ]

    public let deniedGroups: Set<String>
    public let deniedTools: Set<String>
    public init(deniedGroups: Set<String>, deniedTools: Set<String>) {
        self.deniedGroups = deniedGroups
        self.deniedTools = deniedTools
    }

    public func dependenciesOff(_ name: String) -> [String] {
        (Self.required[name] ?? []).filter(deniedTools.contains)
    }

    public func allows(_ name: String) -> Bool {
        guard let group = Self.group(name) else {
            return ["tool_help", "date", "calculator"].contains(name)
        }
        return !deniedGroups.contains(group) && !deniedTools.contains(name) && dependenciesOff(name).isEmpty
    }

    public func catalog(_ specs: [AgentToolSpec], web: Bool, mail: Bool) -> [AgentToolSpec] {
        specs.filter { spec in
            guard allows(spec.name) else { return false }
            switch Self.location(spec.name) {
            case .local: return true
            case .internet: return spec.name == "connected_read" || web
            case .mailbox: return mail
            }
        }
    }
}

/// Project the existing journal for this answer. Never promote a search snippet
/// to a read or trust links generated in the assistant's free-form response.
public struct AgentWebEvidence: Sendable {
    public let read: [String]
    public let foundOnly: [String]

    public static func readURL(_ receipt: AgentReceipt, in task: AgentRecord) -> String? {
        guard receipt.tool == "web_read", receipt.verified, !receipt.changesData,
              !task.deletedResults.contains(receipt.id),
              let call = task.calls.first(where: { $0.id == receipt.id && $0.tool == receipt.tool }),
              let object = try? JSONDecoder().decode([String:String].self, from: Data(receipt.output.utf8)),
              let url = object["url"], url == call.input,
              let text = object["text"], !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return url
    }

    public init(task: AgentRecord, owner: UUID) {
        let entries = task.evidenceReceipts(owner: owner)
        var seen = Set<String>()
        read = entries.compactMap { Self.readURL($0, in: task) }.filter { seen.insert($0).inserted }
        foundOnly = entries.filter { $0.tool == "web_search" }
            .flatMap { $0.sourceURLs ?? [] }.filter { seen.insert($0).inserted }
    }
}
