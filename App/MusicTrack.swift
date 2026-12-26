import Foundation

struct MusicTrack: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let artist: String
    var artwork: URL?
    var duration: Double = 0
    /// Album fra filens metadata eller et eksplicit katalogfelt. Gamle biblioteker uden
    /// feltet kan stadig åbnes. Gæt aldrig albummet ud fra sangtitlen.
    var album: String? = nil

    static func importName(_ id: String) -> String? {
        guard id.hasPrefix("import-"), !id.contains("/"), !id.contains("\\"),
              let dot = id.lastIndex(of: "."), dot > id.startIndex,
              ["mp3","wav","m4a"].contains(String(id[id.index(after: dot)...])),
              UUID(uuidString: String(id[..<dot].dropFirst(7))) != nil else { return nil }
        return id
    }

    var durationLabel: String {
        guard duration.isFinite, duration > 0, duration < Double(Int.max) else { return "" }
        return "\(Int(duration) / 60):" + String(format: "%02d", Int(duration) % 60)
    }
}

// iOS can move the app data container between installations. Resolve the
// sidecar from its validated import ID, including in restored queues.
extension MusicTrack {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        artist = try values.decode(String.self, forKey: .artist)
        duration = try values.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        album = try values.decodeIfPresent(String.self, forKey: .album)
        let stored = try values.decodeIfPresent(URL.self, forKey: .artwork)
        if let name = Self.importName(id), stored?.isFileURL == true {
            let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("FadedMusic", isDirectory: true)
            artwork = folder.appendingPathComponent(name).appendingPathExtension("jpg")
        } else {
            artwork = stored
        }
    }
}
