import Foundation

enum AgentGmailCleanupIntent {
    static func matches(_ value: String) -> Bool {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let action = #"\b(?:ryd(?:de)?\s+op|oprydning|arkiv[eé]r(?:e)?|arkivering|slet(?:te)?|clean\s+up|archive|delete|fjern(?:e)?)\b"#
        let mail = #"\b(?:gmail|mails?|e-?mails?|indbakke(?:n)?|nyhedsbreve?|reklamemails?|inbox|newsletters?)\b"#
        let negative = #"\b(?:(?:ikke|aldrig|don't|do not)\s+(?:ryd|arkiv|slet|fjern|delete|archive|clean)|(?:slet|fjern|arkiv[eé]r)\s+ikke)"#
        return text.range(of: action, options: .regularExpression) != nil &&
            text.range(of: mail, options: .regularExpression) != nil &&
            text.range(of: negative, options: .regularExpression) == nil
    }
}

enum AgentPhoneGmailCleanup {
    enum Age: Int, CaseIterable, Identifiable {
        case thirtyDays = 30, ninetyDays = 90, oneYear = 365
        var id: Int { rawValue }
        var title: String { rawValue == 365 ? "1 år" : "\(rawValue) dage" }
        var query: String {
            "in:inbox is:read category:promotions older_than:\(rawValue)d -is:starred -is:important"
        }
    }

    struct Scope: Equatable {
        let accountID: String
        let address: String
    }

    struct Target: Equatable {
        let id: String
        let threadID: String?
    }

    enum Result: String, Equatable {
        case archived, alreadyArchived, protected, inInbox, cannotRead, cannotRecord, uncertain, notProcessed

        var title: String {
            switch self {
            case .archived: "Arkiveret og kontrolleret"
            case .alreadyArchived: "Allerede uden for indbakken"
            case .protected: "Bevaret · status ændret"
            case .inInbox: "Stadig i indbakken"
            case .cannotRead: "Kunne ikke kontrolleres · ingen ændring sendt"
            case .cannotRecord: "Status kunne ikke gemmes · ingen ændring sendt"
            case .uncertain: "Arkivering sendt · resultat ukendt"
            case .notProcessed: "Ikke behandlet"
            }
        }
    }

    enum Failure: LocalizedError {
        case accountChanged, selection, unavailable, active

        var errorDescription: String? {
            switch self {
            case .accountChanged: "Gmail-kontoen har ændret sig. Hent en ny liste, før du arkiverer."
            case .selection: "Vælg mails fra den aktuelle liste."
            case .unavailable: "Gmail-forbindelsen giver ikke adgang til arkivering. Du kan stadig åbne mailene i Gmail."
            case .active: "Der kører allerede en oprydning. Vent, til den er færdig."
            }
        }
    }

    struct MessageState {
        let threadID: String
        let labels: Set<String>
        var inInbox: Bool { labels.contains("INBOX") }
        var outsideInbox: Bool { !inInbox && labels.isDisjoint(with: ["SPAM", "TRASH"]) }
        var canArchive: Bool {
            inInbox && labels.contains("CATEGORY_PROMOTIONS")
                && labels.isDisjoint(with: ["UNREAD", "STARRED", "IMPORTANT", "DRAFT", "SENT", "SPAM", "TRASH"])
        }
    }

    static func messageState(_ output: [String: Any], target: Target) -> MessageState? {
        let row = AgentInternetPayload.object(output)
        guard AgentInternetPayload.identifier(row["id"] ?? row["messageId"]) == target.id,
              let thread = AgentInternetPayload.identifier(row["threadId"] ?? row["thread_id"]),
              target.threadID == nil || target.threadID == thread,
              let labels = (row["labelIds"] ?? row["label_ids"]) as? [String], labels.count <= 200,
              labels.allSatisfy({ AgentInternetPayload.identifier($0) != nil }) else { return nil }
        return .init(threadID: thread, labels: Set(labels))
    }

    // Only the IDs of writes without verification are persisted, with no email text.
    struct Journal {
        var root = AgentWorkspace.root.appendingPathComponent("MailCleanupPending", isDirectory: true)

