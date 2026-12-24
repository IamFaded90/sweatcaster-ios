import Foundation

struct CreativeProject: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case invitation = "Invitation", poster = "Plakat", room = "Agentrum", story = "Historie"
        var id: Self { self }
    }
    struct Draft: Codable, Equatable { let title, text, imagePrompt: String }
    struct Revision: Codable, Identifiable {
        var id = UUID()
        let savedAt: Date
        let project: CreativeProject
    }
    var id = UUID()
    let botID: UUID
    var kind = Kind.invitation
    var brief = ""
    var title = ""
    var text = ""
    var imagePrompt = ""
    var imageName: String?
    var hasVoice = false
    var hasPDF = false
    var voiceID: String?
    var publishedRoomID: UUID?
    var musicID: String?
    var musicTitle: String?
    var musicArtist: String?
    var updated = Date.now
    static func request(_ text: String, botID: UUID) -> Self? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = clean.range(of: #"^(?:(?:kan|vil) du (?:lige )?)?(?:lav(?:e)?|skab(?:e)?) (?:mig )?(?:en |et )?(invitation|plakat|kreativt forløb)\b"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        var value = Self(botID: botID); value.brief = String(clean.prefix(2_000))
        value.kind = clean[range].localizedCaseInsensitiveContains("plakat") ? .poster : .invitation
        return value
    }
    static func draft(_ answer: String) throws -> Draft {
        let cleaned = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let bytes = cleaned.data(using: .utf8), bytes.count < 40_000 else { throw Failure.invalid }
        let draft = try JSONDecoder().decode(Draft.self, from: bytes)
        guard !draft.title.isEmpty, draft.title.count <= 160, !draft.text.isEmpty,
              draft.text.count <= 8_000, !draft.imagePrompt.isEmpty, draft.imagePrompt.count <= 1_000 else { throw Failure.invalid }
        return draft
    }
    enum Failure: LocalizedError {
        case invalid
        var errorDescription: String? { "Forslaget kunne ikke bruges. Du kan skrive eller rette teksten selv og fortsætte." }
    }
    enum ReviewError: LocalizedError {
        case changed
        var errorDescription: String? { "Indholdet har ændret sig. Gå tilbage, og åbn en ny forhåndsvisning." }
    }

    struct FileReview {
        enum Kind: String { case audio = "narration.wav", pdf = "project.pdf" }
        let projectID: UUID
        let kind: Kind
        let data: Data
        let previous: Data?
        fileprivate let savedProject: Data?
    }
    struct Store {
        var root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FadedAI/CreativeProjects", isDirectory: true)
        func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true) }
        func asset(_ id: UUID, name: String) -> URL? {
            guard ["narration.wav", "project.pdf"].contains(name) else { return nil }
            return folder(id).appendingPathComponent(name)
        }
        private func contents(_ file: URL) throws -> Data? {
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            return try Data(contentsOf: file, options: .mappedIfSafe)
        }
        func review(_ id: UUID, kind: FileReview.Kind, data: Data) throws -> FileReview {
            guard !data.isEmpty, let target = asset(id, name: kind.rawValue) else { throw Failure.invalid }
            return try FileReview(projectID: id, kind: kind, data: data, previous: contents(target),
                                  savedProject: contents(folder(id).appendingPathComponent("project.json")))
        }
        // The reviewed bytes remain in memory. Reject an intervening replacement or deletion.
        func commit(_ review: FileReview, to project: CreativeProject) throws -> CreativeProject {
            guard review.projectID == project.id, let target = asset(project.id, name: review.kind.rawValue),
                  try contents(folder(project.id).appendingPathComponent("project.json")) == review.savedProject,
                  try contents(target) == review.previous else { throw ReviewError.changed }
            var updated = project
            updated.updated = .now
            if review.kind == .pdf { updated.hasPDF = true } else { updated.hasVoice = true }
            try FileManager.default.createDirectory(at: folder(project.id), withIntermediateDirectories: true)
            try review.data.write(to: target, options: [.atomic, .completeFileProtection])
            do { try save(updated) }
            catch {
                if let previous = review.previous { try previous.write(to: target, options: [.atomic, .completeFileProtection]) }
                else { try FileManager.default.removeItem(at: target) }
                throw error
            }
            return updated
        }
        func save(_ value: CreativeProject) throws {
            guard value.title.count <= 160, value.text.count <= 12_000, value.brief.count <= 2_000, value.imagePrompt.count <= 1_000 else { throw Failure.invalid }
            try FileManager.default.createDirectory(at: folder(value.id), withIntermediateDirectories: true)
            let file = folder(value.id).appendingPathComponent("project.json")
            if let data = try? Data(contentsOf: file), data.count < 100_000,
               let old = try? JSONDecoder().decode(CreativeProject.self, from: data),
               old.id == value.id, old.botID == value.botID,
               old.title != value.title || old.text != value.text || old.brief != value.brief ||
                old.imagePrompt != value.imagePrompt || old.imageName != value.imageName || old.kind != value.kind {
                let directory = folder(value.id).appendingPathComponent("versions", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let revision = Revision(savedAt: .now, project: old)
                try JSONEncoder().encode(revision).write(to: directory.appendingPathComponent(revision.id.uuidString + ".json"), options: .atomic)
            }
            try JSONEncoder().encode(value).write(to: file, options: .atomic)
        }
        func revisions(_ id: UUID) throws -> [Revision] {
            let directory = folder(id).appendingPathComponent("versions", isDirectory: true)
            guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
                .compactMap { url -> Revision? in
                    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 120_000,
                          let data = try? Data(contentsOf: url), let revision = try? JSONDecoder().decode(Revision.self, from: data),
                          revision.project.id == id, revision.id.uuidString == url.deletingPathExtension().lastPathComponent else { return nil }
                    return revision
                }.sorted { $0.savedAt > $1.savedAt }
        }
        func list(botID: UUID? = nil) throws -> [CreativeProject] {
            guard FileManager.default.fileExists(atPath: root.path) else { return [] }
            return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { UUID(uuidString: $0.lastPathComponent) != nil }.prefix(100).compactMap { directory in
                    let file = directory.appendingPathComponent("project.json")
                    guard let data = try? Data(contentsOf: file), data.count < 100_000,
                          let value = try? JSONDecoder().decode(CreativeProject.self, from: data),
                          value.id.uuidString.lowercased() == directory.lastPathComponent,
                          botID == nil || value.botID == botID else { return nil }
                    return value
                }.sorted { $0.updated > $1.updated }
        }
        func remove(_ id: UUID) throws {
            let target = folder(id).standardizedFileURL
            guard target.deletingLastPathComponent().path == root.standardizedFileURL.path else { throw Failure.invalid }
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        }
    }
}
