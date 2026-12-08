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
        "workspace_read input=\(id.uuidString) · \(name)"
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
