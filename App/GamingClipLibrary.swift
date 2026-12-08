import Foundation
import AVFoundation
import SwiftUI
import VideoEditorKit
import PhoneAgentCore

struct GamingClip: Codable, Identifiable, Sendable {
    struct Revision: Codable, Sendable {
        var edited: String?
        var voice: String?
        var thumbnail: String?
        var duration: Double
        var settings: VideoEditingConfiguration?
        var safe: Bool {
            duration.isFinite && duration > 0 && [edited, voice, thumbnail].compactMap { $0 }.allSatisfy(ArcadeFilePolicy.isLeaf)
        }
    }
    var id: UUID
    var title: String
    var original: String
    var edited: String?
    var voice: String?
    var thumbnail: String?
    var duration: Double
    var updated: Date
    var settings: VideoEditingConfiguration?
    var revisions: [Revision]? = nil
    var parentID: UUID? = nil
    var subtitles: String? = nil
    var revision: Revision { .init(edited: edited, voice: voice, thumbnail: thumbnail, duration: duration, settings: settings) }
    var safe: Bool {
        duration.isFinite && duration > 0 && [original, edited, voice, thumbnail, subtitles].compactMap { $0 }.allSatisfy(ArcadeFilePolicy.isLeaf)
            && (revisions?.count ?? 0) <= 3 && (revisions ?? []).allSatisfy(\.safe)
    }
}

enum GamingClipError: LocalizedError {
    case invalidVideo, invalidLibrary, noTrack, exportFailed, selection, invalidAudio, sourceClipRemoved, incompleteCopy
    var errorDescription: String? {
        switch self {
        case .invalidVideo: "Videoen kunne ikke åbnes. Vælg en lokal video fra Fotos eller Filer."
        case .incompleteCopy: "Kopien blev ikke komplet. Originalen er bevaret. Prøv at importere klippet igen."
        case .invalidLibrary: "Klipbiblioteket kunne ikke læses. Dine videofiler er bevaret."
        case .noTrack: "Et af klippene mangler et læsbart videospor."
        case .exportFailed: "Videoen kunne ikke gemmes. Tjek ledig plads, og prøv igen."
        case .selection: "Vælg mellem 2 og 12 klip til din montage."
        case .invalidAudio: "Lyden eller det valgte uddrag kunne ikke åbnes. Vælg en lokal lydfil, og kontrollér start og længde."
        case .sourceClipRemoved: "Det oprindelige klip er slettet fra FadedAI. Vælg et klip fra biblioteket igen."
        }
    }
}

