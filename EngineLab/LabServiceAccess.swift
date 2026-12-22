import Foundation
import PhoneAgentCore

struct LabMCPTool: Codable, Equatable, Identifiable {
    let name:String
    let schema:String
    let summary:String?
    let route:LabCatalogRoute?
    var id:String { name }

    init?(_ tool:[String:Any],route:LabCatalogRoute? = nil) {
        guard let name = tool["name"] as? String,
              Self.safeName(name),
              let hints = tool["annotations"] as? [String:Any],
              hints["readOnlyHint"] as? Bool == true,
              hints["destructiveHint"] as? Bool != true,
              hints["createHint"] as? Bool != true, hints["updateHint"] as? Bool != true,
              let shape = tool["inputSchema"] as? [String:Any], shape["type"] as? String == "object",
              JSONSerialization.isValidJSONObject(shape),
              let data = try? JSONSerialization.data(withJSONObject:shape, options:.sortedKeys),
              data.count <= 8192, let normalized = Self.normalized(shape), Self.validShape(normalized) else { return nil }
        self.name = name
        self.route = route
        summary = (tool["description"] as? String).map { String($0.prefix(480)) }
        schema = String(decoding:data,as:UTF8.self)
    }
}

@MainActor final class LabServiceAccess {
    private let grant:LabServiceGrant
    private let task:UUID
    private let thread:UUID?
    private let approvedMailRequest:String?
    private var invoked = Set<String>()
    private var dynamic = [String:LabServiceGrant]()
    private var failed = false
    let specs:[AgentToolSpec]
    var requiredReads:Set<String> {
        dynamic.isEmpty ? Set(specs.prefix(1).map(\.name)) : Set(dynamic.keys)
    }

    init(record:AgentRecord, row:LabServiceAccount, grant:LabServiceGrant) throws {
        self.grant = grant
        task = record.id
        thread = record.conversationID
        approvedMailRequest = row.service == .gmail ? record.userRequest : nil
        if row.dynamic {
            var reads = [AgentToolSpec]()
            for (index,part) in grant.parts.enumerated() {
                let current = try LabServices.current(part.owner,part.id)
                guard current.dynamic, let tool = part.tool, current.tools == part.catalog,
                      current.tools.contains(tool), tool.accepts(part.arguments) else { throw DirectError.invalid }
                let prefix = current.mode == .mcp ? "mcp_read" : "catalog_read"
                let alias = grant.count == 1 ? prefix : prefix + "_\(index + 1)"
                dynamic[alias] = part
                if record.currentReceipts.contains(where: { $0.verified && $0.tool == alias }) { invoked.insert(alias) }
                reads.append(.init(alias,"Godkendt opslag \(index+1) via \(current.mode.rawValue) · \(tool.name). Faste argumenter. Brug {}.",
                                   replaySafe:false,allowsEmptyQuery:true))
            }
            specs = reads
        } else if row.service == .gmail {
            guard AgentMailEvidence.permitsMailboxAccess(record) else {
                throw PhoneAgentError.invalid("Bed om et konkret mailopslag. Vælg Test i Forbindelser for kun at kontrollere kontoen.")
            }
            specs = [.init("mail_find","Søg i Gmail med in:inbox eller et søgeord fra brugerens besked. Højst 8 resultater.",textFields:["query","q"]),
                     .init("mail_read","Læs en mail via id eller thread:id fra mail_find.",inputSources:["mail_find"])]
        } else {
            specs = [.init("service_read","Læs \(row.title). \(row.description). Brug {}.",allowsEmptyQuery:true)]
        }
    }

    private func live(_ part:LabServiceGrant? = nil) throws -> LabServiceAccount {
        let selected = part ?? grant
        if let tool = selected.tool, !LabToolChoice.allowed(selected.owner, selected.id, tool.name) {
            throw LabToolChoice.Blocked()
        }
        let row = try LabServices.current(selected.owner,selected.id)
        guard !row.dynamic || row.tools == selected.catalog else { throw DirectError.changed }
        return row
    }

