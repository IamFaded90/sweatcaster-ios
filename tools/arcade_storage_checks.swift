import Foundation

@main struct ArcadeStorageChecks {
    static var checks = 0
    static func check(_ condition: Bool, _ message: String) {
        precondition(condition, message); checks += 1
    }
    static func mustReject(_ storage: ArcadeStorage, _ url: URL, _ message: String) async {
        do { _ = try await storage.importGame(url); fatalError(message) }
        catch { checks += 1 }
    }
    static func main() async throws {
        let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("arcade-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ArcadeStorage(root: root)
        for name in ["Game.GBC", "test.gba", "play.nes", "play.sfc", "play.smc", "play.z64", "play.n64", "play.v64", "play.nds", "play.gb"] {
            check(ArcadeSystem.matching(name) != nil, "Supported ROM was rejected: " + name)
        }
        for path in ["../game.nes", "/tmp/game.nes", "a/../../game.nes", "C:\\game.nes", "folder//game.nes", "./game.nes"] {
            check(!ArcadeFilePolicy.isSafeArchivePath(path), "Unsafe archive path: " + path)
        }
        check(ArcadeFilePolicy.isSafeArchivePath("folder/a game.nes"), "Safe nested path")
        check(!ArcadeFilePolicy.isLeaf("../game.nes"), "Index traversal")
        check(!ArcadeFilePolicy.isAcceptedDownload("page.html"), "HTML is not a ROM")
        check(ArcadeFilePolicy.readableTitle("My_Game.nes") == "My Game", "Readable title")
        check(try await storage.load().isEmpty, "New library")
        var games = try await storage.importGame(fixtures.appendingPathComponent("game.nes"))
        check(games.count == 1, "ROM import")
        let game = games[0]
        check(FileManager.default.fileExists(atPath: storage.rom(game).path), "Durable imported ROM")
        check(FileManager.default.fileExists(atPath: fixtures.appendingPathComponent("game.nes").path), "Original retained")
        _ = try await storage.update(game.id, toggleFavorite: true)
        games = try await storage.update(game.id, played: true)
        check(games[0].favorite && games[0].lastPlayed != nil, "Playing cannot overwrite the favorite")
        games = try await storage.importGame(fixtures.appendingPathComponent("single.zip"))
        check(games.count == 2, "Nested ZIP import")
        check(games[0].title == "Nested Game", "ZIP member filename")
        for name in ["bad.nes", "bad.z64", "empty.gba", "multi.zip", "traversal.zip", "none.zip", "corrupt.zip"] {
            await mustReject(storage, fixtures.appendingPathComponent(name), "Should reject " + name)
        }
        check(try await storage.load().count == 2, "Failed import must not change index")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        check(!files.contains { $0.hasPrefix("import-") }, "Staging cleaned up")
        // Corrupt on-disk paths cannot escape the game directory.
        var broken = games; broken[0].fileName = "../private.nes"
        try JSONEncoder().encode(broken).write(to: root.appendingPathComponent("library.json"))
        do { _ = try await storage.load(); fatalError("Index traversal accepted") } catch { checks += 1 }
        print("PASS: \(checks) Arcade catalog, ZIP, persistence, rollback and original-preservation checks")
    }
}
