import Foundation

@main struct PhoneStorageChecks {
    static func main() throws {
        var count = 0
        func check(_ ok: Bool, _ reason: String) { precondition(ok, reason); count += 1 }
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("Application Support", isDirectory: true)
        let cases: [(String, PhoneStorage.Kind)] = [
            ("FadedAI/AgentMemory/memory.json", .knowledge), ("AgentDocuments/notes.json", .knowledge),
            ("AgentWorkspaces/agent.json", .knowledge), ("FadedAI/Scans/letter.pdf", .knowledge),
            ("FadedAI/OrdinaryWax/search.wax", .knowledge), ("Arkade/game/game.nds", .games),
            ("GamingClips/clip/video.mp4", .clips), ("FadedAI/Songs/song.wav", .music),
            ("FadedMusic/music.m4a", .music), ("FadedAI/MusicWorkbench/Stems/voice.wav", .music),
            ("FadedAI/MusicWorkbench/Models/model.bin", .models), ("Models/weights.bin", .models),
            ("FadedAI/OfflineSongs/weights.bin", .models), ("GGUFModels/chat.gguf", .models),
            ("FadedAI/Supertonic3/voice.bin", .models), ("model.mlmodelc/weights.bin", .models),
            ("photos/selfie.jpg", .other), ("ordinary.json", .other)
        ]
        for (path, expected) in cases {
            check(PhoneStorage.kind(for: path.split(separator: "/").map(String.init)) == expected, path)
            let file = root.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 41, count: 8_192).write(to: file)
        }
        let before = PhoneStorage.scan(roots: [root])
        check(!before.partial, "Complete metadata scan")
        check(before.files == cases.count && before.logicalBytes == Int64(cases.count * 8_192), "All data counted")
        check(PhoneStorage.Kind.allCases.allSatisfy { before.bytes[$0, default: 0] > 0 }, "All categories present")
        let outside = base.appendingPathComponent("outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(repeating: 9, count: 65_536).write(to: outside.appendingPathComponent("private.bin"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("linked-folder"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("linked-file"), withDestinationURL: outside.appendingPathComponent("private.bin"))
        // Allocated bytes include filesystem metadata and may change between
        // scans on APFS. Validate the actual file set/content lengths instead.
        let after = PhoneStorage.scan(roots: [root])
        check(after.files == before.files && after.logicalBytes == before.logicalBytes,
              "No symlink traversal: files \(before.files) -> \(after.files), bytes \(before.logicalBytes) -> \(after.logicalBytes)")
        check(PhoneStorage.scan(roots: [root.appendingPathComponent("linked-folder")]).files == 0, "Symlink root skipped")
        try fm.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        check(PhoneStorage.scan(roots: [root]).files == before.files, "Symlink loop skipped")
        try fm.linkItem(at: root.appendingPathComponent(cases[0].0), to: root.appendingPathComponent("duplicate.json"))
        let withHardLink = PhoneStorage.scan(roots: [root, root])
        check(withHardLink.files == before.files && withHardLink.logicalBytes == before.logicalBytes, "Hard links and repeated roots counted once")
        check(PhoneStorage.scan(roots: [root], maximumFiles: 1).partial, "Bounded scan is marked partial")
        let missing = PhoneStorage.scan(roots: [base.appendingPathComponent("missing")])
        check(missing.total == 0 && !missing.partial, "Missing app folder is empty")
        print("Phone storage: \(count) checks passed")
    }
}
