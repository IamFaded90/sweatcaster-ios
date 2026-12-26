import Foundation

struct SongVersion: Codable, Equatable {
    let id: UUID
    let parent: UUID
    let instruction: String
    let created: Date

    struct Store {
        var root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FadedAI/SongVersions", isDirectory: true)
        func read(_ id: UUID) -> SongVersion? {
            let file = root.appendingPathComponent(id.uuidString + ".json")
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 16_000,
                  let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(SongVersion.self, from: data),
                  record.id == id, record.parent != id else { return nil }
            return record
        }
        /// Remove only the edit note for this ID. Parents and siblings are independent.
        func remove(_ id: UUID) throws {
            let file = root.appendingPathComponent(id.uuidString + ".json")
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            let directory = try root.resourceValues(forKeys: [.isSymbolicLinkKey])
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard directory.isSymbolicLink != true, values.isSymbolicLink != true, values.isRegularFile == true
            else { throw CocoaError(.fileWriteInvalidFileName) }
            try FileManager.default.removeItem(at: file)
        }

        func save(_ record: SongVersion) throws {
            guard record.id != record.parent, (1...800).contains(record.instruction.count) else { throw CocoaError(.fileWriteInvalidFileName) }
            if let previous = read(record.id) {
                guard previous == record else { throw CocoaError(.fileWriteFileExists) }
                return
            }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: root.appendingPathComponent(record.id.uuidString + ".json"), options: .atomic)
        }
    }
}

enum SongRevisionPlan {
    /// Build the remix draft for a revision. Without `revisedLyrics` the
    /// source lyrics are copied and — because the draft keeps the default
    /// recorded-vocal remix — the original recorded vocal is preserved and
    /// mixed over the new backing on both the phone and PC routes.
    /// With `revisedLyrics` the edited text is used instead, and recorded-
    /// vocal preservation is explicitly turned off: changed words cannot be
    /// sung by the preserved vocal, so the revision becomes a full
    /// regeneration with a newly generated voice.
    static func draft(source: SongJob, instruction: String, id: UUID = UUID(), language: String = "da",
                      revisedLyrics: String? = nil) throws -> SongDraft {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.state == "completed", source.seconds.isFinite, (10...180).contains(source.seconds),
              (1...800).contains(text.count), id != source.id else { throw CocoaError(.fileReadCorruptFile) }
        var draft = SongDraft()
        draft.id = id; draft.title = String(source.title.prefix(82)) + " · ny version"
        draft.prompt = "Requested change: " + text + "\nOriginal style: " + String(source.prompt.prefix(600))
        draft.lyrics = source.lyrics; draft.mode = .remix; draft.seconds = source.seconds
        draft.instrumental = source.instrumental; draft.language = language; draft.enhancePrompt = false
        if let revisedLyrics {
            let trimmed = revisedLyrics.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !source.instrumental, !trimmed.isEmpty, revisedLyrics.count <= 6_000 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            draft.lyrics = revisedLyrics
            if revisedLyrics != source.lyrics { draft.preserveRecordedVocal = false }
        }
        return draft
    }
}

/// Narrow, explicit edits can preserve the whole recording instead of regenerating it.
enum SongBassEdit: Double, Sendable {
    case more = 4, less = -4
    static func parse(_ instruction: String) -> Self? {
        var text = instruction.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
        for clause in ["behold omkvædet og ", "keep the chorus and ", " og behold omkvædet", " and keep the chorus", "giv den ", "give it "] {
            text = text.replacingOccurrences(of: clause, with: "")
        }
        switch text {
        case "mere bas", "lidt mere bas", "more bass", "a little more bass": return .more
        case "mindre bas", "lidt mindre bas", "less bass", "a little less bass": return .less
        default: return nil
        }
    }
    struct Filter {
        private var low = 0.0
        private let alpha: Double
        private let boost: Double
        init(sampleRate: Double, edit: SongBassEdit) {
            alpha = 1 - exp(-2 * Double.pi * 120 / max(1, sampleRate))
            boost = pow(10, edit.rawValue / 20) - 1
        }
        mutating func sample(_ input: Float) -> Float {
            low += alpha * (Double(input) - low)
            return Float(Double(input) + boost * low)
        }
    }
}