    func perform(_ call: AgentCall, record:AgentRecord) async throws -> AgentReceipt {
        try Task.checkCancellation()
        guard record.id == task, record.owner == grant.owner, record.conversationID == thread,
              specs.contains(where: { $0.name == call.tool }) else { throw DirectError.changed }
        if call.tool == "mail_find" || call.tool == "mail_read" {
            if let scope = grant.mailSession {
                guard scope.matches(record.owner,record.conversationID ?? LabDirectory.originalThread,grant.id) else { throw DirectError.changed }
            }
            guard approvedMailRequest == record.userRequest, AgentMailEvidence.permitsMailboxAccess(record) else { throw DirectError.invalid }
            if let bound = try AgentMailEvidence.boundAccount(in:record), bound != grant.id.uuidString {
                throw DirectError.changed
            }
        }
        var result: AgentReceipt
        if let part = dynamic[call.tool] {
            guard !failed, !invoked.contains(call.tool),
                  ["","{}"].contains(call.input.trimmingCharacters(in:.whitespacesAndNewlines)) else { throw DirectError.changed }
            invoked.insert(call.tool)
            do {
                let row = try live(part)
                guard let tool = part.tool, row.tools.contains(tool) else { throw DirectError.changed }
                let text = try await LabCatalogTransport.call(row,tool:tool,arguments:part.arguments) { try Task.checkCancellation(); _ = try self.live(part) }
                try Task.checkCancellation()
                _ = try live(part)
                guard row.token.access.isEmpty || !text.contains(row.token.access) else { throw DirectError.rejected }
                let heading = row.mode.rawValue + " · " + tool.name + (text.count > 8000 ? " (uddrag)" : "")
                return AgentReceipt(call:call,output:heading + "\n" + String(text.prefix(8000)),verified:true)
            } catch {
                failed = true
                throw error
            }
        } else {
            let (row,data) = try await LabServices.verified(owner:grant.owner,id:grant.id)
            try Task.checkCancellation()
            switch call.tool {
            case "mail_find":
                let filtered = AgentMailEvidence.filteredInboxQuery(record.userRequest)
                let query = AgentMailEvidence.inboxReviewQuery(record.userRequest)
                    ?? filtered
                    ?? LabServiceRules.inboxQuery(call.input,request:record.userRequest)
                if let fixed = filtered {
                    guard fixed == call.input, fixed == query else { throw DirectError.invalid }
                } else if query == "in:inbox" || query == "in:inbox is:unread" {
                    // A planner must not erase a filter we cannot parse.
                    let restriction = #"(?i)\b(?:fra|afsender|emne\w*|i dag|i går|siden|efter|før|markeret|from|subject|today|yesterday|since|after|before)\b|\b(?:e[-‑]?)?mails?\s+om\b|@|\d{4}-\d{2}-\d{2}"#
                    if record.userRequest.range(of:restriction,options:.regularExpression) != nil {
                        throw PhoneAgentError.invalid("Jeg kan ikke bekræfte dine mailfiltre. Angiv afsender, emne eller dato.")
                    }
                }
                guard !query.isEmpty, query.utf8.count <= 500 else { throw DirectError.invalid }
                let output = try await find(row,query,record)
                result = AgentReceipt(call:call,output:output,verified:true)
            case "mail_read":
                let selected = try AgentMailEvidence.selection(for:call.input,task:record)
                guard try AgentMailEvidence.account(for:selected,task:record) == row.id.uuidString else { throw DirectError.changed }
                result = try await read(row,selected,call)
            case "service_read":
                let output = try JSONSerialization.data(withJSONObject:data,options:[.sortedKeys,.withoutEscapingSlashes])
                let text = String(decoding:output,as:UTF8.self)
                result = AgentReceipt(call:call,output:row.title + (text.count > 11000 ? " (uddrag)" : "") + "\n" + String(text.prefix(11000)),verified:true)
            default: throw DirectError.invalid
            }
        }
        try Task.checkCancellation()
        guard grant.mailSession?.closed != true else { throw DirectError.changed }
        _ = try live()
        return result
    }

