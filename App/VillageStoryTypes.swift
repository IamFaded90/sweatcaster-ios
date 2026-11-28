import Foundation

enum VillageStoryID: String, Codable, CaseIterable, Identifiable {
    case premiere, missingFilm = "missing-film"
    var id: String { rawValue }
    var title: String { self == .premiere ? "Nattepremieren" : "Den forsvundne film" }
    var subtitle: String { self == .premiere ? "En krimi med alibier, spor og en forkert forklaring." : "En lettere sag om mistanke, venskab og filmaften." }
}

struct VillageStoryBeat: Codable, Equatable {
    struct Choice: Codable, Equatable, Identifiable {
        let index: Int
        let text: String
        var id: Int { index }
    }
    let text: String
    let tags: [String]
    let choices: [Choice]
    let state: String
    func tag(_ key: String) -> String? { tags.last(where: { $0.hasPrefix(key + ":") })?.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces) }
    var room: String { ["video", "research", "cafe", "sleep"].contains(tag("room") ?? "") ? tag("room")! : "video" }
    var speaker: Int? { tag("speaker").flatMap(Int.init).flatMap { (0..<3).contains($0) ? $0 : nil } }
    var finished: Bool { choices.isEmpty }
    var clue: String? { tag("clue") }
    var mood: String { tag("mood") ?? "calm" }
    func validate() throws {
        guard !text.isEmpty, text.utf8.count <= 24_000, state.utf8.count <= 1_000_000,
              choices.count <= 20, Set(choices.map(\.index)).count == choices.count,
              choices.allSatisfy({ $0.index >= 0 && !$0.text.isEmpty && $0.text.utf8.count <= 1_000 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }
}

struct VillageStoryRecord: Codable, Equatable {
    struct Resident: Codable, Equatable, Identifiable {
        let id: UUID
        let name: String
        let figure: String
        let botID: UUID?
    }
    struct Evidence: Codable, Equatable, Identifiable {
        let id: String
        let text: String
    }
    var version = 1
    let story: VillageStoryID
    let cast: [Resident]
    var beat: VillageStoryBeat
    var evidence: [Evidence] = []
    var updated = Date.now

    mutating func advance(to next: VillageStoryBeat) {
        beat = next; updated = .now
        if let clue = next.clue, !evidence.contains(where: { $0.id == clue }) {
            evidence.append(.init(id: clue, text: next.text))
        }
    }

    struct Store {
        var file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FadedAI/village-story-v1.json")
        func load() throws -> VillageStoryRecord? {
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 2_000_000 else { throw CocoaError(.fileReadCorruptFile) }
            let record = try JSONDecoder().decode(VillageStoryRecord.self, from: Data(contentsOf: file))
            try record.beat.validate()
            guard record.version == 1, record.cast.count == 3, Set(record.cast.map(\.id)).count == 3,
                  record.evidence.count <= 30 else { throw CocoaError(.fileReadCorruptFile) }
            return record
        }
        func save(_ record: VillageStoryRecord) throws {
            try record.beat.validate()
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: file, options: .atomic)
        }
        func remove() throws {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }
}