actor GamingClipStorage {
    static let shared = GamingClipStorage()
    nonisolated let root: URL
    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("GamingClips", isDirectory: true)
    }
    nonisolated func folder(_ clip: GamingClip) -> URL { root.appendingPathComponent(clip.id.uuidString, isDirectory: true) }
    nonisolated func original(_ clip: GamingClip) -> URL { folder(clip).appendingPathComponent(clip.original) }
    nonisolated func playback(_ clip: GamingClip) -> URL { folder(clip).appendingPathComponent(clip.edited ?? clip.original) }
    nonisolated func subtitleURL(_ clip: GamingClip) -> URL? {
        guard let name = clip.subtitles, ArcadeFilePolicy.isLeaf(name) else { return nil }
        return folder(clip).appendingPathComponent(name)
    }
    nonisolated func configuration(_ clip: GamingClip) -> VideoEditingConfiguration? {
        guard var settings = clip.settings else { return nil }
        if let voice = clip.voice, ArcadeFilePolicy.isLeaf(voice) { settings.audio.recordedClip?.url = folder(clip).appendingPathComponent(voice) }
        else { settings.audio.recordedClip = nil }
        return settings
    }
    private var index: URL { root.appendingPathComponent("library.json") }
    func load() throws -> [GamingClip] {
        guard FileManager.default.fileExists(atPath: index.path) else { return [] }
        let clips = try JSONDecoder().decode([GamingClip].self, from: Data(contentsOf: index))
        guard clips.allSatisfy(\.safe), Set(clips.map(\.id)).count == clips.count else { throw GamingClipError.invalidLibrary }
        return clips.sorted { $0.updated > $1.updated }
    }
    private func persist(_ clips: [GamingClip]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(clips).write(to: index, options: .atomic)
    }
    func remove(_ id: UUID) throws -> [GamingClip] {
        let clips = try load()
        guard clips.contains(where: { $0.id == id }) else { return clips }
        let remaining = clips.filter { $0.id != id }
        try LibraryItemDeletion.remove(id, root: root, commit: { try persist(remaining) }, rollback: { try persist(clips) })
        return remaining
    }
    func importClip(_ source: URL, title: String? = nil, parentID: UUID? = nil, id: UUID = UUID(),
                    subtitleText: String? = nil,
                    progress: (@MainActor @Sendable (AgentMediaImportCheck.Phase) -> Void)? = nil) async throws -> [GamingClip] {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        await progress?(.validating)
        try Task.checkCancellation()
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, !(try await asset.loadTracks(withMediaType: .video)).isEmpty else { throw GamingClipError.invalidVideo }
        try Task.checkCancellation()
        let ext = ["mov", "mp4", "m4v"].contains(source.pathExtension.lowercased()) ? source.pathExtension.lowercased() : "mov"
        let sourceBytes = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize
        await progress?(.copying)
        try Task.checkCancellation()
        var clips = try load()
        guard !clips.contains(where: { $0.id == id }) else { throw GamingClipError.invalidLibrary }
        if let parentID, !clips.contains(where: { $0.id == parentID }) { throw GamingClipError.sourceClipRemoved }
        if let subtitleText, !(1...32_000).contains(subtitleText.utf8.count) { throw GamingClipError.exportFailed }
        let clip = GamingClip(id: id, title: title ?? ArcadeFilePolicy.readableTitle(source.lastPathComponent), original: "original." + ext, duration: duration, updated: Date(), parentID: parentID,
            subtitles: subtitleText == nil ? nil : "undertekster.srt")
        let directory = folder(clip)
        // Do not clean up a pre-existing directory on a failed or repeated import.
        guard !FileManager.default.fileExists(atPath: directory.path) else { throw GamingClipError.invalidLibrary }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try FileManager.default.copyItem(at: source, to: original(clip))
            guard AgentMediaImportCheck.acceptsCopy(at: original(clip), expectedBytes: sourceBytes) else {
                throw GamingClipError.incompleteCopy
            }
            if let subtitleText, let url = subtitleURL(clip) {
                try Data(subtitleText.utf8).write(to: url, options: .atomic)
                guard try String(contentsOf: url, encoding: .utf8) == subtitleText else { throw GamingClipError.exportFailed }
            }
            try Task.checkCancellation()
            // Index and files are changed on the storage actor without suspending.
            clips.insert(clip, at: 0); try persist(clips)
            return clips
        } catch { try? FileManager.default.removeItem(at: directory); throw error }
    }
    func save(_ result: SavedVideo, for id: UUID) async throws -> [GamingClip] {
        try await AssistantMediaCheck.media(at: result.url, video: true, expectedDuration: result.metadata.duration)
        var clips = try load()
        guard let i = clips.firstIndex(where: { $0.id == id }) else { throw GamingClipError.invalidLibrary }
        var clip = clips[i]
        let directory = folder(clip)
        let revision = UUID().uuidString
        let edited = "edit-" + revision + ".mp4"
        var added: [URL] = []
        do {
            let target = directory.appendingPathComponent(edited)
            try FileManager.default.copyItem(at: result.url, to: target); added.append(target)
            guard (try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else { throw GamingClipError.exportFailed }
            var settings = result.editingConfiguration
            clip.voice = nil
            clip.thumbnail = nil
            if let audio = settings.audio.recordedClip {
                let voice = "voice-" + revision + ".m4a"
                let audioTarget = directory.appendingPathComponent(voice)
                try FileManager.default.copyItem(at: audio.url, to: audioTarget); added.append(audioTarget)
                settings.audio.recordedClip?.url = audioTarget; clip.voice = voice
            }
            if let data = result.thumbnailData {
                let name = "cover-" + revision + ".jpg", target = directory.appendingPathComponent(name)
                try data.write(to: target, options: .atomic); added.append(target); clip.thumbnail = name
            }
            let old = clips[i]
            clip.revisions = Array(([old.revision] + (old.revisions ?? [])).prefix(3))
            clip.edited = edited; clip.settings = settings; clip.duration = result.metadata.duration; clip.updated = Date()
            guard clip.safe else { throw GamingClipError.exportFailed }
            clips[i] = clip; try persist(clips)
            // Retain original and three actual prior versions; clean only evicted resources after commit.
            let retained = Set(([clip.original, clip.edited, clip.voice, clip.thumbnail].compactMap { $0 })
                + (clip.revisions ?? []).flatMap { [$0.edited, $0.voice, $0.thumbnail].compactMap { $0 } })
            let prior = [old.revision] + (old.revisions ?? [])
            for name in Set(prior.flatMap({ [$0.edited, $0.voice, $0.thumbnail].compactMap { $0 } })) where !retained.contains(name) {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
            return clips
        } catch { for file in added { try? FileManager.default.removeItem(at: file) }; throw error }
    }
    func restorePrevious(_ id: UUID) throws -> GamingClip {
        var clips = try load()
        guard let i = clips.firstIndex(where: { $0.id == id }) else { throw GamingClipError.invalidLibrary }
        if clips[i].revisions?.isEmpty != false, let parent = clips[i].parentID,
           let original = clips.first(where: { $0.id == parent }) {
            guard (try playback(original).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else { throw GamingClipError.invalidVideo }
            return original
        }
        guard let previous = clips[i].revisions?.first else { throw GamingClipError.invalidLibrary }
        var clip = clips[i]
        let target = folder(clip).appendingPathComponent(previous.edited ?? clip.original)
        guard (try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else { throw GamingClipError.invalidVideo }
        // Keep the version being left, making a mistaken undo reversible too.
        clip.revisions = [clip.revision] + Array((clip.revisions ?? []).dropFirst())
        clip.edited = previous.edited; clip.voice = previous.voice; clip.thumbnail = previous.thumbnail
        clip.duration = previous.duration; clip.settings = previous.settings; clip.updated = Date()
        guard clip.safe else { throw GamingClipError.invalidLibrary }
        clips[i] = clip; try persist(clips)
        return clip
    }
}

@MainActor final class GamingClipLibrary: ObservableObject {
    static let shared = GamingClipLibrary()
    @Published private(set) var clips: [GamingClip] = []
    @Published private(set) var working = false
    @Published var notice: String?
    func refresh() async {
        do { clips = try await GamingClipStorage.shared.load() }
        catch { notice = error.localizedDescription }
    }
    func importClip(_ url: URL, title: String? = nil) async {
        guard !working else { return }
        working = true; notice = "Importerer video …"
        defer { working = false }
        do {
            clips = try await GamingClipStorage.shared.importClip(url, title: title, progress: { [weak self] phase in
                switch phase {
                case .validating: self?.notice = "Kontrollerer videofilen."
                case .copying: self?.notice = "Kopierer videoen til klipbiblioteket."
                }
            })
            notice = "Klar til at redigere."
        }
        catch { notice = error.localizedDescription }
    }
    func save(_ result: SavedVideo, for id: UUID) async {
        working = true; notice = "Gemmer din redigering …"
        defer { working = false }
        do { clips = try await GamingClipStorage.shared.save(result, for: id); notice = "Gemt. Dit originalklip er bevaret." }
        catch { notice = "Redigeringen kunne ikke gemmes: " + error.localizedDescription }
    }
    func remove(_ clip: GamingClip) async {
        guard !working else { notice = "Vent til den igangværende handling er færdig, og vælg derefter Slet klip igen."; return }
        working = true
        notice = "Sletter klip …"
        defer { working = false }
        do { clips = try await GamingClipStorage.shared.remove(clip.id); notice = "Klippet og dets redigeringer er slettet fra FadedAI. Originalen i Fotos eller Filer er bevaret." }
        catch { notice = "Klippet kunne ikke slettes: " + error.localizedDescription }
    }
}
