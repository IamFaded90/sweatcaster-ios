import Foundation

public struct AgentDocumentInput: Decodable, Sendable {
    public let title: String, text: String
    public static func canonical(_ input: String, fallbackTitle: String) throws -> String {
        var fields: [String:String]
        if let object = try? JSONDecoder().decode([String:String].self,from:Data(input.utf8)) { fields=object }
        else {
            let trimmed=input.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !trimmed.hasPrefix("{"), !trimmed.hasPrefix("[") else { throw PhoneAgentError.invalid("Dokumentets JSON er ugyldigt; send text med indholdet.") }
            fields=["text":input]
        }
        if fields["title"]?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty != false {
            fields["title"]=String(fallbackTitle.prefix(100))
        }
        let encoded=try JSONSerialization.data(withJSONObject:fields,options:[.sortedKeys,.withoutEscapingSlashes])
        let value=String(decoding:encoded,as:UTF8.self)
        _=try decode(value)
        return value
    }
    static func checkedReport(_ task: AgentRecord) -> (String, UUID)? {
        guard task.costScopeReviewRevision == (task.revision ?? 0),
              let id = task.costReportCall, task.currentReceipts.last?.id == id,
              let saved = task.calls.last(where: { $0.id == id && $0.tool == "document_create" })
        else { return nil }
        return repeatedReport(saved.input, task: task)
    }

    /// Repeating the body of an independently verified report after a
    /// successful save is a completion proposal. Use the actual title and
    /// receipt, never execute a second write or trust a generated ID.
    static func repeatedReport(_ proposal: String, task: AgentRecord) -> (String, UUID)? {
        guard task.requiresArtifact == true, task.readOnlyTurn != true, task.contextOnlyTurn != true,
              task.isSharedExcerpt != true, task.pending == nil, !task.hasUncertainChange,
              task.deletedResults.isEmpty, task.rejectedCalls?.isEmpty != false,
              let receipt = task.currentReceipts.last, receipt.verified, receipt.changesData,
              receipt.tool == "document_create", task.currentReceipts.filter(\.changesData).count == 1,
              let saved = task.calls.last(where: { $0.id == receipt.id && $0.tool == receipt.tool }),
              let file = try? decode(saved.input), let proposed = try? decode(proposal),
              file.text == proposed.text else { return nil }
        let exact = AgentGroundedReply.render(for: task) ?? AgentCostEvidence.comparison(in: task)?.summary
            ?? AgentMessageDraft.assembledText(in: task)
        guard exact == file.text else { return nil }
        return (file.text, receipt.id)
    }

