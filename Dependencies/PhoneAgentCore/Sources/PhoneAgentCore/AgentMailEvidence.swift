import Foundation

/// A read-only message selection is scoped to the account that returned it.
/// Display text is untrusted; only the structured IDs establish that selection.
public struct AgentMailEvidence: Codable, Sendable {
    public let accountID: String
    public let messageIDs: [String]
    public let threadIDs: [String]?
    public let messageThreads: [String: String]?
    public let summary: String
    // Set only by the account adapter using structured header fields. No
    // additional personal details, message bodies or prompt-derived IDs.
    public var matchedPair: Bool? = nil
    public init(accountID: String, messageIDs: [String], summary: String, threadIDs: [String]? = nil, messageThreads: [String:String]? = nil) {
        self.accountID = accountID; self.messageIDs = messageIDs; self.summary = summary; self.threadIDs = threadIDs
        self.messageThreads = messageThreads
    }
    public static func requested(in text: String) -> Bool {
        let pattern = #"(?<![\w@.+-])(?:g?mail(?:s|en|ene|tråd(?:en|e|ene)?|korrespondance)?|e[-‑]?mail(?:s|en|ene|tråd(?:en|e|ene)?)?|indbakke(?:n)?|inbox|korrespondance(?:n)?|brevveksling(?:en)?|correspondence\s+with)(?![\w@+-]|\.\w)"#
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Intent for routing and access guidance only. The tool policy, account
    /// binding and explicit service grant are still checked at dispatch.
    public static func requestsLookup(_ text: String) -> Bool {
        guard text.utf8.count <= 4_000, requested(in: text),
              text.range(of: #"(?i)[«»“”‘’"'\n]|\b(?:ikke|aldrig|uden|don.t|never|not|without|vedhæft\w*|vedlagte|indsat\w*|nedenstående|attached|pasted|skriv\w*|udkast\w*|formul[eé]r\w*|oversæt\w*|omskriv\w*|draft|compose|write|translate|hvordan|how|adgang|access|(?:denne|følgende|this|following) (?:e[-‑]?)?mail)\b"#, options: .regularExpression) == nil else { return false }
        let action = #"(?i)\b(?:læs(?:e)?|find(?:e)?|gennemgå|gennemse|tjek(?:ke)?|hent(?:e)?|søg(?:e)?|åbn(?:e)?|vis(?:e)?|read|check|fetch|search|show)\b"#
        let question = #"(?i)\b(?:(?:min|mine|den|de|my|the)\s+(?:\d+\s+)?(?:seneste|sidste|nyeste|nye|ulæste|latest|last|newest|unread)\s+(?:e[-‑]?)?mails?|(?:har jeg|hvad er der|hvad står der|hvem har|have i|what.s in)\b.{0,60}\b(?:indbakke\w*|gmail|inbox|(?:e[-‑]?)?mails?))\b"#
        return text.range(of: action, options: .regularExpression) != nil ||
            text.range(of: question, options: .regularExpression) != nil
    }
    public static func boundAccount(in task: AgentRecord) throws -> String? {
        let accounts = Set(task.receipts.compactMap { receipt -> String? in
            guard receipt.tool == "mail_find", receipt.verified,
                  let result = try? JSONDecoder().decode(Self.self, from: Data(receipt.output.utf8)),
                  !result.accountID.isEmpty else { return nil }
            return result.accountID
        })
        guard accounts.count <= 1 else { throw PhoneAgentError.invalid("Opgaven indeholder flere mailkonti. Start en ny opgave med den ønskede konto.") }
        return accounts.first
    }
    public static func referencesThread(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(?:[\p{L}-]*tråd(?:en|e|ene)?|korrespondance(?:n)?|brevveksling(?:en)?|thread)\b"#, options: .regularExpression) != nil
    }

    static func structuredReference(_ fields: [String: Any]) -> String? {
        guard fields.count == 1 else { return nil }
        if let message = fields["id"] as? String { return message }
        guard let value = (fields["thread"] ?? fields["threadID"]) as? String else { return nil }
        let id = value.hasPrefix("thread:") ? String(value.dropFirst(7)) : value
        guard !id.isEmpty, id.count <= 193, id.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        return "thread:" + id
    }

    private static func pairRequested(_ task: AgentRecord) -> Bool {
        guard task.editKind == nil,
              task.goal.range(of: #"(?i)^\s*(?:(?:kan|vil) du (?:lige )?|please )?(?:find|hent|læs|åbn|sammenhold|sammenlign|gennemgå|tjek|read|open|compare)\s+(?:begge(?: de)?(?: to)?|de to|both(?: of the)?|the two)\s+(?:e[-‑]?)?mails\b"#,
                              options: .regularExpression) != nil else { return false }
        return true
    }

    private static func pairFilter(_ task: AgentRecord) -> (sender: String, topic: String)? {
        guard pairRequested(task), permitsMailboxAccess(task), task.clarifications.isEmpty,
              task.isSharedExcerpt != true, task.readOnlyTurn != true, task.contextOnlyTurn != true,
              task.hasSharedFile != true, task.photoInput == nil,
              task.goal.range(of: #"(?i)\b(?:ikke|aldrig|uden|undtagen|kun (?:én|en|den|emne\w*|overskrift\w*|titl\w*|afsender\w*|metadata)|except|never|not|don.t|without|only (?:one|subjects?|titles?|headers?|metadata))\b"#,
                              options: .regularExpression) == nil,
              let sender = try? explicitCorrespondent(in: task.goal) else { return nil }
        let marker = #"(?i)\bmails\s+(?:fra|from)\s+"# + NSRegularExpression.escapedPattern(for: sender)
            + #"\s+(?:om|about|regarding)\s+"#
        guard let span = task.goal.range(of: marker, options: .regularExpression),
              let topic = explicitTopic(in: "mailen om " + String(task.goal[span.upperBound...])) else { return nil }
        return (sender, topic)
    }

    public mutating func confirmPair(in task: AgentRecord, headers: [(id: String, sender: String, subject: String)]) {
        matchedPair = nil
        guard let filter = Self.pairFilter(task), headers.count == 2, headers.map(\.id) == messageIDs,
              Set(messageIDs).count == 2, headers[0].sender == headers[1].sender,
              headers.allSatisfy({ $0.subject.trimmingCharacters(in: .whitespacesAndNewlines)
                  .caseInsensitiveCompare(filter.topic) == .orderedSame }) else { return }
        let sender = headers[0].sender.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = String(sender.prefix { $0 != "<" }).trimmingCharacters(in: .whitespacesAndNewlines)
        guard sender.caseInsensitiveCompare(filter.sender) == .orderedSame ||
              (sender.hasSuffix(">") && display.caseInsensitiveCompare(filter.sender) == .orderedSame) else { return }
        matchedPair = true
    }

    static let ambiguousPair = "Jeg kan ikke knytte præcis to mails til samme afsender og emne. Angiv afsender og emne, eller del de to mails direkte."

    // The pair is a closed set. An explicit request for two messages never
    // authorizes expanding either ID to a conversation or using older hits.
    private static func pairIDs(_ task: AgentRecord) -> [String]? {
        guard pairFilter(task) != nil else { return nil }
        let searches = task.currentReceipts.filter { $0.tool == "mail_find" && $0.verified && !task.deletedResults.contains($0.id) }
        guard searches.count == 1, let hit = searches.first,
              let found = try? JSONDecoder().decode(Self.self, from: Data(hit.output.utf8)),
              found.matchedPair == true, found.messageIDs.count == 2, Set(found.messageIDs).count == 2,
              found.messageIDs.allSatisfy({ id in
                  id.range(of: #"^[a-zA-Z0-9_-]{1,200}$"#, options: .regularExpression) != nil &&
                  (try? account(for: id, task: task)) == found.accountID
              }) else { return nil }
        return found.messageIDs
    }

    private static func unreadPair(_ task: AgentRecord) -> [String]? {
        guard let ids = pairIDs(task) else { return nil }
        let reads = Set(task.currentReceipts.filter {
            $0.tool == "mail_read" && $0.verified && $0.completeMailThreadID == nil && !task.deletedResults.contains($0.id)
        }.map(\.id))
        let seen = Set(task.calls.filter { $0.tool == "mail_read" && reads.contains($0.id) }.map(\.input))
        return ids.filter { !seen.contains($0) }
    }

    static func secondMessage(_ task: AgentRecord) -> String? {
        guard task.pending == nil, task.approved == nil, !task.hasUncertainChange,
              task.rejectedCalls?.isEmpty != false, task.currentReceipts.last?.tool == "mail_read",
              task.currentReceipts.allSatisfy({ $0.verified && !$0.changesData && !task.deletedResults.contains($0.id) }),
              let remaining = unreadPair(task), remaining.count == 1 else { return nil }
        return remaining.first
    }

    public static func selection(for raw: String, task: AgentRecord) throws -> String {
        let input: String
        if raw.hasPrefix("{") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
                  let reference = structuredReference(object) else { throw PhoneAgentError.invalid("Vælg ét mail- eller tråd-ID fra mail_find.") }
            input = reference
        } else { input = raw }
        if pairRequested(task) {
            guard pairIDs(task)?.contains(input) == true else { throw PhoneAgentError.invalid(ambiguousPair) }
            return input
        }
        if !input.hasPrefix("thread:"), referencesThread(task.userRequest) {
            let matching = Set(task.receipts.compactMap { receipt -> String? in
                guard receipt.tool == "mail_find", receipt.verified, !task.deletedResults.contains(receipt.id),
                      let result = try? JSONDecoder().decode(Self.self, from: Data(receipt.output.utf8)),
                      result.messageIDs.contains(input) else { return nil }
                return result.messageThreads?[input]
            })
            if matching.count == 1, let id = matching.first {
                _ = try account(for: "thread:" + id, task: task)
                return "thread:" + id
            }
        }
        if !input.hasPrefix("thread:"), referencesThread(task.userRequest),
           (try? account(for: "thread:" + input, task: task)) != nil { return "thread:" + input }
        _ = try account(for: input, task: task)
        return input
    }

    /// Once the agent searches the mailbox for a thread, a list of subjects or a
    /// single message is insufficient. Offline work on a user-supplied transcript
    /// does not require a connection or a mailbox search.
    static func unfinishedSource(in task: AgentRecord) -> String? {
        if pairRequested(task), permitsMailboxAccess(task), task.readOnlyTurn != true {
            guard let missing = unreadPair(task) else { return ambiguousPair }
            return missing.isEmpty ? nil : "Læs begge bekræftede mails hver for sig, inden du leverer."
        }
        guard referencesThread(task.userRequest), task.readOnlyTurn != true else { return nil }
        let live = task.receipts.filter { $0.verified && !task.deletedResults.contains($0.id) }
        guard let found = live.last(where: { $0.tool == "mail_find" }) else {
            return expectsConnectedThread(task) ? "Læs den omtalte mailtråd på den godkendte konto, før du skriver svaret." : nil
        }
        let selection = try? JSONDecoder().decode(Self.self, from: Data(found.output.utf8))
        if selection?.messageIDs.isEmpty == true {
            return "Ingen mail matchede. Prøv mail_find med et andet kort emneord eller afsenderen fra brugerens besked. Et bilags ordrenummer står ikke altid i mailen. Bliv på samme konto."
        }
        guard live.contains(where: { item in
            guard item.tool == "mail_read", let id = item.completeMailThreadID,
                  selection?.threadIDs?.contains(id) == true else { return false }
            return (try? account(for: "thread:" + id, task: task)) != nil
        }) else { return "Læs den valgte tråd med mail_read og thread:<id> fra mail_find. Et søgeresultat eller en enkelt mail beviser ikke hele tråden. Hvis den ikke kan læses, så oplys begrænsningen." }
        let requiresAttachment = task.userRequest.range(of: #"(?i)\b(?:bilag(?:et)?|vedhæftede?\s+fil|følgesed(?:del|len)|attachment)\b"#, options: .regularExpression) != nil
        if requiresAttachment, task.nextUnreadFileOffset != nil { return "Læs det resterende delte bilag før levering." }
        if requiresAttachment, !live.contains(where: { $0.tool == "workspace_read" || ($0.tool == "source_read" && (task.hasSharedFile == true || task.photoInput != nil)) }) {
            return "Læs også det tilhørende bilag med source_read eller workspace_read. Hvis det ikke er tilgængeligt, så bed om filen."
        }
        return nil
    }

    /// Run this again at tool dispatch. Mentioning an attached email or prohibiting
    /// a mailbox lookup must not grant the model a live mailbox read.
    public static func permitsMailboxAccess(_ task: AgentRecord) -> Bool {
        guard requested(in: task.userRequest) else { return false }
        let supplied = #"(?i)\b(?:vedhæft\w*|vedlagte|nedenstående|indsat\w*|delte|uploaded|attached|pasted)\s+(?:(?:fil|dokument)\s+med\s+)?(?:mail\w*|korrespondance\w*|tråd\w*|thread)\b"#
        let offline = #"(?i)\b(?:uden (?:adgang til )?(?:(?:min|mit) )?(?:gmail|indbakke\w*)|(?:brug|læs|åbn|søg|kig|slå) ikke (?:op )?(?:i )?(?:min )?(?:gmail|indbakke\w*|mail\w*)|(?:do not|don't|never) (?:access|read|open|search|use) (?:my |the )?(?:mailbox|gmail|inbox))\b"#
        if task.userRequest.range(of: offline, options: .regularExpression) != nil { return false }
        let direct = #"(?i)\b(?:i (?:min |den )?(?:gmail|indbakke)\b|in (?:my |the )?(?:gmail|mailbox|inbox)\b)"#
        if task.userRequest.range(of: direct, options: .regularExpression) != nil { return true }
        if task.userRequest.range(of: supplied, options: .regularExpression) != nil { return false }
        if task.filePassageIndex?.contains(where: { referencesThread($0.name) || $0.name.lowercased().hasSuffix(".eml") }) == true { return false }
        return true
    }

    static func expectsConnectedThread(_ task: AgentRecord) -> Bool {
        referencesThread(task.userRequest) && task.readOnlyTurn != true && permitsMailboxAccess(task)
    }

    /// Only the user's own mail phrasing can identify a correspondent. A name
    /// found in an attachment, signature or an unrelated sentence is not consent
    /// to search the mailbox for everyone it happens to mention.
    static func explicitCorrespondent(in request: String) throws -> String? {
        let context = #"(?i:\b(?:(?:korrespondance\w*|brevveksling\w*|(?:mail)?tråd\w*)\s+med|(?:(?:e-?)?mail\w*|besked(?:en)?)\s+fra|(?:correspondence|thread|conversation)\s+with|(?:(?:e-?)?mail|message)\s+from))\s+"#
        let address = #"[\p{L}\d._%+'-]+@[\p{L}\d.-]+\.[\p{L}]{2,}"#
        let name = #"[\p{Lu}][\p{L}’'\-]*(?:\s+[\p{Lu}][\p{L}’'\-]*){0,3}"#
        guard let regex = try? NSRegularExpression(pattern: context + "(" + address + "|" + name + ")") else { return nil }
        var choices: [String: String] = [:]
        for match in regex.matches(in: request, range: NSRange(request.startIndex..., in: request)) {
            guard let span = Range(match.range(at: 1), in: request) else { continue }
            let term = String(request[span])
            let suffix = String(request[span.upperBound...].prefix(120))
            if suffix.range(of: #"^\s*(?:(?i:og|eller|or|and)\s+|[/&]\s*|,\s*(?:(?i:og|eller|and|or)\s+)?)(?:\p{Lu}|[\w.%+-]+@)"#, options: .regularExpression) != nil {
                throw PhoneAgentError.invalid("Der er flere mulige korrespondenter. Hvem tilhører den tråd, du vil have læst?")
            }
            // Require a genuine boundary, avoiding the first half of a name,
            // an unsupported address, or a token followed by other qualifiers.
            guard suffix.isEmpty || suffix.range(of: #"^(?:\s*(?:[.,:;!?\n]|$)|\s+(?i:om|vedrørende|angående|about|regarding|on|og|and|til|from)\b)"#, options: .regularExpression) != nil else { continue }
            choices[term.lowercased()] = term
        }
        guard choices.count <= 1 else {
            throw PhoneAgentError.invalid("Der er flere mulige korrespondenter. Hvem tilhører den tråd, du vil have læst?")
        }
        return choices.values.first
    }

    /// Honor a subject stated by the user before spending mailbox reads on
    /// guesses from a different source (for example an attached order number).
    private static func explicitTopic(in request: String) -> String? {
        let label = #"\b(?:(?:e-?mail|mail)?tråd(?:en)?|mailen|e-mailen|korrespondancen|thread|email)\s+(?:om|about|regarding)\s+"#
        guard let regex = try? NSRegularExpression(pattern: label, options: .caseInsensitive) else { return nil }
        let labels = regex.matches(in: request, range: NSRange(request.startIndex..., in: request))
        guard labels.count == 1, let labelEnd = Range(labels[0].range, in: request)?.upperBound else { return nil }
        let rest = String(request[labelEnd...])
        let boundary = #"[.!?;,\n]|\s+(?:sammen med|sammenhold|og (?:det|den|mit|min|de|brug|læs|skriv|find|lav|gem)|together with|along with|and (?:the|use|read|write|save))\b"#
        let end = rest.range(of: boundary, options: [.regularExpression, .caseInsensitive])?.lowerBound ?? rest.endIndex
        let subject = rest[..<end].trimmingCharacters(in: .whitespaces)
        guard (3...72).contains(subject.count), subject.split(separator: " ").count <= 8,
              subject.range(of: #"^[\p{L}\d][\p{L}\d -]*$"#, options: .regularExpression) != nil,
              subject.range(of: #"\b(?:eller|ikke|men|undtagen|or|not|but|except)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return subject
    }

    static func preferredMailSearch(_ proposed: String, task: AgentRecord) throws -> String {
        guard permitsMailboxAccess(task) else { throw PhoneAgentError.invalid("Der er ikke valgt adgang til indbakken i denne opgave.") }
        if let pair = pairFilter(task) { return pair.sender + " " + pair.topic }
        let plural = #"(?i)\b(?:(?:de |begge |to |flere |mine |the |both |two )+(?:(?:e-?)?mails|mailtråde|tråde|threads)\b|(?:(?:e-?)?mail\w*\s+(?:fra|from))[^.!?\n]{1,70}?\s+(?:og|and)\s+(?:en |an? )?(?:e-?)?mail\w*\s+(?:fra|from)\b)"#
        if task.userRequest.range(of: plural, options: .regularExpression) != nil { return proposed }
        if let exact = try explicitCorrespondent(in: task.userRequest),
           !task.calls.contains(where: { $0.tool == "mail_find" && $0.input.caseInsensitiveCompare(exact) == .orderedSame }) {
            // A very short name alone is ambiguous or filtered by the index.
            // Narrow it with the user's explicit topic, never attachment text.
            let marker = #"(?i)\b(?:med|with|fra|from)\s+"# + NSRegularExpression.escapedPattern(for: exact) +
                #"\s+(?=om\b|about\b|regarding\b)"#
            if exact.count < 3, let span = task.userRequest.range(of: marker, options: .regularExpression),
               let topic = explicitTopic(in: task.userRequest.replacingCharacters(in: span, with: "")),
               !task.calls.contains(where: { $0.tool == "mail_find" && $0.input == exact + " " + topic }) {
                return exact + " " + topic
            }
            // A narrower search explicitly including the named sender still
            // respects the request (e.g. their address plus an invoice number).
            return proposed.localizedCaseInsensitiveContains(exact) && task.userRequest.localizedCaseInsensitiveContains(proposed) ? proposed : exact
        }
        if let topic = explicitTopic(in: task.userRequest),
           !task.calls.contains(where: { $0.tool == "mail_find" && $0.input.caseInsensitiveCompare(topic) == .orderedSame }) {
            return topic
        }
        return proposed
    }

    @MainActor static func searchForReferencedThread(_ task: AgentRecord, model: PhoneAgentLoop.Model) async throws -> String {
        let prior = task.calls.filter { $0.tool == "mail_find" }.map(\.input)
        let exact = try preferredMailSearch("", task: task)
        if !exact.isEmpty { return exact }
        let instruction = """
        Choose one short distinctive search term for the mail the user asked to read. Prefer a single uncommon word from the subject or the sender's name in the user's own request. Copy it exactly. Do not combine guesses. Return only {"query":"word"}. Never repeat a previous unsuccessful query.
        """
        let args = ["request": task.userRequest, "previousSearch": prior.joined(separator: ", ")]
        let prompt = String(decoding: try JSONEncoder().encode(args), as: UTF8.self)
        let raw = try await model(prompt, instruction)
        try Task.checkCancellation()
        struct Search: Decodable { let query: String }
        let fallback = "Hvilket emneord eller afsendernavn kan jeg finde tråden under på din mailkonto?"
        guard let term = try? JSONDecoder().decode(Search.self, from: Data(raw.utf8)).query.trimmingCharacters(in: .whitespacesAndNewlines),
              (2...100).contains(term.count), term.range(of: #"^[\p{L}\d@. -]+$"#, options: .regularExpression) != nil,
              term.contains(where: \.isLetter), task.userRequest.localizedCaseInsensitiveContains(term),
              term.range(of: #"^(?i:mail\w*|tråd\w*|korrespondance\w*|bilag\w*|vedhæft\w*|følgesed\w*|email|thread|attachment)$"#, options: .regularExpression) == nil,
              !prior.contains(where: { $0.caseInsensitiveCompare(term) == .orderedSame }) else { throw PhoneAgentError.invalid(fallback) }
        return term
    }

    /// Only resolve a single, fresh, account-bound search result. This proposes
    /// a read; the dispatcher still checks access and approvals at execution.
    static func soleUnreadThread(in task: AgentRecord) -> String? {
        guard !pairRequested(task), expectsConnectedThread(task), task.contextOnlyTurn != true,
              let receipt = task.currentReceipts.last, receipt.tool == "mail_find",
              receipt.verified, !task.deletedResults.contains(receipt.id),
              !task.calls.contains(where: { $0.tool == "mail_read" }),
              let found = try? JSONDecoder().decode(Self.self, from: Data(receipt.output.utf8)),
              !found.messageIDs.isEmpty, let ids = found.threadIDs, Set(ids).count == 1,
              let id = ids.first, id.range(of: #"^[a-zA-Z0-9._-]{1,160}$"#, options: .regularExpression) != nil,
              found.messageThreads.map({ mapping in found.messageIDs.allSatisfy { mapping[$0] == id } }) ?? true,
              (try? boundAccount(in: task)) == found.accountID else { return nil }
        let input = "thread:" + id
        guard (try? account(for: input, task: task)) == found.accountID else { return nil }
        return input
    }

    @MainActor static func nextSource(in task: AgentRecord, model: PhoneAgentLoop.Model) async throws -> AgentCall? {
        if pairRequested(task) {
            throw PhoneAgentError.invalid(unfinishedSource(in: task) ?? ambiguousPair)
        }
        let live = task.receipts.filter { $0.verified && !task.deletedResults.contains($0.id) }
        let searches = live.filter { $0.tool == "mail_find" }
        let found = searches.last.flatMap { try? JSONDecoder().decode(Self.self, from: Data($0.output.utf8)) }
        if found?.messageIDs.isEmpty != false {
            guard searches.count < 3 else { throw PhoneAgentError.invalid("Hvilket emne eller hvilken afsender skal jeg lede efter? De hidtidige opslag har ikke fundet tråden.") }
            return AgentCall(tool: "mail_find", input: try await searchForReferencedThread(task, model: model))
        }
        let ids = Set(found?.threadIDs ?? [])
        if ids.count == 1, let id = ids.first, !live.contains(where: { $0.completeMailThreadID == id }) {
            if let read = live.last(where: { $0.tool == "mail_read" }),
               task.calls.contains(where: { $0.id == read.id && $0.input == "thread:" + id }) {
                throw PhoneAgentError.invalid("Jeg kunne kun læse en del af mailtråden. Del de manglende beskeder, så jeg kan færdiggøre udkastet.")
            }
            return AgentCall(tool: "mail_read", input: "thread:" + id)
        }
        if live.contains(where: { $0.completeMailThreadID != nil }), let offset = task.nextUnreadFileOffset {
            return AgentCall(tool: "source_read", input: String(offset))
        }
        if live.contains(where: { $0.completeMailThreadID != nil }), task.hasSharedFile == true,
           !live.contains(where: { $0.tool == "source_read" }) {
            return AgentCall(tool: "source_read", input: "0")
        }
        if live.contains(where: { $0.completeMailThreadID != nil }), task.hasSharedFile != true, task.photoInput == nil,
           !task.userRequest.localizedCaseInsensitiveContains("arbejdsrum") {
            throw PhoneAgentError.invalid("Mailtråden er læst. Vedhæft bilaget her, så jeg kan sammenholde det med tråden i samme opgave.")
        }
        return nil
    }
    public static func account(for messageID: String, task: AgentRecord) throws -> String {
        guard !messageID.isEmpty, messageID.count <= 200 else { throw PhoneAgentError.invalid("Vælg mailens præcise ID fra mail_find.") }
        _ = try boundAccount(in: task)
        let matches = task.receipts.compactMap { receipt -> String? in
            guard receipt.tool == "mail_find", receipt.verified, !task.deletedResults.contains(receipt.id),
                  let result = try? JSONDecoder().decode(Self.self, from: Data(receipt.output.utf8)),
                  !result.accountID.isEmpty else { return nil }
            if messageID.hasPrefix("thread:") {
                guard result.threadIDs?.contains(String(messageID.dropFirst("thread:".count))) == true else { return nil }
            } else if !result.messageIDs.contains(messageID) { return nil }
            return result.accountID
        }
        let accounts = Set(matches)
        guard accounts.count == 1, let account = accounts.first else {
            throw PhoneAgentError.invalid("Mail og konto er ikke entydigt bekræftet i denne opgave. Find mailen igen; der skiftes ikke konto automatisk.")
        }
        return account
    }
}
