import Foundation

/// A faster rendered track contains more original audio per playback second.
/// Project both versions through the original excerpt, not wall-clock time.
enum MusicMixTimeline {
    static func offset(current: Double, previousStart: Double, previousRate: Double,
                       excerptDuration: Double, nextRate: Double) -> Double {
        guard current.isFinite, previousStart.isFinite, previousStart >= 0,
              previousRate.isFinite, previousRate > 0, nextRate.isFinite, nextRate > 0,
              excerptDuration.isFinite, excerptDuration > 0 else { return 0 }
        let renderedPosition = max(0, current - previousStart) * previousRate / nextRate
        let result = min(renderedPosition, max(0, excerptDuration / nextRate - 0.05))
        return result.isFinite ? result : 0
    }
}

enum MusicPlaybackCompletion {
    /// Only a stopped media clock at its real end is a fallback completion.
    /// A pause, buffering, seek, live stream or an estimated catalogue duration isn't one.
    static func reachedEnd(position: Double, duration: Double, requested: Bool, paused: Bool, seeking: Bool) -> Bool {
        requested && paused && !seeking && position.isFinite && duration.isFinite
            && duration > 0 && position > 0 && position >= duration - min(0.05, duration * 0.1)
    }
}

struct MusicPlaybackSnapshot: Codable, Equatable {
    let queue: [MusicTrack]
    let index: Int
    let position: Double
    let repeats: Bool
    /// Plan 11 (M2): gentag-sang som selvstændigt flag ved siden af
    /// gentag-kø, så gamle snapshots uden nøglen stadig læses.
    var repeatsOne = false
    var miniPlayerDismissed = false
    var playlistID: UUID? = nil
    // Nil means straight playback, including old archives. Reuse the saved
    // tracks rather than serializing artwork and metadata a second time.
    var originalOrder: [String]? = nil
    static func originalQueue(_ ids: [String], from tracks: [MusicTrack]) -> [MusicTrack] {
        var pool = tracks
        var restored: [MusicTrack] = []
        for id in ids {
            guard let index = pool.firstIndex(where: { $0.id == id }) else { continue }
            restored.append(pool.remove(at: index))
        }
        return restored + pool
    }
    var valid: Bool {
        !queue.isEmpty && queue.indices.contains(index)
            && position.isFinite && position >= 0 && position < 86_400
            && queue.allSatisfy { Self.validTrackID($0.id) && $0.duration.isFinite && $0.duration >= 0 }
    }
    var resumePosition: Double {
        guard valid else { return 0 }
        let length = queue[index].duration
        return length.isFinite && length > 0 ? min(position, max(0, length - 1)) : position
    }
    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FadedMusic", isDirectory: true).appendingPathComponent("player.json")
    }
    static func load(from file: URL = Self.file) throws -> Self? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 1_000_000 else { return nil }
        let data = try Data(contentsOf: file)
        guard data.count < 1_000_000 else { return nil }
        let value = try JSONDecoder().decode(Self.self, from: data)
        return value.valid ? value : nil
    }
    func save(to file: URL = Self.file) throws {
        guard valid else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = try JSONEncoder().encode(self)
        guard bytes.count < 1_000_000 else { throw CocoaError(.fileWriteUnknown) }
        try bytes.write(to: file, options: .atomic)
    }

    private static func validTrackID(_ id: String) -> Bool {
        if MusicTrack.importName(id) != nil { return true }
        let localPrefix = "faded-song-"
        if id.hasPrefix(localPrefix) {
            return UUID(uuidString: String(id.dropFirst(localPrefix.count))) != nil
        }
        return id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil
    }
}

extension MusicPlaybackSnapshot {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        queue = try values.decode([MusicTrack].self, forKey: .queue)
        index = try values.decode(Int.self, forKey: .index)
        position = try values.decode(Double.self, forKey: .position)
        repeats = try values.decode(Bool.self, forKey: .repeats)
        repeatsOne = try values.decodeIfPresent(Bool.self, forKey: .repeatsOne) ?? false
        // Older saved queues did not distinguish pause from closing the player.
        miniPlayerDismissed = try values.decodeIfPresent(Bool.self, forKey: .miniPlayerDismissed) ?? false
        playlistID = try values.decodeIfPresent(UUID.self, forKey: .playlistID)
        originalOrder = try values.decodeIfPresent([String].self, forKey: .originalOrder)
    }
}
