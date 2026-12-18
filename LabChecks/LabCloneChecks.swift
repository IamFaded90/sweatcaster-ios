// Standalone port of FadedAI's ClonedVoiceTests for Test's bot-scoped profile store.
import Foundation

@main enum LabCloneChecks {
    typealias Clone = LabCloneStore
    private static func check(_ expression: @autoclosure () throws -> Bool, line: UInt = #line) rethrows {
        let value = try expression()
        precondition(value, "Check failed", line: line)
    }

    static func main() throws {
        var draft = Clone.Draft()
        draft.suggest(from: nil, existing: ["MIN STEMME", "Min stemme 2"])
        check(draft.name == "Min stemme 3")
        draft.suggest(from: URL(fileURLWithPath: "/sample/Mit_lydklip.m4a"), existing: [])
        check(draft.name == "Mit lydklip")
        draft.suggest(from: URL(fileURLWithPath: "/sample/FadedAI-reference-123.wav"), existing: [])
        check(draft.name == "Min stemme")
        let long = String(repeating: "ø", count: 60)
        draft.suggest(from: URL(fileURLWithPath: "/sample/" + long + ".wav"), existing: [long])
        check(draft.name.count == 60 && draft.name.hasSuffix(" 2"))
        draft.edit("  Mit eget navn  ")
        draft.suggest(from: URL(fileURLWithPath: "/sample/ændret.mp3"), existing: [])
        check(draft.cleanName == "Mit eget navn")
        check(!Clone.Voice(name: " \n ").valid)
        check(!Clone.Voice(name: "navn\ntekst").valid)

        try Clone.recording(seconds: 10, bytes: 1)
        try Clone.recording(seconds: 60, bytes: 20_000_000)
        for duration in [0, 9.99, 60.01, .infinity, .nan] {
            check((try? Clone.recording(seconds: duration, bytes: 100)) == nil)
        }
        check((try? Clone.recording(seconds: 30, bytes: 20_000_001)) == nil)
        try check(Clone.allowedExtension("Mp3", bytes: 1000) == "mp3")
        check((try? Clone.allowedExtension("exe", bytes: 1000)) == nil)
        check((try? Clone.allowedExtension("wav", bytes: 0)) == nil)
        try check(Clone.language("da-DK") == "da")
        try check(Clone.language("en-US") == "en")
        check((try? Clone.language("en-GB")) == nil)
        for samples: [Float] in [[], [0, 0], [.nan, 0.1]] { check((try? Clone.wav(samples)) == nil) }
        check((try? Clone.wav([0.1], sampleRate: Int.max)) == nil)
        let wave = try Clone.wav([0.1, -0.2, 2, -2])
        check(wave.prefix(4) == Data("RIFF".utf8) && wave[8..<12] == Data("WAVE".utf8) && wave.count == 52)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let record = Clone.Install(files: ["weights.bin": 4, "tokenizer.json": 2])
        try Data([1,2,3,4]).write(to: root.appendingPathComponent("weights.bin"))
        check(!record.valid(in: root))
        try Data([1,2]).write(to: root.appendingPathComponent("tokenizer.json"))
        check(record.valid(in: root))
        for path in ["../secret", "/secret", "a/../b", "C:/secret", "a\\b", "a//b", "a\0b", "a\nb"] {
            check((try? Clone.safeFile(path, in: root)) == nil)
        }

        let a = Clone.Store(owner: UUID(), root: root)
        let b = Clone.Store(owner: UUID(), root: root)
        var voice = Clone.Voice(name: "Adam")
        let id = voice.id
        let otherID = UUID()
        try a.save(voice)
        check(!a.ready(id))
        try Data(repeating: 1, count: 500).write(to: a.conditions(id))
        check(a.ready(id) && !b.ready(id))
        try check(b.list().isEmpty)
        check((try? a.playback(id)) == nil)
        check((try? a.approve(id, heard: [otherID])) == nil)
        try check(a.playback(id, preview: true) == a.conditions(id))
        voice = try a.approve(id, heard: [id])
        voice.name = "Min Adam"
        try a.save(voice)
        try check(a.playback(id) == a.conditions(id))
        try check(a.list().first?.name == "Min Adam")
        check((try? b.playback(id, preview: true)) == nil)

        let bFolder = try b.prepare(id).deletingLastPathComponent()
        try check(b.list().count == 1) // Interrupted creation remains removable.
        try b.remove(id)
        try FileManager.default.createSymbolicLink(at: bFolder,
                                                   withDestinationURL: a.conditions(id).deletingLastPathComponent())
        check(!b.ready(id))
        try b.remove(id)
        check(a.ready(id))
        try b.save(Clone.Voice(id: id, name: "Lumi"))
        try Data(repeating: 2, count: 500).write(to: b.conditions(id))
        try a.remove(id)
        check(!a.ready(id) && b.ready(id))
        try a.save(Clone.Voice(name: "Ny stemme"))
        try a.purge()
        try a.purge()
        try check(a.list().isEmpty)
        check(b.ready(id) && record.valid(in: root))
        print("PASS LabCloneChecks · navne, lydfiler, sprog, WAV, delvis model, botadskillelse, prøve, sletning")
    }
}
