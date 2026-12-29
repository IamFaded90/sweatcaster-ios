import Foundation
import AVFoundation
import UIKit
import SwiftUI

@MainActor final class MusicLibrary: ObservableObject {
    static let shared = MusicLibrary()
    struct Playlist: Codable, Identifiable {
        var id = UUID()
        var name: String
        var tracks: [MusicTrack] = []
    }
    struct Saved: Codable {
        var favorites: [MusicTrack] = []
        var playlists: [Playlist] = []
        var downloads: [MusicTrack] = []
    }
    @Published private(set) var saved = Saved()
    @Published private(set) var recent: [MusicTrack] = []
    @Published var notice: String?
    @Published private(set) var transferred: [String: Int64] = [:]
    /// Plan 11 (M9): den forventede total fra overførslen, så UI'et kan vise
    /// både MB og procent. Mangler for overførsler uden kendt længde.
    @Published private(set) var downloadTotals: [String: Int64] = [:]
    @Published private(set) var downloading: Set<String> = []
    private let folder: URL
    private var libraryAvailable = false
    private var activeImport: URL?
    private func canChangeLibrary() -> Bool {
        guard libraryAvailable else {
            notice = "Biblioteket kunne ikke læses. Åbn appen igen, før du ændrer musikken."
            return false
        }
        return true
    }

