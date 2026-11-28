import Foundation
import AVFoundation
import SwiftUI
import VideoEditorKit

struct GamingClip: Codable, Identifiable, Sendable {
    var id: UUID
    var title: String
    var original: String
    var edited: String?
    var voice: String?
    var thumbnail: String?
    var duration: Double
    var updated: Date
    var settings: VideoEditingConfiguration?
    var safe: Bool {
        duration.isFinite && duration > 0 && [original, edited, voice, thumbnail].compactMap { $0 }.allSatisfy(ArcadeFilePolicy.isLeaf)
    }
}

enum GamingClipError: LocalizedError {
    case invalidVideo, invalidLibrary, noTrack, exportFailed, selection, invalidAudio
    var errorDescription: String? {
        switch self {
        case .invalidVideo: "Videoen kunne ikke åbnes. Vælg en lokal video fra Fotos eller Filer."
        case .invalidLibrary: "Klipbiblioteket kunne ikke læses. Dine videofiler er bevaret."
        case .noTrack: "Et af klippene mangler et læsbart videospor."
        case .exportFailed: "Videoen kunne ikke gemmes. Tjek ledig plads, og prøv igen."
        case .selection: "Vælg mellem 2 og 12 klip til din montage."
        case .invalidAudio: "Lyden eller det valgte uddrag kunne ikke åbnes. Vælg en lokal lydfil, og kontrollér start og længde."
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
    func importClip(_ source: URL, title: String? = nil) async throws -> [GamingClip] {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, !(try await asset.loadTracks(withMediaType: .video)).isEmpty else { throw GamingClipError.invalidVideo }
        try Task.checkCancellation()
        let ext = ["mov", "mp4", "m4v"].contains(source.pathExtension.lowercased()) ? source.pathExtension.lowercased() : "mov"
        let clip = GamingClip(id: UUID(), title: title ?? ArcadeFilePolicy.readableTitle(source.lastPathComponent), original: "original." + ext, duration: duration, updated: Date())
        let directory = folder(clip)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try FileManager.default.copyItem(at: source, to: original(clip))
            try Task.checkCancellation()
            // Re-read after the asynchronous metadata inspection: another import may have finished.
            var clips = try load(); clips.insert(clip, at: 0); try persist(clips)
            return clips
        } catch { try? FileManager.default.removeItem(at: directory); throw error }
    }
    func save(_ result: SavedVideo, for id: UUID) throws -> [GamingClip] {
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
            clip.edited = edited; clip.settings = settings; clip.duration = result.metadata.duration; clip.updated = Date()
            guard clip.safe else { throw GamingClipError.exportFailed }
            let old = clips[i]
            clips[i] = clip; try persist(clips)
            // Only obsolete edited resources are removed after the new index is durable.
            for name in [old.edited, old.voice, old.thumbnail].compactMap({ $0 }) where ![clip.edited, clip.voice, clip.thumbnail].contains(name) {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
            return clips
        } catch { for file in added { try? FileManager.default.removeItem(at: file) }; throw error }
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
        do { clips = try await GamingClipStorage.shared.importClip(url, title: title); notice = "Klar til at redigere." }
        catch { notice = error.localizedDescription }
    }
    func save(_ result: SavedVideo, for id: UUID) async {
        working = true; notice = "Gemmer din redigering …"
        defer { working = false }
        do { clips = try await GamingClipStorage.shared.save(result, for: id); notice = "Gemt. Dit originalklip er bevaret." }
        catch { notice = "Redigeringen kunne ikke gemmes: " + error.localizedDescription }
    }
}