        func load(_ scope: Scope) throws -> Set<String> {
            let path = try file(scope)
            guard FileManager.default.fileExists(atPath: path.path) else { return [] }
            return try JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: path))
        }

        func save(_ ids: Set<String>, scope: Scope) throws {
            let path = try file(scope)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(ids).write(to: path, options: .atomic)
        }

        private func file(_ scope: Scope) throws -> URL {
            guard let id = AgentInternetPayload.identifier(scope.accountID) else { throw Failure.accountChanged }
            return root.appendingPathComponent(id + ".json", isDirectory: false)
        }
    }

    @MainActor static func archive(_ targets: [Target], scope: Scope, journal: Journal,
                                   read: @MainActor (String) async throws -> [String: Any],
                                   removeInbox: @MainActor (String) async throws -> Void) async throws -> [String: Result] {
        let ids = Set(targets.map(\.id))
        guard (1...12).contains(targets.count), ids.count == targets.count,
              targets.allSatisfy({ AgentInternetPayload.identifier($0.id) != nil }) else { throw Failure.selection }
        var pending = try journal.load(scope)
        var outcomes = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, Result.notProcessed) })
        for target in targets {
            guard !Task.isCancelled else { break }
            let previous = pending.contains(target.id)
            guard let current = try? await read(target.id), let before = messageState(current, target: target),
                  !Task.isCancelled else {
                if !Task.isCancelled { outcomes[target.id] = previous ? .uncertain : .cannotRead }
                break
            }
            if previous {
                // A fresh read may resolve an uncertain write. This approval never sends it again.
                pending.remove(target.id)
                outcomes[target.id] = before.outsideInbox ? .alreadyArchived : before.canArchive ? .inInbox : .protected
                do { try journal.save(pending, scope: scope) } catch { break }
                continue
            }
            if before.outsideInbox { outcomes[target.id] = .alreadyArchived; continue }
            guard before.canArchive else { outcomes[target.id] = .protected; continue }

            pending.insert(target.id)
            do { try journal.save(pending, scope: scope) }
            catch { outcomes[target.id] = .cannotRecord; break }
            outcomes[target.id] = .uncertain
            do { try await removeInbox(target.id) }
            catch {
                // The write might have reached Gmail even though its response was lost.
            }
            guard !Task.isCancelled,
                  let response = try? await read(target.id),
                  !Task.isCancelled,
                  let after = messageState(response, target: .init(id: target.id, threadID: before.threadID)),
                  after.outsideInbox else { break }
            pending.remove(target.id)
            outcomes[target.id] = .archived
            do { try journal.save(pending, scope: scope) } catch { break }
        }
        return outcomes
    }

    static func gmailURL(conversationID: String, account: String) -> URL? {
        guard let id = AgentInternetPayload.identifier(conversationID),
              let address = AgentPhoneMail.address(account),
              var components = URLComponents(string: "https://mail.google.com/mail/") else { return nil }
        components.queryItems = [.init(name: "authuser", value: address)]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components.fragment = "all/" + id
        return components.url
    }
}

struct AgentGmailCleanupJob: Decodable, Identifiable {
    struct Message: Decodable, Identifiable {
        let id, subject, sender, state, note: String
        let labels, reasons: [String]

        var protected: Bool { state == "protected" }
        var stateTitle: String {
            switch state {
            case "ready": "Klar til at vælge"
            case "protected": "Bevares"
            case "applied": "Kontrolleret hos Gmail"
            case "restored": "Tilbage i indbakken"
            case "skipped": "Sprunget over"
            case "uncertain": "Status skal kontrolleres"
            default: "Skal prøves igen"
            }
        }
    }

    let id, botID: UUID
    let revision: Int
    let mode, query, state, receipt: String
    let created: Double
    let messages: [Message]
    let selected: [String]
    let hasMore: Bool
    let counts: [String: Int]
    let undoRequested: Bool?

    var verifiedCount: Int { counts[undoRequested == true ? "restored" : "applied", default: 0] }
    var canUndo: Bool {
        !selected.isEmpty && state != "restored" && messages.contains {
            ["applied", "uncertain", "failed"].contains($0.state)
        }
    }
    var needsAttention: Bool { state == "partial" }
    var title: String {
        switch state {
        case "preview": "Se listen før du godkender"
        case "complete": "Oprydningen er kontrolleret"
        case "restored": "Mails er tilbage i indbakken"
        default: "Nogle mails mangler at blive kontrolleret"
        }
    }
}
