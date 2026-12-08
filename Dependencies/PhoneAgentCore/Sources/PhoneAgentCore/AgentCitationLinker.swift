import Foundation

// Narrow port of the source-label parsing in OpenIntelligence/CitationLinker.swift,
// Gunnar Hostetler, MIT, 0078645328416f6f60dcdfa67ea2d8bf2ac90b29.
// The upstream resolver is intentionally not used: numbers identify only the
// slots issued by this record for a particular verified version.
enum AgentCitationLinker {
    static func labels(in inner: String) -> [Int]? {
        guard inner.utf8.count <= 80 else { return nil }
        let parts = inner.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else { return nil }
        var labels: [Int] = []
        for part in parts {
            guard part.first == "S", let number = Int(part.dropFirst()), (1...999).contains(number),
                  part == "S\(number)" else { return nil }
            labels.append(number)
        }
        return labels
    }
}

struct AgentCostCitationRevision: Codable, Equatable, Sendable {
    struct Row: Codable, Equatable, Sendable {
        let label: String
        let sourceID: UUID
        let receiptID: UUID?
        let sharedRanges: [Range<Int>]
        let correctionIndex: Int?
        let correctedTotal: Bool
    }
    let taskID: UUID
    let owner: UUID
    let revision: Int
    let documentID: UUID?
    let rows: [Row]
}

public struct AgentCostCitationView: Identifiable, Sendable {
    public struct Row: Identifiable, Sendable {
        public struct Source: Sendable { public let title: String; public let excerpt: String }
        public var id: String { token }
        public let token: String
        public let label: String
        public let source: Source?
        public let correction: String?
        public let correctedTotal: Bool
    }
    public let id: Int
    public let rows: [Row]
}

extension AgentRecord {
    mutating func recordVerifiedCostCitations() {
        let version = revision ?? 0
        guard state == .completed, readOnlyTurn != true,
              costCitations?.contains(where: { $0.revision == version }) != true,
              let comparison = AgentCostEvidence.comparison(in: self),
              comparison.question == nil, comparison.summary != nil,
              comparison.quotes.count <= 12 else { return }
        let document = deliveredDocumentID
        if let document {
            guard let call = calls.first(where: { $0.id == document && $0.tool == "document_create" }),
                  let file = try? AgentDocumentInput.decode(call.input),
                  verifiedCostSummary(fileText: file.text, fileID: document) != nil else { return }
        } else {
            guard !answer.isEmpty, comparison.feedback(for: answer) == nil else { return }
        }
        let rows = comparison.quotes.map { quote in
            AgentCostCitationRevision.Row(label: quote.label, sourceID: quote.sourceID, receiptID: quote.receiptID,
                sharedRanges: quote.receiptID == nil ? sharedRanges(for: quote.sourceID) : [],
                correctionIndex: quote.correctionIndex, correctedTotal: quote.correctedTotal)
        }
        let snapshot = AgentCostCitationRevision(taskID: id, owner: owner, revision: version,
                                                 documentID: document, rows: rows)
        costCitations = Array(((costCitations ?? []) + [snapshot]).suffix(8))
    }

    private func sharedRanges(for source: UUID) -> [Range<Int>] {
        (filePassageIndex ?? []).filter { $0.id == source }.map(\.range)
    }

    public func visibleCostCitations(taskID: UUID, owner: UUID) -> [AgentCostCitationView] {
        guard taskID == id, owner == self.owner, let costCitations, !costCitations.isEmpty else { return [] }
        let sharedFiles = readSharedFiles
        return costCitations.reversed().compactMap { version in
            guard version.owner == owner, version.taskID == taskID,
                  version.documentID.map({ !deletedResults.contains($0) }) ?? true else { return nil }
            let rows = version.rows.indices.compactMap { index -> AgentCostCitationView.Row? in
                let token = "S\(index + 1)"
                guard let slot = AgentCitationLinker.labels(in: token)?.first,
                      version.rows.indices.contains(slot - 1) else { return nil }
                let row = version.rows[slot - 1]
                var source: AgentCostCitationView.Row.Source?
                if !deletedResults.contains(row.sourceID) {
                    if let receiptID = row.receiptID {
                        if !deletedResults.contains(receiptID),
                           calls.contains(where: {
                               $0.id == receiptID && $0.tool == "workspace_read" && UUID(uuidString: $0.input) == row.sourceID
                           }),
                           let receipt = receipts.first(where: { $0.id == receiptID && $0.tool == "workspace_read" && $0.verified }),
                           let newline = receipt.output.firstIndex(of: "\n") {
                            let prefix = "Fil \(row.sourceID) · "
                            if receipt.output.hasPrefix(prefix) {
                                let name = String(receipt.output[..<newline].dropFirst(prefix.count))
                                let body = receipt.output[receipt.output.index(after: newline)...]
                                source = .init(title: name, excerpt: String(body.prefix(600)))
                            }
                        }
                    } else if !row.sharedRanges.isEmpty, row.sharedRanges == sharedRanges(for: row.sourceID),
                              let file = sharedFiles.first(where: { $0.id == row.sourceID }) {
                        source = .init(title: file.name, excerpt: String(file.text.prefix(600)))
                    }
                }
                let correction = row.correctionIndex.flatMap { clarifications.indices.contains($0) ? clarifications[$0] : nil }
                return .init(token: token, label: row.label, source: source, correction: correction, correctedTotal: row.correctedTotal)
            }
            return AgentCostCitationView(id: version.revision, rows: rows)
        }
    }
}
