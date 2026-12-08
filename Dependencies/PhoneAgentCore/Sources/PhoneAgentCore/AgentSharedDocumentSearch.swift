import Foundation

// Adapted from OpenIntelligence SearchPassagesIntent.swift (MIT, Gunnar Hostetler,
// 0078645328416f6f60dcdfa67ea2d8bf2ac90b29). Returns source passages, not a model answer.
// FadedAI deliberately substitutes the current task's explicit selection for the active library.
public enum AgentSharedDocumentSearch {
    public static let spec = AgentToolSpec("source_search", "Søg lokalt på tværs af dokumenter, der er delt med denne opgave. JSON: query (søgeord), limit (valgfrit, maks. 8). Åbn fund med source_read og det angivne tegnindeks.")

    public struct Request: Decodable, Sendable {
        public let query: String
        let limit: Int?
        var cap: Int { min(max(limit ?? 5, 1), 8) }

        public static func decode(_ raw: String) throws -> Self {
            guard raw.utf8.count <= 2_000, let request = try? JSONDecoder().decode(Self.self, from: Data(raw.utf8)),
                  !request.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  request.query.unicodeScalars.count <= 400 else {
                throw PhoneAgentError.invalid("Søg i delte dokumenter med JSON: query (op til 400 tegn), og eventuelt limit.")
            }
            return request
        }
    }

    public struct Hit: Codable, Equatable, Sendable, Identifiable {
        public let sourceID: UUID
        public let name: String
        public let page: Int?
        public let location: String?
        public let offset: Int
        public let excerpt: String
        public var id: String { sourceID.uuidString + ":" + String(offset) }
        public var title: String {
            name + (page.map { " · side \($0)" } ?? "") + (location.map { " · " + $0 } ?? "")
        }
        public var toolText: String { "Kilde: \(title), kilde-ID \(sourceID), source_read offset \(offset)\n\(excerpt)" }
    }

    public static func search(_ request: Request, in task: AgentRecord,
                              order: (String, [String]) throws -> [Int]) throws -> [Hit] {
        let passages = try candidates(in: task)
        guard !passages.isEmpty else { return [] }
        let indices = try order(request.query, passages.map { $0.title + "\n" + $0.excerpt })
        var seen = Set<String>(), hits: [Hit] = []
        for index in indices where passages.indices.contains(index) {
            let item = passages[index]
            if seen.insert(item.id).inserted { hits.append(item) }
            if hits.count == request.cap { break }
        }
        return hits
    }

    private static func candidates(in task: AgentRecord) throws -> [Hit] {
        guard let index = task.filePassageIndex, task.context.count <= 60_000 else { return [] }
        let scalars = Array(task.context)
        var hits: [Hit] = []
        for passage in index.prefix(500) {
            try Task.checkCancellation()
            guard !task.deletedResults.contains(passage.id), !passage.range.isEmpty, passage.range.lowerBound >= 0,
                  passage.range.upperBound <= scalars.count else { continue }
            // Index comes from the explicit picker, not from headings printed inside the file.
            let clip = String(scalars[passage.range].prefix(480))
            guard !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            hits.append(.init(sourceID: passage.id, name: String(passage.name.prefix(160)), page: passage.page,
                              location: passage.location.map { String($0.prefix(160)) },
                              offset: passage.range.lowerBound, excerpt: clip))
        }
        return hits
    }

    public static func verifiedHits(in task: AgentRecord, taskID: UUID, owner: UUID) -> [Hit] {
        guard task.id == taskID, task.owner == owner else { return [] }
        let searches = task.currentReceipts.filter { $0.tool == spec.name && $0.verified && !task.deletedResults.contains($0.id) }
        guard !searches.isEmpty, let allowed = try? candidates(in: task) else { return [] }
        var seen = Set<String>(), output: [Hit] = []
        for hit in searches.reversed().flatMap({ $0.sharedDocumentHits ?? [] }) {
            if allowed.contains(hit), seen.insert(hit.id).inserted { output.append(hit) }
            if output.count == 12 { break }
        }
        return output
    }
}
