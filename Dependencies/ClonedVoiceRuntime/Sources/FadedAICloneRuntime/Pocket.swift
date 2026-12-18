import Foundation
import FluidAudio

public enum PocketSpeech {
    public static let base = URL.applicationSupportDirectory.appendingPathComponent("VoicePocketEnglish",isDirectory:true)
    public static let voices = ["anna","bill_boerst","jane","george","alba","eve"]
    private static let record = base.appendingPathComponent("assets.json")

    private static func inventory() throws -> [String:Int] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]
        guard let files = FileManager.default.enumerator(at:base,includingPropertiesForKeys:Array(keys)) else { throw URLError(.fileDoesNotExist) }
        var entries = [String:Int]()
        for case let file as URL in files where file.lastPathComponent != "assets.json" {
            let info = try file.resourceValues(forKeys:keys)
            guard info.isSymbolicLink != true else { throw URLError(.cannotOpenFile) }
            if info.isRegularFile == true { entries[String(file.path.dropFirst(base.path.count))] = info.fileSize }
        }
        return entries
    }
    public static func install() async throws {
        let manager = PocketTtsManager(language:.english,directory:base)
        try await manager.initialize()
        await manager.cleanup()
        try Task.checkCancellation()
        let files = try inventory()
        guard !files.isEmpty else { throw URLError(.fileDoesNotExist) }
        try JSONEncoder().encode(files).write(to:record,options:.atomic)
    }
    public static func audio(text:String, speaker:String) async throws -> Data {
        guard voices.contains(speaker) else { throw URLError(.badURL) }
        let expected = try JSONDecoder().decode([String:Int].self,from:Data(contentsOf:record))
        let files = try inventory()
        guard !expected.isEmpty, expected.allSatisfy({ files[$0.key] == $0.value }) else { throw URLError(.fileDoesNotExist) }
        try Task.checkCancellation()
        let manager = PocketTtsManager(language:.english,directory:base)
        try await manager.initialize()
        do {
            try Task.checkCancellation()
            let audio = try await manager.synthesize(text:text,voice:speaker)
            await manager.cleanup()
            return audio
        } catch { await manager.cleanup(); throw error }
    }
}