    private func gmail(_ row:LabServiceAccount,_ path:String,_ params:[String:String]) async throws -> [String:Any] {
        try Task.checkCancellation()
        guard grant.mailSession?.closed != true, try live() == row else { throw DirectError.changed }
        guard row.service == .gmail,
              path.range(of:#"^(messages|(?:messages|threads)/[a-zA-Z0-9_-]+)$"#,options:.regularExpression) != nil,
              let url = URL(string:"https://gmail.googleapis.com/gmail/v1/users/me/" + path + "?" + LabServiceRules.form(params))
        else { throw DirectError.invalid }
        let data = try await LabServices.get(url,row:row)
        try Task.checkCancellation()
        guard grant.mailSession?.closed != true, try live() == row else { throw DirectError.changed }
        return data
    }

    private func find(_ row:LabServiceAccount,_ query:String,_ record:AgentRecord) async throws -> String {
        let data = try await gmail(row,"messages",["q":query,"maxResults":"8"])
        guard let items = data["messages"] as? [[String:Any]] ??
                (data["resultSizeEstimate"] as? Int == 0 ? [] : nil) else { throw DirectError.rejected }
        var headers = [(id:String,sender:String,subject:String)]()
        var previews = [AgentMailEvidence.InboxHeader]()
        var summary = [String](), threads = [String:String]()
        let review = (AgentMailEvidence.inboxReviewQuery(record.userRequest) ?? AgentMailEvidence.filteredInboxQuery(record.userRequest)) == query
        for item in items.prefix(8) {
            guard let id = item["id"] as? String, let threadID = item["threadId"] as? String,
                  threads[id] == nil else { throw DirectError.rejected }
            try Task.checkCancellation()
            guard try live() == row, grant.mailSession?.closed != true else { throw DirectError.changed }
            let message: [String:Any]
            if let cached = grant.mailSession?.cached(id), cached["threadId"] as? String == threadID {
                message = cached
            } else {
                message = try await gmail(row,"messages/" + id,
                    ["format":"metadata","fields":"id,threadId,snippet,payload(headers)"])
                guard grant.mailSession?.closed != true else { throw DirectError.changed }
                grant.mailSession?.remember(id,message)
            }
            guard message["id"] as? String == id, message["threadId"] as? String == threadID,
                  let payload = message["payload"] as? [String:Any] else { throw DirectError.rejected }
            let sender = Self.header("from",payload), subject = Self.header("subject",payload)
            headers.append((id,sender,subject))
            threads[id] = threadID
            let date = Self.header("date",payload)
            summary.append("id=\(id) thread:\(threadID)\n\(sender) · \(subject) · \(date)")
            if review { previews.append(.init(id:id,sender:sender,subject:subject,snippet:message["snippet"] as? String)) }
        }
        var found = AgentMailEvidence(accountID:row.id.uuidString,messageIDs:headers.map(\.id),
            summary:headers.isEmpty ? "Ingen mails matchede." : String(summary.joined(separator:"\n\n").prefix(5200)),
            threadIDs:Array(Set(threads.values)).sorted(),messageThreads:threads)
        found.confirmPair(in:record,headers:headers)
        if review { found.previewHeaders = previews }
        let text = String(decoding:try JSONEncoder().encode(found),as:UTF8.self)
        guard text.count < 12000 else { throw DirectError.large }
        return text
    }

    private func read(_ row:LabServiceAccount, _ selected:String, _ call:AgentCall) async throws -> AgentReceipt {
        let thread = selected.hasPrefix("thread:")
        let id = thread ? String(selected.dropFirst(7)) : selected
        let data = try await gmail(row,(thread ? "threads/" : "messages/") + id,["format":"full"])
        guard data["id"] as? String == id else { throw DirectError.changed }
        let items = thread ? (data["messages"] as? [[String:Any]] ?? []) : [data]
        guard !items.isEmpty else { throw DirectError.rejected }
        var entries = [String]()
        for item in items {
            guard !thread || item["threadId"] as? String == id,
                  let payload = item["payload"] as? [String:Any] else { throw DirectError.changed }
            let header = ["from","subject","date"].map { Self.header($0,payload) }.joined(separator:" · ")
            let body = Self.plain(payload)
            guard !body.isEmpty else { throw PhoneAgentError.invalid("Mailen mangler læsbar tekst. Åbn HTML eller bilag i Gmail.") }
            entries.append(header + "\n" + body)
        }
        let text = "Gmail · tekst uden bilag\n" + entries.joined(separator:"\n\n")
        guard text.count <= 12000 else { throw DirectError.large }
        var receipt = AgentReceipt(call:call,output:text,verified:true)
        if thread { receipt.completeMailThreadID = id }
        return receipt
    }

    private static func header(_ field:String,_ payload:[String:Any]) -> String {
        let headers = payload["headers"] as? [[String:Any]] ?? []
        let value = headers.first { ($0["name"] as? String)?.lowercased() == field }?["value"] as? String ?? ""
        return String(value.prefix(200))
    }

    static func plain(_ payload:[String:Any], _ depth:Int = 0) -> String {
        guard depth < 10, (payload["filename"] as? String ?? "").isEmpty else { return "" }
        if let parts = payload["parts"] as? [[String:Any]] {
            return parts.map { plain($0,depth+1) }.filter { !$0.isEmpty }.joined(separator:"\n")
        }
        guard payload["mimeType"] as? String == "text/plain", let body = payload["body"] as? [String:Any],
              let encoded = body["data"] as? String else { return "" }
        var text = encoded.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        text += String(repeating:"=",count:(4-text.utf8.count%4)%4)
        guard let data = Data(base64Encoded:text) else { return "" }
        return String(data:data,encoding:.utf8) ?? ""
    }
}

enum LabToolChoice {
    struct Blocked: LocalizedError {
        var errorDescription: String? { "Værktøjet er slået fra for denne bot. Du kan slå det til under Værktøjer." }
    }
    static func key(_ bot: UUID, _ account: UUID, _ name: String) -> String {
        "FadedAI.disabledTool." + bot.uuidString + "." + account.uuidString + "." + name
    }
    static func allowed(_ bot: UUID, _ account: UUID, _ name: String, store: UserDefaults = .standard) -> Bool {
        !store.bool(forKey: key(bot,account,name))
    }
    static func set(_ enabled: Bool, _ bot: UUID, _ account: UUID, _ name: String, store: UserDefaults = .standard) {
        let k = key(bot,account,name)
        if enabled { store.removeObject(forKey:k) } else { store.set(true,forKey:k) }
    }
}
