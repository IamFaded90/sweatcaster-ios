import Foundation
import AVFoundation
import SwiftUI
import VideoEditorKit

struct GamingClip: Codable, Identifiable, Sendable {
    struct Revision: Codable, Sendable {
        var edited: String?
        var voice: String?
        var thumbnail: String?
        var duration: Double
        var settings: VideoEditingConfiguration?
        /// Plan 11 (05B): hvornår denne version blev den aktuelle (gemt).
        /// Valgfrit med nil-standard, så gamle library.json stadig afkodes;
        /// ældre versioner uden feltet vises ærligt uden tidspunkt.
        var savedAt: Date? = nil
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
    /// Plan 5 (07B): navngivne kapitler fra rigtige tidskoder. Valgfrit felt
    /// med standardværdi nil, så gamle library.json uden feltet stadig afkodes.
    struct Chapter: Codable, Equatable, Sendable {
        var time: Double
        var name: String
    }
    var chapters: [Chapter]? = nil
    /// Plan 11 (05B): seneste chat-plan fra GamingClipChat, autosavet på
    /// klippet, så den gendannes ved genåbning. Valgfri, nil-standard.
    var chatPlan: GamingEditPlan? = nil
    struct ChatMusic: Codable, Equatable, Sendable {
        let id: UUID
        let ext: String
        let title: String
        let start: Double
        let length: Double
        let volume: Float
        let fade: Double
        let duration: Double
        var fileName: String { "plan-music-" + id.uuidString + "." + ext }
        var valid: Bool {
            !ext.isEmpty && ext.count <= 12 && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
                && title.count <= 240 && start.isFinite && start >= 0 && duration.isFinite && duration > start
                && length.isFinite && length > 0 && length <= duration - start + 0.1
                && (0...1).contains(volume) && (0...5).contains(fade)
        }
    }
    var chatMusic: ChatMusic? = nil
    /// Plan 11 (05B): ugemt editor-kladde (autosave fra VideoEditorKit via
    /// onEditingConfigurationChanged) + dens gemmetidspunkt. Ingen af dem
    /// er en renderet version; onSavedVideo/save(...) er fortsat den
    /// eneste rigtige gemning. Valgfrie, nil-standard.
    var draftSettings: VideoEditingConfiguration? = nil
    var draftUpdated: Date? = nil
    var revision: Revision { .init(edited: edited, voice: voice, thumbnail: thumbnail, duration: duration, settings: settings) }
    var safe: Bool {
        duration.isFinite && duration > 0 && [original, edited, voice, thumbnail, subtitles].compactMap { $0 }.allSatisfy(ArcadeFilePolicy.isLeaf)
            && (revisions?.count ?? 0) <= 3 && (revisions ?? []).allSatisfy(\.safe)
            && (chapters?.count ?? 0) <= 50
            && (chapters ?? []).allSatisfy { $0.time.isFinite && $0.time >= 0 && $0.time <= duration && $0.name.count <= 120 }
    }
}

enum GamingClipError: LocalizedError {
    case invalidVideo, invalidLibrary, noTrack, exportFailed, selection, invalidAudio, sourceClipRemoved
    var errorDescription: String? {
        switch self {
        case .invalidVideo: "Videoen kunne ikke åbnes. Vælg en lokal video fra Fotos eller Filer."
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
    /// Plan 11 (05B): fast filnavn til kladdens stemmefil i klippets mappe.
    /// Fast navn, så kladden ikke behøver et ekstra felt til filnavnet.
    static let draftVoiceName = "voice-draft.m4a"
    // Import the original Danish sidecar once. Saved edits (including
    // deliberately removed subtitles) always win when the editor reopens.
    nonisolated static func captionSettings(_ text: String, duration: Double) -> VideoEditingConfiguration? {
        guard duration.isFinite, duration > 0, (1...32_000).contains(text.utf8.count) else { return nil }
        func time(_ stamp: String) -> Double? {
            let parts = stamp.split(whereSeparator: { $0 == ":" || $0 == "," })
            guard parts.count == 4, let h = Int(parts[0]), let m = Int(parts[1]),
                  let s = Int(parts[2]), let ms = Int(parts[3]), (0...23).contains(h),
                  (0...59).contains(m), (0...59).contains(s), (0...999).contains(ms) else { return nil }
            return Double(h * 3600 + m * 60 + s) + Double(ms) / 1000
        }
        var entries: [EditableTranscriptSegment] = []
        let plain = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        for block in plain.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n")
            guard lines.count >= 3, entries.count < 120 else { return nil }
            let bounds = lines[1].components(separatedBy: " --> ")
            let words = lines.dropFirst(2).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard bounds.count == 2, let start = time(bounds[0]), let stop = time(bounds[1]),
                  start >= (entries.last?.timeMapping.sourceEndTime ?? 0), stop > start, start < duration,
                  !words.isEmpty else { return nil }
            let span = TranscriptTimeMapping(sourceStartTime: start, sourceEndTime: min(duration, stop))
            entries.append(.init(id: UUID(), timeMapping: span, originalText: words, editedText: words))
        }
        guard !entries.isEmpty else { return nil }
        var settings = VideoEditingConfiguration.initial
        settings.transcript = .init(featureState: .loaded, document: .init(segments: entries))
        settings.presentation.selectedTool = .transcript
        return settings
    }

    nonisolated func configuration(_ clip: GamingClip) -> VideoEditingConfiguration? {
        guard var settings = clip.draftSettings ?? clip.settings else {
            guard let file = subtitleURL(clip),
                  (try? LocalFileStore.checkedFileSize(file, maximumBytes: 32_000)) != nil,
                  let srt = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            return Self.captionSettings(srt, duration: clip.duration)
        }
        if clip.draftSettings != nil {
            // Plan 11 (05B): genåbning genoptager kladden. Kladdens stemme
            // blev kopieret ind i klippets mappe af saveDraft; peg på den,
            // eller ryd stemmen, hvis filen ikke længere findes.
            if settings.audio.recordedClip != nil {
                let draftVoice = folder(clip).appendingPathComponent(Self.draftVoiceName)
                if FileManager.default.fileExists(atPath: draftVoice.path) { settings.audio.recordedClip?.url = draftVoice }
                else { settings.audio.recordedClip = nil }
            }
            return settings
        }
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
    /// Only the two public generators supply these URLs. Private renders
    /// live elsewhere and must never be copied into the shared clip library.
    @MainActor static func studioFolder(for source: URL) -> URL? {
        guard source.isFileURL, source.pathExtension.lowercased() == "mp4" else { return nil }
        let folder = source.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let stem = source.deletingPathExtension().lastPathComponent
        if folder.path == PhoneVideoStudio.publicOutput.resolvingSymlinksInPath().standardizedFileURL.path,
           UUID(uuidString: stem) != nil { return PhoneVideoStudio.publicOutput }
        let temporary = FileManager.default.temporaryDirectory
        if folder.path == temporary.resolvingSymlinksInPath().standardizedFileURL.path,
           stem.hasPrefix("Sweat-"), UUID(uuidString: String(stem.dropFirst(6))) != nil { return temporary }
        return nil
    }

    /// The PC supplies a new temporary filename on every download. Derive
    /// identity from the bytes and keep all edits on the first imported copy.
    func studioClip(_ source: URL, title: String) async throws -> GamingClip {
        guard let folder = await Self.studioFolder(for: source) else { throw GamingClipError.invalidVideo }
        let file = try LocalFileStore.safeWriteURL(source, within: folder)
        let size = try LocalFileStore.checkedFileSize(file, maximumBytes: LocalFileStore.maximumVideoBytes)
        guard size > 0 else { throw GamingClipError.invalidVideo }
        let hash = try await StudioImageFileValidation.digest(at: file, expectedBytes: Int64(size)) { _ in }
        try Task.checkCancellation()
        let parts = [hash.prefix(8), hash.dropFirst(8).prefix(4), hash.dropFirst(12).prefix(4),
                     hash.dropFirst(16).prefix(4), hash.dropFirst(20).prefix(12)]
        guard let id = UUID(uuidString: parts.joined(separator: "-")) else { throw GamingClipError.invalidVideo }
        if try !load().contains(where: { $0.id == id }) {
            let name = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(96))
            do {
                _ = try await importClip(file, title: name.isEmpty ? "Videostudie" : name, id: id)
            } catch GamingClipError.invalidLibrary {
                // importClip suspends while AVFoundation reads the track.
                // A concurrent request may have committed the same clip.
                guard try load().contains(where: { $0.id == id }) else { throw GamingClipError.invalidLibrary }
            }
        }
        guard let clip = try load().first(where: { $0.id == id }),
              try LocalFileStore.checkedFileSize(original(clip), maximumBytes: LocalFileStore.maximumVideoBytes) == size
        else { throw GamingClipError.invalidLibrary }
        return clip
    }

    func importClip(_ source: URL, title: String? = nil, parentID: UUID? = nil, id: UUID = UUID(),
                    subtitleText: String? = nil) async throws -> [GamingClip] {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, !(try await asset.loadTracks(withMediaType: .video)).isEmpty else { throw GamingClipError.invalidVideo }
        try Task.checkCancellation()
        let ext = ["mov", "mp4", "m4v"].contains(source.pathExtension.lowercased()) ? source.pathExtension.lowercased() : "mov"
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
    /// Stage both children before publishing either. The parent and its edits remain untouched.
    func splitOriginal(_ parent: GamingClip, at position: Double) async throws -> [GamingClip] {
        let asset = AVURLAsset(url: original(parent))
        let end = try await asset.load(.duration)
        guard position.isFinite, end.seconds.isFinite, position >= 0.1, end.seconds - position >= 0.1 else {
            throw GamingClipError.invalidVideo
        }
        let cut = CMTime(seconds: position, preferredTimescale: max(600, end.timescale))
        let ranges = [CMTimeRange(start: .zero, end: cut), CMTimeRange(start: cut, end: end)]
        var children: [GamingClip] = []
        var staged: [URL] = []
        var committed = false
        defer { if !committed { for url in staged { try? FileManager.default.removeItem(at: url) } } }
        for (index, range) in ranges.enumerated() {
            try Task.checkCancellation()
            var child = GamingClip(id: UUID(), title: String(parent.title.prefix(80)) + " · Del " + String(index + 1),
                                   original: "original.mp4", duration: range.duration.seconds, updated: Date(), parentID: parent.id)
            let directory = folder(child)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            staged.append(directory)
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw GamingClipError.exportFailed
            }
            exporter.timeRange = range
            let url = original(child)
            try await exporter.export(to: url, as: .mp4)
            try await AssistantMediaCheck.media(at: url, video: true, expectedDuration: range.duration.seconds)
            child.duration = try await AVURLAsset(url: url).load(.duration).seconds
            guard child.safe else { throw GamingClipError.invalidVideo }
            children.append(child)
        }
        try Task.checkCancellation()
        var clips = try load()
        guard clips.contains(where: { $0.id == parent.id }) else { throw GamingClipError.sourceClipRemoved }
        clips.insert(contentsOf: children, at: 0)
        try persist(clips)
        committed = true
        return clips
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
            // Plan 11 (05B): den afgående version får sit reelle
            // gemmetidspunkt (old.updated) med som revision.
            var departing = old.revision
            departing.savedAt = old.updated
            clip.revisions = Array(([departing] + (old.revisions ?? [])).prefix(3))
            clip.edited = edited; clip.settings = settings; clip.duration = result.metadata.duration; clip.updated = Date()
            // Plan 11 (05B): kladden er nu den gemte version — ryd den.
            clip.draftSettings = nil; clip.draftUpdated = nil
            guard clip.safe else { throw GamingClipError.exportFailed }
            clips[i] = clip; try persist(clips)
            // Retain original and three actual prior versions; clean only evicted resources after commit.
            let retained = Set(([clip.original, clip.edited, clip.voice, clip.thumbnail].compactMap { $0 })
                + (clip.revisions ?? []).flatMap { [$0.edited, $0.voice, $0.thumbnail].compactMap { $0 } })
            let prior = [old.revision] + (old.revisions ?? [])
            for name in Set(prior.flatMap({ [$0.edited, $0.voice, $0.thumbnail].compactMap { $0 } })) where !retained.contains(name) {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
            // Plan 11 (05B): kladdens stemmefil er kopieret til den nye
            // versions egen stemmefil ovenfor og kan nu fjernes.
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(Self.draftVoiceName))
            return clips
        } catch { for file in added { try? FileManager.default.removeItem(at: file) }; throw error }
    }
    /// Plan 5 (07B): gem kapitler på klippet. Valideres af GamingClip.safe
    /// (tider inden for varigheden, navne ≤ 120 tegn), før der persisteres.
    func setChapters(_ chapters: [GamingClip.Chapter], for id: UUID) throws -> [GamingClip] {
        var clips = try load()
        guard let i = clips.firstIndex(where: { $0.id == id }) else { throw GamingClipError.invalidLibrary }
        var clip = clips[i]
        clip.chapters = chapters.isEmpty ? nil : chapters.sorted { $0.time < $1.time }
        clip.updated = Date()
        guard clip.safe else { throw GamingClipError.invalidLibrary }
        clips[i] = clip
        try persist(clips)
        return clips
    }
    /// Plan 11 (05B): autosave af chat-planen på klippet (samme mønster som
    /// setChapters: validér før persist). Planen valideres med segments mod
    /// klippets varighed; planens egen trimEnd bruges som mindste horisont,
    /// fordi videosporets varighed kan afvige få millisekunder fra den
    /// gemte metadata-varighed. Sætter bevidst ikke clip.updated, så
    /// autosave ikke omordner biblioteket, mens man redigerer.
    func setChatPlan(_ plan: GamingEditPlan?, for id: UUID,
                     music: GamingClip.ChatMusic? = nil, source: URL? = nil) throws -> [GamingClip] {
        var clips = try load()
        guard let i = clips.firstIndex(where: { $0.id == id }) else { throw GamingClipError.invalidLibrary }
        var clip = clips[i]
        if let plan {
            guard (try? plan.segments(duration: max(clip.duration, plan.trimEnd))) != nil else { throw GamingClipError.invalidLibrary }
        }
        let previous = clip.chatMusic
        let directory = folder(clip)
        var newFile: URL?
        var committed = false
        defer { if !committed, let newFile { try? FileManager.default.removeItem(at: newFile) } }
        if let music {
            guard music.valid, let source, source.isFileURL else { throw GamingClipError.invalidAudio }
            let target = directory.appendingPathComponent(music.fileName)
            if previous?.fileName != music.fileName || !FileManager.default.fileExists(atPath: target.path) {
                guard try LocalFileStore.checkedFileSize(source, maximumBytes: 512_000_000) > 0 else { throw GamingClipError.invalidAudio }
                try FileManager.default.copyItem(at: source, to: target)
                newFile = target
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
            }
        }
        clip.chatMusic = music
        clip.chatPlan = plan
        guard clip.safe else { throw GamingClipError.invalidLibrary }
        clips[i] = clip
        try persist(clips)
        committed = true
        if let previous, previous.valid, previous.fileName != music?.fileName {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(previous.fileName))
        }
        return clips
    }
    /// Plan 11 (05B): autosave af en ugemt editor-kladde. Skriver kun, når
    /// continuousSaveFingerprint reelt har ændret sig i forhold til den
    /// gemte kladde/det gemte settings; stemmefilens URL normaliseres væk
    /// før sammenligning, fordi kladden remapper den til klippets mappe.
    /// Stemmen kopieres ind i klippets mappe under det faste kladdenavn,
    /// ellers peger kladden på pakkens temp-fil, og stemmen forsvinder.
    /// Sætter bevidst ikke clip.updated (autosave må ikke omordne listen).
    func saveDraft(_ configuration: VideoEditingConfiguration, for id: UUID) throws -> [GamingClip] {
        var clips = try load()
        guard let i = clips.firstIndex(where: { $0.id == id }) else { throw GamingClipError.invalidLibrary }
        var clip = clips[i]
        let directory = folder(clip)
        let draftVoice = directory.appendingPathComponent(Self.draftVoiceName)
        func fingerprint(_ value: VideoEditingConfiguration) -> VideoEditingConfiguration {
            var copy = value
            if copy.audio.recordedClip != nil { copy.audio.recordedClip?.url = draftVoice }
            return copy.continuousSaveFingerprint
        }
        if let current = clip.draftSettings ?? clip.settings,
           fingerprint(current) == fingerprint(configuration) { return clips }
        var draft = configuration
        if let audio = draft.audio.recordedClip {
            if audio.url.standardizedFileURL != draftVoice.standardizedFileURL {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: draftVoice.path) { try FileManager.default.removeItem(at: draftVoice) }
                try FileManager.default.copyItem(at: audio.url, to: draftVoice)
            }
            draft.audio.recordedClip?.url = draftVoice
        } else if FileManager.default.fileExists(atPath: draftVoice.path) {
            try FileManager.default.removeItem(at: draftVoice)
        }
        clip.draftSettings = draft
        clip.draftUpdated = Date()
        guard clip.safe else { throw GamingClipError.invalidLibrary }
        clips[i] = clip
        try persist(clips)
        return clips
    }
    /// Plan 11 (05B): restorePrevious bevaret som tynd wrapper (index 0),
    /// så eksisterende kaldere (bl.a. AssistantArtifactEditor) ikke brydes.
    func restorePrevious(_ id: UUID) throws -> GamingClip {
        try restoreRevision(at: 0, for: id)
    }
    /// Plan 11 (05B): gendan en vilkårlig gemt version. Den aktuelle version
    /// bytter plads med den gendannede i revisionslisten, så gendannelsen
    /// selv er reversibel, og loftet på 3 revisioner bevares uændret.
    func restoreRevision(at index: Int, for id: UUID) throws -> GamingClip {
        var clips = try load()
        guard let i = clips.firstIndex(where: { $0.id == id }) else { throw GamingClipError.invalidLibrary }
        if index == 0, clips[i].revisions?.isEmpty != false, let parent = clips[i].parentID,
           let original = clips.first(where: { $0.id == parent }) {
            guard (try playback(original).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else { throw GamingClipError.invalidVideo }
            return original
        }
        guard let revisions = clips[i].revisions, revisions.indices.contains(index) else { throw GamingClipError.invalidLibrary }
        let previous = revisions[index]
        var clip = clips[i]
        let target = folder(clip).appendingPathComponent(previous.edited ?? clip.original)
        guard (try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else { throw GamingClipError.invalidVideo }
        // Keep the version being left, making a mistaken undo reversible too.
        var abandoned = clip.revision
        abandoned.savedAt = clip.updated
        var swapped = revisions
        swapped[index] = abandoned
        clip.revisions = swapped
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
    func openStudioClip(_ source: URL, title: String) async throws -> GamingClip {
        guard !working else { throw GamingClipError.exportFailed }
        working = true
        defer { working = false }
        let clip = try await GamingClipStorage.shared.studioClip(source, title: title)
        clips = try await GamingClipStorage.shared.load()
        guard let current = clips.first(where: { $0.id == clip.id }) else { throw GamingClipError.sourceClipRemoved }
        notice = nil
        return current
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
    /// Runde D (07F): fortryd sidste klipning. Genbruger lagets eksisterende
    /// restorePrevious, som bytter med den forrige version uden at overskrive
    /// originalen — den version, man forlader, gemmes selv som revision.
    func restorePrevious(_ clip: GamingClip) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            _ = try await GamingClipStorage.shared.restorePrevious(clip.id)
            clips = try await GamingClipStorage.shared.load()
            notice = "Den forrige version er gendannet. Originalen er uændret."
        } catch { notice = "Der var ingen tidligere version at gendanne: " + error.localizedDescription }
    }
    /// Plan 11 (05B): gendan en vilkårlig version fra versionslisten.
    func restoreRevision(at index: Int, for clip: GamingClip) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            _ = try await GamingClipStorage.shared.restoreRevision(at: index, for: clip.id)
            clips = try await GamingClipStorage.shared.load()
            notice = "Versionen er gendannet. Originalen er uændret."
        } catch { notice = "Versionen kunne ikke gendannes: " + error.localizedDescription }
    }
    /// Plan 11 (05B): autosave af chat-planen. Sætter bevidst ikke working
    /// og melder kun fejl, så autosave ikke forstyrrer chatten.
    func setChatPlan(_ plan: GamingEditPlan?, for clip: GamingClip, music: GamingClip.ChatMusic?, source: URL?) async {
        do { clips = try await GamingClipStorage.shared.setChatPlan(plan, for: clip.id, music: music, source: source) }
        catch { notice = "Chat-planen kunne ikke autosaves: " + error.localizedDescription }
    }
    /// Plan 11 (05B): autosave af editor-kladden. Fejl meldes ikke som
    /// notice: editoren er åben ovenpå, og næste ændring prøver igen.
    /// Den manuelle gemning (save) er upåvirket af kladdefejl.
    func saveDraft(_ configuration: VideoEditingConfiguration, for clip: GamingClip) async {
        do { clips = try await GamingClipStorage.shared.saveDraft(configuration, for: clip.id) }
        catch { /* kladde-autosave prøver igen ved næste ændring */ }
    }
    /// Plan 5 (07B): kapitelredigering fra GamingClipChat.
    func setChapters(_ chapters: [GamingClip.Chapter], for clip: GamingClip) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            clips = try await GamingClipStorage.shared.setChapters(chapters, for: clip.id)
            notice = chapters.isEmpty ? "Kapitlerne er fjernet." : "Kapitlerne er gemt på klippet."
        } catch { notice = "Kapitlerne kunne ikke gemmes: " + error.localizedDescription }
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
