import Foundation

/// Only old game saves. The village, residents and agent workspaces have separate storage.
struct LegacyVillageGameData {
    var directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FadedAI", isDirectory: true)

    private var saves: [URL] {
        ["village-mystery.json", "village-story-v1.json"].compactMap { name in
            let url = directory.appendingPathComponent(name)
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
            return url
        }
    }

    var hasSavedGames: Bool { !saves.isEmpty }

    func deleteSavedGames() throws {
        for url in saves { try FileManager.default.removeItem(at: url) }
    }
}