    /// Remove exact model-template labels before preview. Never modify a
    /// user-supplied label, retained title on revision or the document body.
    static func draftTitle(_ title: String, task: AgentRecord) -> String {
        func folded(_ value: String) -> String {
            value.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let value = folded(title)
        let templates: Set<String> = ["kort titel", "kort overskrift", "indsæt titel", "kort beskrivende titel",
            "short title", "brief title", "short descriptive title", "insert title", "title here"]
        guard templates.contains(value), !folded(task.userRequest).contains(value),
              !folded(task.previousAnswer ?? "").contains(value),
              !task.context.localizedCaseInsensitiveContains(title) else { return title }
        if AgentCostEvidence.comparison(in: task) != nil { return "Sammenligning af tilbud" }
        if AgentMessageDraft.isMailReply(task) { return "Svarudkast" }
        if AgentMessageDraft.applicable(task) { return "Besked" }
        if task.confirmedWork.contains(where: { $0.tool == "calculator" }) { return "Beregning" }
        return "Notat"
    }

    /// Keep receipt metadata in the task journal. Remove only a standalone
    /// footer with a task receipt ID or an explicit placeholder about a future
    /// save ID. Preserve actual source references. Run before preview and write.
    static func canonicalDraft(_ input: String, title: String, task: AgentRecord) throws -> String {
        // Never use a truncated copy of the user's brief as the filename of
        // a price comparison. A title supplied by the author takes priority.
        let fallback = title == task.goal && AgentCostEvidence.comparison(in: task) != nil
            ? "Sammenligning af tilbud" : title
        let initial = try canonical(input, fallbackTitle: fallback)
        let parsed = try decode(initial)
        let name = draftTitle(parsed.title, task: task)
        let raw: String
        if name == parsed.title { raw = initial }
        else {
            let data = try JSONSerialization.data(withJSONObject: ["title": name, "text": parsed.text],
                                                  options: [.sortedKeys, .withoutEscapingSlashes])
            raw = String(decoding: data, as: UTF8.self)
        }
        let draft = try decode(raw)
        if let value = AgentDelivery.singleValue(draft.text,task:task), value != draft.text {
            return String(decoding:try JSONSerialization.data(withJSONObject:["title":draft.title,"text":value],
                options:[.sortedKeys,.withoutEscapingSlashes]),as:UTF8.self)
        }
        if AgentSourceAccess.wholeTextExport(task) {
            guard let source = AgentSourceAccess.verifiedWholeText(task),
                  draft.text.range(of: source, options: .literal) != nil else { return raw }
            // Only strip framing prose from an already complete copy. Keep
            // receipt-shaped text in the source itself intact.
            // A generated summary in the filename becomes stale after an
            // edit. Keep a stable file identity unless the user requested a title.
            let wantsTitle = task.goal.range(of: #"(?i)\b(?:hedde|kald\w*|tit(?:el|len)|overskrift\w*|navn\w*|navngiv\w*|title\w*|name\w*|filnavn\w*)\b|\.txt\b"#, options: .regularExpression) != nil
            let name = task.readSharedFiles.first?.name ?? ""
            let stem = String(name.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            let safe = !stem.isEmpty && stem.count <= 140 && stem.rangeOfCharacter(from: CharacterSet.controlCharacters.union(CharacterSet(charactersIn:"/\\"))) == nil
            let stableTitle = safe ? stem + " · kopi" : "Tekstkopi"
            let data = try JSONEncoder().encode(["title":wantsTitle ? draft.title : stableTitle, "text":source])
            return try canonical(String(decoding: data, as: UTF8.self), fallbackTitle: title)
        }
        guard !task.receipts.isEmpty,
              task.userRequest.range(of: #"(?i)\b(?:kvitterings?(?:nummer|id|erne|er)?|receipts?|uuid)\b"#, options: .regularExpression) == nil
        else { return raw }
        var body = draft.text
        let pendingID = #"(?i)(?:\r?\n)+[ \t]*(?:(?:fil(?:en)?|dokument(?:et)?) (?:er )?gemt med|(?:file|document) saved with) (?:uuid|id)[ \t]*:[ \t]*\[(?=[^\]\r\n]{1,100}\])[^\]\r\n]*(?:uuid|generer|generated|placeholder)[^\]\r\n]*\][. \t\r\n]*\z"#
        if let range = body.range(of:pendingID, options:.regularExpression),
           !task.context.contains(String(body[range]).trimmingCharacters(in:.whitespacesAndNewlines)),
           !task.receipts.contains(where: { $0.output.contains(String(body[range]).trimmingCharacters(in:.whitespacesAndNewlines)) }) {
            body.removeSubrange(range)
        }
        let footer = #"(?i)(?:\r?\n)+[ \t]*(?:(?:kvittering(?: for beregning(?:en)?|s[- ]?id)?|receipt(?: id)?)[ \t]*:|(?:(?:fil(?:en)?|dokument(?:et)?) (?:er )?gemt|(?:file|document) saved)(?: med| with)?[ \t]*:?[ \t]+(?:uuid|id)[ \t]*:?)[ \t]*[a-f0-9-]{36}[. \t\r\n]*\z"#
        while let range = body.range(of: footer, options: .regularExpression),
              let id = UUID(uuidString: String(body[range].trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "."))).suffix(36))),
              task.receipts.contains(where: { $0.id == id }) {
            body.removeSubrange(range)
        }
        guard !body.isEmpty, body != draft.text else { return raw }
        let data = try JSONEncoder().encode(["title":draft.title, "text":body])
        return try canonical(String(decoding: data, as: UTF8.self), fallbackTitle: title)
    }
    /// Reconcile a precise answer that cites an input instead of the resulting
    /// file. Never infer a save from text, an old revision or another owner.
    static func matchingSavedAnswer(_ text: String, references: Set<UUID>, task: AgentRecord) -> UUID? {
        let current = task.currentReceipts
        guard task.cloudProvider == nil, task.requiresArtifact == true, task.readOnlyTurn != true,
              task.isSharedExcerpt != true, task.contextOnlyTurn != true,
              !task.hasUncertainChange, task.pending == nil, !task.executing, task.rejectedCalls?.isEmpty != false,
              current.filter(\.changesData).count == 1, let saved = current.last, saved.verified,
              saved.tool == "document_create", saved.changesData, !task.deletedResults.contains(saved.id),
              task.reviewedArtifacts?.contains(saved.id) == true, !references.isEmpty,
              references.isSubset(of: Set(current.filter {
                  !$0.changesData && $0.verified && !task.deletedResults.contains($0.id)
              }.map(\.id))),
              let call = task.calls.last(where: { $0.id == saved.id && $0.tool == saved.tool }),
              let document = try? decode(call.input), document.text.utf8.elementsEqual(text.utf8) else { return nil }
        return saved.id
    }

    /// On a malformed final citation discard ALL model prose. The one current,
    /// reviewed, read-back document can prove its own delivery. No write, lookup,
    /// fuzzy ID matching, previous revision, or other side effect is eligible.
    static func reviewedDelivery(_ response: String, task: AgentRecord) -> (id: UUID, text: String)? {
        guard response.utf8.count <= 16_000,
              let object = try? JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String:Any],
              Set(object.keys) == ["finish","evidence"], object["finish"] is String,
              let refs = object["evidence"] as? [String], refs.count == 1,
              UUID(uuidString:refs[0]) == nil,
              task.requiresArtifact == true, task.readOnlyTurn != true, task.contextOnlyTurn != true,
              task.isSharedExcerpt != true, task.cloudProvider == nil, !task.hasUncertainChange,
              task.pending == nil, !task.executing, task.rejectedCalls?.isEmpty != false,
              task.currentReceipts.filter(\.changesData).count == 1,
              let saved = task.currentReceipts.last, saved.changesData, saved.verified,
              saved.tool == "document_create", !task.deletedResults.contains(saved.id),
              task.reviewedArtifacts?.contains(saved.id) == true,
              let call = task.calls.last(where:{ $0.id == saved.id && $0.tool == saved.tool }),
              let document = try? decode(call.input) else { return nil }
        return (saved.id, document.text)
    }

    public static func decode(_ input: String) throws -> Self {
        guard let fields = try? JSONDecoder().decode([String:String].self,from:Data(input.utf8)),
              Set(fields.keys) == ["title","text"], let title = fields["title"], let text = fields["text"],
              !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              title.count <= 160, text.count <= 20_000 else {
            throw PhoneAgentError.invalid("document_create requires title (1–160 characters) and text (1–20000 characters). Nothing was saved.")
        }
        return .init(title:title,text:text)
    }
}
