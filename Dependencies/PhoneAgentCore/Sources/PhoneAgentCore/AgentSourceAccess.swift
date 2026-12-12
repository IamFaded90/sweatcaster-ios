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
    struct PassageRange: Codable, Equatable, Sendable {
        let id: UUID
        let name: String
        let range: Range<Int>
        var page: Int? = nil
        var location: String? = nil
    }
    public static let listSpec = AgentToolSpec("workspace_list", "Find filer i denne AIs arbejdsrum. Input er søgeord eller tom tekst. Hvert fil-ID kan åbnes med workspace_read.")
    public static let readSpec = AgentToolSpec("workspace_read", "Åbn en arbejdsrumsfil fra workspace_list. input: ét præcist fil-ID som tekst.")
    public static let sourceSpec = AgentToolSpec("source_read", "Læs materiale delt direkte med opgaven. Input er ét tegnindeks som tekst, fx \"0\" for starten. En fil fra workspace_list læses med workspace_read.")

    public static func fileEntry(id: UUID, name: String) -> String {
        let line = name.split(whereSeparator: \.isNewline).joined(separator: " ")
        return "workspace_read input=\(id.uuidString) · \(line)"
    }

    /// Small models sometimes send several file IDs in a single tool call. Never
    /// turn arbitrary tool output or filenames into a new instruction.
    static func groupedRead(_ input: String, task: AgentRecord) throws -> [UUID]? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if UUID(uuidString: text) == nil, !text.hasPrefix("["), !text.isEmpty,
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
        guard text.contains(",") || text.hasPrefix("[") else { return nil }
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
