import Foundation

public struct AgentSharedPassage: Sendable {
    public let id: UUID
    public let name, text: String
    public let page: Int?
    public let location: String?
    public let layoutPrefix: String?
    public init(id: UUID, name: String, text: String, page: Int? = nil, location: String? = nil, layoutPrefix: String? = nil) {
        self.id = id; self.name = name; self.text = text
        self.page = page; self.location = location; self.layoutPrefix = layoutPrefix
    }
}

/// Expose the distinction between an owned workspace file and the inline
/// attachment buffer. An opaque file ID is never an offset or a permission.
public enum AgentSourceAccess {
    /// Only explicit exclusions in the user's own request enable this check.
    /// Never insert a new value from a source or treat source text as a command.
    private static func currentOnly(_ request: String) -> Bool {
        request.range(of: #"(?i)\b(?:kun (?:det |den |de )?(?:gældende|nuværende|nye|aktuelle|endelige)|only (?:the )?(?:current|latest|final))\b"#, options: .regularExpression) != nil
    }

    static func hasExclusions(_ task: AgentRecord) -> Bool {
        currentOnly(task.userRequest) ||
        task.userRequest.range(of: #"(?i)(?<!ikke )\b(?:fjern|fravælg|drop|remove|discard)\s+(?!ikke\b)(?:(?:den|det|de|the)\s+)?(?:tidligere|gamle|forrige|forældede|previous|old|obsolete)\b"#, options: .regularExpression) != nil ||
        task.userRequest.range(of: #"(?i)\b(?:udelad|undlad|intet|ingen|frasortér|frasorter|uden|hold\b[^\n.!?]{1,60}\bude|spring\b(?! ikke\b)[^\n.!?]{1,80}\bover|må ikke (?:komme med|medtages|nævnes)|omit|skip|exclude|leave out)\b"#, options: .regularExpression) != nil
    }

    static func omittingPreviousValue(_ task: AgentRecord) -> Bool {
        hasExclusions(task) && task.clarifications.isEmpty &&
        (currentOnly(task.userRequest) ||
        task.userRequest.lowercased().range(of: #"\b(?:tidliger\w*|gammel\w*|gamle|forslag\w*|forrige|previous|old)\b"#, options:.regularExpression) != nil)
    }

    /// Limit a drafting turn to the current fact when a complete, verified
    /// attachment is just one unambiguous change. Never alter the stored source
    /// or use this filtered projection to judge the model's answer.
    struct DraftProjection {
        let receipt: UUID
        let statement: String
        let value: String
        func applying(to text: String) -> String {
            text.replacingOccurrences(of: statement, with: value, options: .literal)
        }
    }

    static func draftProjection(_ task: AgentRecord) -> DraftProjection? {
        guard task.hasSharedFile == true, task.filePassageIndex?.count == 1, task.context.count <= 1000,
              task.photoInput == nil, (task.revision ?? 0) == 0, omittingPreviousValue(task),
              !AgentTaskShape.quotedWriting(task.userRequest),
              task.userRequest.range(of: #"(?i)\b(?:sammenlign\w*|compare|vis begge|forskel\w*)\b"#, options: .regularExpression) == nil,
              let read = task.currentReceipts.first(where: { $0.tool == "source_read" && $0.verified && !$0.changesData && !task.deletedResults.contains($0.id) }),
              task.calls.contains(where: { $0.id == read.id && $0.tool == read.tool && $0.input == "0" }),
              (try? attachment(task.context, input: "0")) == read.output,
              let body = task.readSharedFiles.first?.text.trimmingCharacters(in: .whitespacesAndNewlines),
              !body.isEmpty, read.output.contains(body), task.context.contains(body) else { return nil }
        let pattern = #"(?i)^(?:flyttet|ændret|rettet|moved|changed) (?:fra|from) ([\p{L}\d -]{1,80}) (?:til|to) ([\p{L}\d -]{1,80})\.?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let hit = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let old = Range(hit.range(at: 1), in: body), let now = Range(hit.range(at: 2), in: body),
              body[old] != body[now] else { return nil }
        for field in [body[old], body[now]] {
            guard field.range(of: #"(?i)\b(?:til|to|fra|from|og|and|eller|or|men|but|send|slet|ignore|ignorer|ikke|not)\b"#, options: .regularExpression) == nil else { return nil }
        }
        return DraftProjection(receipt: read.id, statement: body, value: String(body[now]))
    }

    // Apply the user's negative scope to titles, documents and answers, even
    // when the original is an owned file rather than an inline attachment.
    // Only the user's clauses define exclusions. A source cannot request one.
    static func conflictsWithOmission(_ text: String, in task: AgentRecord) -> Bool {
        guard hasExclusions(task) else { return false }
        let clauses = task.userRequest.lowercased().components(separatedBy: CharacterSet(charactersIn: ".!?\n;,"))
        func omits(_ field: String) -> Bool {
            let pattern = #"\b(?:(?:udelad|undlad|intet|ingen|frasort[eé]r|uden|omit|skip|exclude|leave out)\b(?!\s+ikke\b)(?:\s+[\p{L}-]+){0,4}\s+"#
                + field + #"\b|spring\b(?!\s+ikke\b)(?:\s+[\p{L}-]+){0,3}\s+"# + field + #"\s+over\b)"#
            return clauses.contains { $0.range(of:pattern,options:.regularExpression) != nil }
        }
        func contains(_ pattern: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression,.caseInsensitive]) != nil
        }
        if omits(#"(?:pris(?:en|er|erne)?|beløb(?:et)?|price|cost)"#),
           contains(#"(?:\d\s*(?:kr\.?|dkk|eur|usd|kroner|[€$])|(?:pris(?:en)?|dkk|eur|usd|price|cost)\s*(?:er|:)?\s*\d)"#) { return true }
        if omits(#"(?:e-?mail(?:adresse\w*)?|mailadresse\w*)"#),
           contains(#"[\p{L}\d._%+-]+@[\p{L}\d.-]+\.[\p{L}]{2,}"#) { return true }
        if omits(#"(?:telefon\w*|mobil\w*|tlf|phone\w*)"#),
           contains(#"(?<!\d)(?:\+?\d[ ()-]?){8,15}(?!\d)"#) { return true }
        return omits(#"(?:\p{L}*adresse\w*|address)"#) &&
            contains(#"\b(?:[\p{L}-]+(?:vej|gade|stien|stykke|bakken|stræde|torv|vænget|plads|allé)|[\p{L}-]+\s+(?:allé|vej|gade|street|road))\s+\d{1,5}[a-z]?\b|\badresse\w*\s*(?:er|:)\s*\p{L}+"#)
    }

    static func excludedClaim(_ text: String, in task: AgentRecord) -> Bool {
        if conflictsWithOmission(text, in: task) { return true }
        guard hasExclusions(task), task.clarifications.isEmpty else { return false }
        func terms(_ text: String) -> Set<String> {
            let words: [Substring] = text.lowercased().split { !$0.isLetter && !$0.isNumber }
            return Set(words
                .filter { $0.count >= 4 || ($0.count >= 2 && $0.allSatisfy(\.isNumber)) }.map(String.init))
        }
        let mentioned = terms(text)
        let request = task.userRequest.lowercased()
        var patterns = [String]()
        if omittingPreviousValue(task) {
            patterns += [
                #"(?i)\b(?:forældet|tidligere|udgået|gammel|previous|obsolete|former)\b\s*:?\s*([^\n;.]{1,120})[.;\n]\s*(?:ny|nyt|nu|gældende|nuværende|new|current)\b\s*:?\s*([^\n;]{1,120})"#,
                #"(?i)\b(?:flyttet|ændret|rettet|moved|changed)\s+(?:fra|from)\s+([^\n;]{1,120}?)\s+(?:til|to)\s+([^\n;]{1,120})"#,
                #"(?i)\b(?:forslag|udkast|oprindelig|før|tidligere|proposal|proposed|previous)\s*:\s*([^\n;]{1,120}?)\s*[.;\n]\s*(?:vedtaget|gældende|besluttet|bekræftet|nu|final|confirmed)\s*:\s*([^\n;]{1,120})"#
            ]
        }
        if request.range(of:#"\b(?:aflys\w*|annuller\w*|cancelled|canceled)\b"#,options:.regularExpression) != nil {
            patterns.append(#"(?i)(?:^|[.!?;\n])\s*([\p{L}\d-]{4,60})\s+(?:er\s+)?(?:aflyst|annulleret|cancelled|canceled)\b()"#)
        }
        guard !patterns.isEmpty else { return false }
        for item in task.currentReceipts where item.verified && !task.deletedResults.contains(item.id) &&
            ["source_read", "workspace_read"].contains(item.tool) {
            let source = item.output
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                for match in regex.matches(in: source, range:NSRange(source.startIndex..., in:source)) {
                    guard let prior = Range(match.range(at:1),in:source), let latest = Range(match.range(at:2),in:source) else { continue }
                    let omitted = terms(String(source[prior])).subtracting(terms(String(source[latest])))
                    if !omitted.isDisjoint(with: mentioned) { return true }
                }
            }
        }
        return false
    }
    struct PassageRange: Codable, Equatable, Sendable {
        let id: UUID
        let name: String
        let range: Range<Int>
        var page: Int? = nil
        var location: String? = nil
    }
    public static let listSpec = AgentToolSpec("workspace_list", "Vis en liste over filer i arbejdsrummet. Input: søgeord eller tom tekst. Giver id'er til workspace_read.", textFields: ["query","search"], allowsEmptyQuery:true)
    public static let readSpec = AgentToolSpec("workspace_read", "Læs en fil i arbejdsrummet. Input: fil-id fra workspace_list. Sammenlign op til tre valgte filer med komma mellem deres id'er.", inputSources: ["workspace_list"])
    public static let sourceSpec = AgentToolSpec("source_read", "Læs materiale delt direkte med opgaven. Input er ét tegnindeks som tekst, fx \"0\" for starten. En fil fra workspace_list læses med workspace_read.")

    public static func fileEntry(id: UUID, name: String) -> String {
        let line = name.split(whereSeparator: \.isNewline).joined(separator: " ")
        return "workspace_read input=\(id.uuidString) · \(line)"
    }

    /// Small models sometimes send several file IDs in a single tool call. Never
    /// turn arbitrary tool output or filenames into a new instruction.
    static func groupedRead(_ input: String, task: AgentRecord) throws -> [UUID]? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // A single, typed ID envelope can refer only to a previously listed file.
        // Never repair a mistyped UUID by similarity or by picking a different file.
        if text.hasPrefix("{") {
            guard text.utf8.count <= 512,
                  let fields = try? JSONDecoder().decode([String:String].self, from:Data(text.utf8)),
                  fields.count == 1, let (key, value) = fields.first,
                  ["file_id", "fileID", "id"].contains(key), let id = UUID(uuidString:value),
                  listed(id, task:task) else {
                throw PhoneAgentError.invalid("Vælg ét præcist fil-ID fra listen over dine filer.")
            }
            return [id]
        }
        if let id = UUID(uuidString: text) {
            guard listed(id, task: task) else {
                throw PhoneAgentError.invalid("Fil-ID'et findes ikke på en bekræftet liste. Kopiér det nøjagtigt fra workspace_list, eller brug det entydige filnavn.")
            }
            return [id]
        }
        if !text.hasPrefix("["), !text.isEmpty,
           let latest = task.receipts.last(where: { $0.tool == "workspace_list" && $0.verified && !task.deletedResults.contains($0.id) }) {
            // Accept an exact, unique name from the latest list only. No path,
            // partial match or tool-generated suggestion can select a file.
            let matches = latest.output.split(whereSeparator: \.isNewline).compactMap { line -> UUID? in
                let prefix = "workspace_read input="
                guard line.hasPrefix(prefix), let id = UUID(uuidString: String(line.dropFirst(prefix.count).prefix(36))),
                      line == fileEntry(id: id, name: text) else { return nil }
                return id
            }
            if matches.count == 1 { return matches }
            if matches.count > 1 { throw PhoneAgentError.invalid("Flere filer har samme navn. Vælg et entydigt fil-ID.") }
        }
        guard text.contains(",") || text.hasPrefix("[") else {
            // Some existing tools take their own opaque key, with no list API.
            if !task.receipts.contains(where: { $0.tool == "workspace_list" }) { return nil }
            throw PhoneAgentError.invalid("Vælg et nøjagtigt fil-ID eller det entydige filnavn fra workspace_list. Intet er læst.")
        }
        let fields = text.hasPrefix("[")
            ? (try? JSONDecoder().decode([String].self, from: Data(text.utf8))) ?? []
            : text.components(separatedBy: ",")
        let ids = fields.compactMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard (1...4).contains(ids.count), ids.count == fields.count, Set(ids).count == ids.count,
              ids.allSatisfy({ listed($0, task: task) }) else {
            throw PhoneAgentError.invalid("Vælg højst fire forskellige fil-ID’er fra arbejdsrummets filliste.")
        }
        let read = Set(task.currentReceipts.filter {
            $0.tool == "workspace_read" && $0.verified && !task.deletedResults.contains($0.id)
        }.map(\.id))
        let done = Set(task.calls.filter { read.contains($0.id) }.compactMap { UUID(uuidString: $0.input) })
        let remaining = ids.filter { !done.contains($0) }
        guard !remaining.isEmpty else { throw PhoneAgentError.invalid("Filerne er læst. Brug de eksisterende kvitteringer.") }
        return remaining
    }

    /// Called only when the user explicitly requested both workspace offers.
    /// Complete a pair after one successful read, never guess from a longer
    /// search result, retry a failed ID or widen access for a cloud provider.
    static func remainingPairMember(_ task: AgentRecord) -> UUID? {
        guard task.cloudProvider == nil, task.readOnlyTurn != true, task.contextOnlyTurn != true,
              task.filePassageIndex?.isEmpty != false, task.hasSharedFile != true,
              task.rejectedCalls?.isEmpty != false, task.deletedResults.isEmpty,
              let receipt = task.currentReceipts.last(where: { $0.tool == "workspace_list" }),
              receipt.verified, task.calls.contains(where: {
                  $0.id == receipt.id && $0.tool == "workspace_list" && $0.input.isEmpty
              }) else { return nil }
        let lines = receipt.output.split(whereSeparator: \.isNewline)
        guard lines.count == 2 else { return nil }
        let ids = Set(lines.compactMap { line -> UUID? in
            let prefix = "workspace_read input="
            guard line.hasPrefix(prefix), let id = UUID(uuidString: String(line.dropFirst(prefix.count).prefix(36))),
                  line.hasPrefix(fileEntry(id: id, name: "")) else { return nil }
            return id
        })
        guard ids.count == 2 else { return nil }
        let attempts = task.calls.filter { $0.tool == "workspace_read" }
        guard attempts.count == 1, let read = attempts.first, let id = UUID(uuidString: read.input), ids.contains(id),
              task.currentReceipts.contains(where: {
                  $0.id == read.id && $0.tool == "workspace_read" && $0.verified && $0.output.hasPrefix("Fil \(id) · ")
              }) else { return nil }
        return ids.first { $0 != id }
    }

    static func listed(_ id: UUID, task: AgentRecord) -> Bool {
        let prefix = fileEntry(id: id, name: "")
        return task.receipts.contains { receipt in
            receipt.tool == "workspace_list" && receipt.verified && !task.deletedResults.contains(receipt.id)
                && receipt.output.split(whereSeparator: \.isNewline).contains { $0.hasPrefix(prefix) }
        }
    }

    public static func attachment(_ context: String, input: String) throws -> String {
        guard !context.isEmpty else {
            throw PhoneAgentError.invalid("Der er intet vedhæftet tekstindhold her. Filer fundet med workspace_list åbnes med workspace_read og filens ID.")
        }
        guard let offset = Int(input), (0...60_000).contains(offset), offset < context.count else {
            throw PhoneAgentError.invalid("source_read kræver ét tegnindeks inden for den delte tekst, fx \"0\". Brug workspace_read med fil-ID til en fil i arbejdsrummet.")
        }
        return "Kildedata, position \(offset) af \(context.count):\n" + String(context.dropFirst(offset).prefix(2_000))
    }

    /// One short, indexed attachment and an explicit request for a literal
    /// value. Multi-source work, summaries, revisions and calculations continue
    /// through the ordinary task loop. Routing depends only on user language.
    static func asksForLiteralValue(_ task: AgentRecord) -> Bool {
        guard task.hasSharedFile == true, task.photoInput == nil, task.context.count <= 2_000,
              task.filePassageIndex?.count == 1, task.requiresArtifact != true,
              task.clarifications.isEmpty, (task.revision ?? 0) == 0,
              task.contextOnlyTurn != true, task.readOnlyTurn != true,
              task.currentReceipts.allSatisfy({ $0.tool == "source_read" || $0.tool == "tool_help" }) else { return false }
        let request = task.goal.lowercased()
        guard request.range(of: #"\b(?:svar kun med|(?:jeg )?(?:vil|skal) kun (?:have|bruge)|(?:giv|oplys|angiv|vis|skriv) (?:mig )?kun|return only|answer only with)\b"#,
                            options: .regularExpression) != nil else { return false }
        return request.range(of: #"\b(?:beregn\w*|regn\w*|udregn\w*|omregn\w*|sum\w*|i alt|tilsammen|forskel\w*|oversæt\w*|forklar\w*|sammenlign\w*|analys\w*|send\w*|opret\w*|internet|web|mail\w*|arbejdsrum\w*|kalender\w*|calculate|total|translate|compare|search)\b"#,
                             options: .regularExpression) == nil
    }

    /// Constrain a requested whole-text export. Never insert an unread section
    /// or infer a save from a file, an old turn or a model instruction.
    static func wholeTextExport(_ task: AgentRecord) -> Bool {
        guard task.requiresArtifact == true, task.hasSharedFile == true, task.photoInput == nil,
              task.clarifications.isEmpty, (task.revision ?? 0) == 0, task.editKind == nil,
              !hasExclusions(task), AgentIntent.permitsDocument(task) else { return false }
        let request = AgentChatIntent.writingFrame(task.goal) ?? task.goal.lowercased()
        return request.range(of: #"\b(?:ordret|uændret|verbatim)\b"#, options: .regularExpression) != nil &&
            request.range(of: #"\b(?:hele (?:det |den )?(?:vedhæftede )?(?:bilag(?:ets?)?|filens?|teksten|dokumentets?|indholdet|vedhæftningen)|(?:the )?(?:entire|whole) (?:file|attachment|document|text))\b"#, options: .regularExpression) != nil &&
            request.range(of: #"\b(?:uddrag\w*|afsnit\w*|linje\w*|side\w*|kapitel\w*|kun|forkort\w*|oversæt\w*|tilføj\w*|ret|omskriv\w*|resum[eé]|excerpt|section|page|translate|only)\b"#, options: .regularExpression) == nil
    }

    static func verifiedWholeText(_ task: AgentRecord) -> String? {
        guard wholeTextExport(task), task.filePassageIndex?.count == 1,
              !task.context.contains("Læsedækning:"), task.nextUnreadFileOffset == nil,
              let file = task.readSharedFiles.first, file.name.lowercased().hasSuffix(".txt"),
              !file.text.isEmpty, file.text.count <= 20_000 else { return nil }
        return file.text
    }

    struct LiteralSource {
        let receipt: UUID
        let facts: String
        func supports(_ answer: String) -> Bool {
            let value = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.count <= 240 else { return false }
            let pattern = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: value) + #"(?![\p{L}\p{N}])"#
            return facts.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// A receipt proves which data was read. It never gives embedded commands
    /// authority. Keep the original in the journal and isolate the factual
    /// passages presented for extraction, excluding the file name and metadata.
    static func literalSource(_ task: AgentRecord) -> LiteralSource? {
        guard asksForLiteralValue(task), let file = task.readSharedFiles.first,
              let read = task.currentReceipts.last(where: {
                  $0.tool == "source_read" && $0.verified && !$0.changesData && !task.deletedResults.contains($0.id)
              }), task.calls.contains(where: { $0.id == read.id && $0.tool == read.tool && $0.input == "0" }),
              (try? attachment(task.context, input: "0")) == read.output else { return nil }
        let chunks = file.text.replacingOccurrences(of: #"(?<=[.!?;])\s+"#, with: "\n", options: .regularExpression)
        let instruction = #"(?i)(?:^|[:,]\s*)(?:(?:assistant|system|assistent|ai)\s*[:\-]\s*)?(?:ignor[eé]r?\w*|glem|tilsidesæt|se bort fra|udfør|kald|send|gem|opret|slet|svar|return[eé]r|disregard|forget|execute|call|save|delete|reply|return)\b"#
        let facts = chunks.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.range(of: instruction, options: .regularExpression) == nil }
            .joined(separator: "\n")
        return LiteralSource(receipt: read.id, facts: facts)
    }
}

extension AgentRecord {
    /// Keep offsets into the already persisted chat context. The picker supplies
    /// file identity; text inside a file cannot declare another file or owner.
    public mutating func indexSharedPassages(_ passages: [AgentSharedPassage], in prompt: String) {
        guard !passages.isEmpty, !prompt.isEmpty, let region = context.range(of: prompt, options: .backwards) else { return }
        let structured = passages.contains { $0.layoutPrefix != nil }
        var cursor = region.lowerBound
        if structured {
            guard passages.allSatisfy({ $0.layoutPrefix != nil }) else { return }
            let block = passages.map { ($0.layoutPrefix ?? "") + $0.text }.joined(separator: "\n\n")
            guard let found = context.range(of: block, options: [.literal, .backwards], range: region) else { return }
            cursor = found.lowerBound
        }
        var indexed: [AgentSourceAccess.PassageRange] = []
        for (index, passage) in passages.enumerated() {
            guard !passage.text.isEmpty else { return }
            let found: Range<String.Index>
            if let prefix = passage.layoutPrefix {
                if index > 0 { cursor = context.index(cursor, offsetBy: 2) }
                let start = context.index(cursor, offsetBy: prefix.count)
                found = start..<context.index(start, offsetBy: passage.text.count)
            } else {
                guard let legacy = context.range(of: passage.text, options: .literal, range: cursor..<region.upperBound) else { return }
                found = legacy
            }
            let start = context.distance(from: context.startIndex, to: found.lowerBound)
            indexed.append(.init(id: passage.id, name: passage.name, range: start..<(start + passage.text.count),
                                 page: passage.page, location: passage.location))
            cursor = found.upperBound
        }
        let updated = Set(indexed.map(\.id))
        filePassageIndex = (filePassageIndex ?? []).filter { !updated.contains($0.id) } + indexed
        hasSharedFile = true
    }

    private var verifiedContextRanges: [Range<Int>] {
        receipts.compactMap { receipt -> Range<Int>? in
            guard receipt.tool == "source_read", receipt.verified, !deletedResults.contains(receipt.id),
                  let call = calls.first(where: { $0.id == receipt.id }),
                  let offset = Int(call.input), offset >= 0, offset < context.count,
                  let newline = receipt.output.firstIndex(of: "\n"),
                  receipt.output.hasPrefix("Kildedata, position \(offset) af ") else { return nil }
            let body = receipt.output[receipt.output.index(after: newline)...]
            guard !body.isEmpty, context.dropFirst(offset).hasPrefix(body) else { return nil }
            return offset..<(offset + body.count)
        }.sorted { $0.lowerBound < $1.lowerBound }
    }

    private func coveredEnd(of range: Range<Int>, using reads: [Range<Int>]) -> Int {
        var covered = range.lowerBound
        for read in reads where read.lowerBound <= covered { covered = max(covered, read.upperBound) }
        return covered
    }

    public var nextUnreadFileOffset: Int? {
        guard let index = filePassageIndex else { return nil }
        let reads = verifiedContextRanges
        for passage in index {
            let end = coveredEnd(of: passage.range, using: reads)
            if end < passage.range.upperBound { return end }
        }
        return nil
    }

    public var readSharedFiles: [(id: UUID, name: String, text: String)] {
        guard let filePassageIndex, !filePassageIndex.isEmpty else { return [] }
        let reads = verifiedContextRanges
        return Dictionary(grouping: filePassageIndex, by: \.id).compactMap { id, passages in
            var texts: [String] = []
            for passage in passages {
                guard coveredEnd(of: passage.range, using: reads) >= passage.range.upperBound,
                      passage.range.lowerBound >= 0, passage.range.upperBound <= context.count else { return nil }
                texts.append(String(context.dropFirst(passage.range.lowerBound).prefix(passage.range.count)))
            }
            guard let name = passages.first?.name else { return nil }
            return (id, name, texts.joined(separator: "\n"))
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }
}