    private static func regularFile(_ url: URL) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return info.isRegularFile == true && info.isSymbolicLink == false
    }
    private var downloads: [String: Task<Void, Never>] = [:]

    func startDownload(_ track: MusicTrack) {
        guard downloads[track.id] == nil else { return }
        downloads[track.id] = Task {
            await download(track)
            downloads[track.id] = nil
        }
    }

    func cancelDownload(_ track: MusicTrack) {
        downloads[track.id]?.cancel()
    }

    init(folder: URL? = nil) {
        self.folder = folder ?? URL.applicationSupportDirectory.appending(path: "FadedMusic", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
            let history = self.folder.appending(path: "recent.json")
            if let data = try? Data(contentsOf: history),
               let tracks = try? JSONDecoder().decode([MusicTrack].self, from: data) {
                recent = Array(tracks.prefix(16))
            }
            let file = self.folder.appending(path: "library.json")
            if FileManager.default.fileExists(atPath: file.path) {
                saved = try JSONDecoder().decode(Saved.self, from: Data(contentsOf: file))
            }
            libraryAvailable = true
            let previous = saved.downloads
            saved.downloads.removeAll { localURL($0) == nil }
            for audio in try FileManager.default.contentsOfDirectory(at: self.folder, includingPropertiesForKeys: nil)
                where audio.pathExtension == "m4a" && Self.regularFile(audio) {
                let id = audio.deletingPathExtension().lastPathComponent
                if id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil,
                   !saved.downloads.contains(where: { $0.id == id }) {
                    saved.downloads.append(.init(id: id, title: "Hentet sang", artist: "Gendannet fra telefonen"))
                }
            }
            if saved.downloads != previous { persist() }
        } catch { notice = "Musikbiblioteket kunne ikke åbnes. " + error.localizedDescription }
    }

    func toggleFavorite(_ track: MusicTrack) {
        guard canChangeLibrary() else { return }
        if saved.favorites.contains(where: { $0.id == track.id }) { saved.favorites.removeAll { $0.id == track.id } }
        else { saved.favorites.append(track) }
        MusicMix.update { $0.favorite(track.id, selected: saved.favorites.contains { $0.id == track.id }) }
        persist()
    }

    func recordPlayback(_ track: MusicTrack) {
        guard recent.first != track else { return }
        recent.removeAll { $0.id == track.id }
        recent = Array(([track] + recent).prefix(16))
        try? JSONEncoder().encode(recent).write(to: folder.appending(path: "recent.json"), options: .atomic)
    }

    func createPlaylist(_ name: String) {
        guard canChangeLibrary() else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 100 else { return }
        saved.playlists.append(.init(name: clean))
        persist()
    }

    func add(_ track: MusicTrack, to id: UUID) {
        guard canChangeLibrary() else { return }
        guard let index = saved.playlists.firstIndex(where: { $0.id == id }),
              !saved.playlists[index].tracks.contains(where: { $0.id == track.id }) else { return }
        saved.playlists[index].tracks.append(track)
        persist()
        MusicPlayer.shared.playlistAdded(track, to: id)
    }

    func remove(_ track: MusicTrack, from id: UUID) {
        guard canChangeLibrary() else { return }
        guard let i = saved.playlists.firstIndex(where: { $0.id == id }) else { return }
        saved.playlists[i].tracks.removeAll { $0.id == track.id }
        persist()
        MusicPlayer.shared.playlistRemoved(track, from: id)
    }

    func deletePlaylist(_ id: UUID) {
        guard canChangeLibrary() else { return }
        saved.playlists.removeAll { $0.id == id }
        persist()
        MusicPlayer.shared.playlistDeleted(id)
    }

    func localURL(_ track: MusicTrack) -> URL? {
        if track.id.hasPrefix("faded-song-") { return SongLibrary().localURL(track.id) }
        guard let url = downloadURL(track), Self.regularFile(url) else { return nil }
        return url
    }

    func addGenerated(_ track: MusicTrack) {
        guard canChangeLibrary() else { return }
        guard SongLibrary().localURL(track.id) != nil else { notice = "Sangfilen mangler på telefonen."; return }
        saved.downloads.removeAll { $0.id == track.id }
        saved.downloads.append(track)
        persist()
    }

    @Published private(set) var importing = false
    @Published private(set) var unlisted: [URL] = []

    func scanAudio() {
        guard libraryAvailable else { unlisted = []; return }
        let known = Set(saved.downloads.compactMap { downloadURL($0)?.lastPathComponent })
        unlisted = ((try? FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])) ?? []).filter { url in
            guard url != activeImport, !url.lastPathComponent.hasPrefix("."), ["mp3","m4a","wav"].contains(url.pathExtension.lowercased()),
                  !known.contains(url.lastPathComponent),
                  let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            else { return false }
            return info.isRegularFile == true && info.isSymbolicLink != true
        }
    }

    func deleteUnlisted(_ file: URL) {
        scanAudio()
        guard unlisted.contains(file) else { return }
        do { try FileManager.default.removeItem(at: file); scanAudio() }
        catch { notice = "Filen kunne ikke slettes." }
    }

    func importAudio(_ source: URL) async {
        guard canChangeLibrary(), !importing else { return }
        importing = true
        defer { activeImport = nil; importing = false }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.lowercased()
        guard ["mp3","m4a","wav"].contains(ext) else { notice = "Vælg MP3, M4A eller WAV."; return }
        guard let bytes = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              bytes > 0, PhoneModels.hasDownloadSpace(bytes: Int64(bytes)) else {
            notice = "Tjek filens størrelse og ledig plads på telefonen."; return
        }
        let id = "import-" + UUID().uuidString + "." + ext
        let destination = folder.appending(path: id)
        activeImport = destination
        let cover = destination.appendingPathExtension("jpg")
        var copied = false
        do {
            try await Task.detached(priority: .utility) {
                let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
                try FileManager.default.copyItem(at: source, to: destination)
            }.value
            copied = true
            try Task.checkCancellation()
            guard Self.regularFile(destination) else { throw CocoaError(.fileReadCorruptFile) }
            let asset = AVURLAsset(url: destination)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0, duration < 86_400, try await asset.load(.isPlayable),
                  !(try await asset.loadTracks(withMediaType: .audio)).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            let metadata = (try? await asset.load(.commonMetadata)) ?? []
            func field(_ key: AVMetadataKey) async -> String? {
                guard let item = metadata.first(where: { $0.commonKey == key }),
                      let raw = try? await item.load(.stringValue) else { return nil }
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : String(text.prefix(512))
            }
            var artwork: URL?
            if let item = metadata.first(where: { $0.commonKey == .commonKeyArtwork }),
               let bytes = try? await item.load(.dataValue), bytes.count < 8_000_000,
               let image = UIImage(data: bytes), let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 720, height: 720)),
               let jpeg = small.jpegData(compressionQuality: 0.88) {
                do { try jpeg.write(to: cover, options: .atomic); artwork = cover } catch {}
            }
            let title = await field(.commonKeyTitle) ?? source.deletingPathExtension().lastPathComponent
            let artist = await field(.commonKeyArtist) ?? "Ukendt kunstner"
            let album = await field(.commonKeyAlbumName)
            try Task.checkCancellation()
            var next = saved
            next.downloads.append(MusicTrack(id: id, title: title, artist: artist, artwork: artwork,
                                             duration: duration, album: album))
            try JSONEncoder().encode(next).write(to: folder.appending(path: "library.json"), options: .atomic)
            saved = next
            scanAudio()
            notice = "Importeret: " + title
        } catch {
            if copied { try? FileManager.default.removeItem(at: destination); try? FileManager.default.removeItem(at: cover) }
            notice = "Kunne ikke importere lydfilen. " + error.localizedDescription
        }
    }

    private func downloadURL(_ track: MusicTrack) -> URL? {
        if let name = MusicTrack.importName(track.id) { return folder.appending(path: name) }
        guard track.id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil else { return nil }
        return folder.appending(path: track.id + ".m4a")
    }

    func download(_ track: MusicTrack) async {
        guard canChangeLibrary(), MusicTrack.importName(track.id) == nil, !downloading.contains(track.id), localURL(track) == nil, let file = downloadURL(track) else { return }
        // Slutgennemgang punkt 5 (P5-4): pladstjek før start, som i de øvrige
        // hentefamilier — en sang kan fylde op til loftet herunder.
        guard PhoneModels.hasDownloadSpace(bytes: 100_000_000) else {
            notice = "Der er ikke plads nok på telefonen til at hente sangen."
            return
        }
        downloading.insert(track.id)
        defer { downloading.remove(track.id); transferred[track.id] = nil; downloadTotals[track.id] = nil }
        do {
            let source = try await MusicCatalog.audio(track)
            try Task.checkCancellation()
            let temporary = folder.appendingPathComponent(".download-" + UUID().uuidString + ".m4a")
            defer { try? FileManager.default.removeItem(at: temporary) }
            // Slutgennemgang punkt 5 (P5-4): standardloftet på 100 MB gælder
            // (før blev det ophævet med et eksplicit nil).
            try await YouTubeSongDownload.downloadAudio(source, to: temporary, minimumBytes: 101) { [weak self] bytes, total in
                Task { @MainActor in
                    guard let self, self.downloading.contains(track.id), bytes > (self.transferred[track.id] ?? 0) else { return }
                    self.transferred[track.id] = bytes
                    if total > 0 { self.downloadTotals[track.id] = total }
                }
            }
            let handle = try FileHandle(forReadingFrom: temporary)
            defer { try? handle.close() }
            let header = try handle.read(upToCount: 32) ?? Data()
            guard header.range(of: Data("ftyp".utf8)) != nil else { throw MusicCatalog.Failure.noAudio }
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: temporary, to: file)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var excluded = file
            try? excluded.setResourceValues(values)
            saved.downloads.append(track)
            persist()
            FadedHaptics.success()
        } catch is CancellationError { return }
        catch { if !Task.isCancelled { notice = "Sangen kunne ikke hentes. " + error.localizedDescription } }
    }

    func deleteDownload(_ track: MusicTrack) {
        guard canChangeLibrary() else { return }
        if track.id.hasPrefix("faded-song-"), let id = UUID(uuidString: String(track.id.dropFirst(11))) {
            do {
                try SongLibrary().remove(id)
                saved.downloads.removeAll { $0.id == track.id }
                saved.favorites.removeAll { $0.id == track.id }
                for index in saved.playlists.indices { saved.playlists[index].tracks.removeAll { $0.id == track.id } }
                recent.removeAll { $0.id == track.id }
                try? JSONEncoder().encode(recent).write(to: folder.appending(path: "recent.json"), options: .atomic)
                for index in MusicPlayer.shared.queue.indices.reversed() where MusicPlayer.shared.queue[index].id == track.id {
                    MusicPlayer.shared.remove(at: index)
                }
                persist()
            } catch { notice = "Sangen kunne ikke slettes. " + error.localizedDescription }
            return
        }
        guard let url = downloadURL(track) else { return }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                guard Self.regularFile(url) else { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(at: url)
            }
            saved.downloads.removeAll { $0.id == track.id }
            let cover = url.appendingPathExtension("jpg")
            if MusicTrack.importName(track.id) != nil, Self.regularFile(cover) {
                do { try FileManager.default.removeItem(at: cover) } catch { notice = "Sangen er slettet, men coveret kunne ikke fjernes." }
            }
            // Slutgennemgang punkt 5 (P5-3): samme oprydning som for
            // genererede sange — ellers blev sangen stående i favoritter,
            // playlister, seneste-listen og køen med en død reference.
            saved.favorites.removeAll { $0.id == track.id }
            for index in saved.playlists.indices { saved.playlists[index].tracks.removeAll { $0.id == track.id } }
            recent.removeAll { $0.id == track.id }
            try? JSONEncoder().encode(recent).write(to: folder.appending(path: "recent.json"), options: .atomic)
            for index in MusicPlayer.shared.queue.indices.reversed() where MusicPlayer.shared.queue[index].id == track.id {
                MusicPlayer.shared.remove(at: index)
            }
            persist()
        } catch { notice = "Den hentede sang kunne ikke slettes." }
    }

    private func persist() {
        do { try JSONEncoder().encode(saved).write(to: folder.appending(path: "library.json"), options: .atomic) }
        catch { notice = "Ændringen i musikbiblioteket kunne ikke gemmes." }
    }
}
