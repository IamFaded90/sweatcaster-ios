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
        let arcadeTypes = ArcadeConsole.allCases.flatMap(\.fileTypes)
        check(Set(arcadeTypes) == Set(ArcadeSystem.allCases.flatMap(\.extensions)), "Every supported ROM has a console in the shelf")
        check(arcadeTypes.count == Set(arcadeTypes).count, "Each ROM format belongs to one console")
        for console in ArcadeConsole.allCases {
            for ext in console.fileTypes {
                let file = "game." + ext.uppercased()
                let system = try requireSystem(file)
                let oldGame = ArcadeGame(id: UUID(), title: "Test", system: system, fileName: file, imported: .distantPast)
                let game = try JSONDecoder().decode(ArcadeGame.self, from: JSONEncoder().encode(oldGame))
                check(game.console == console && game.system == system, "Existing index routes \(file) to the right shelf and player")
                check(game.matches(console: nil, search: "", favoritesOnly: false), "All games includes \(file)")
                check(game.matches(console: console, search: console.title, favoritesOnly: false), "Console and text search combine")
                check(!game.matches(console: console, search: "", favoritesOnly: true), "Console respects favorite filter")
                check(ArcadeConsole.allCases.filter { game.matches(console: $0, search: "", favoritesOnly: false) } == [console],
                      "Sibling consoles must stay separate")
            }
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
        let jpeg = Data([255, 216, 255, 10, 11])
        let oldBytes = try Data(contentsOf: storage.rom(game))
        games = try await storage.setCover(game.id, jpeg: jpeg)
        check(games[0].safeCoverFileName != nil, "Cover path is generated")
        let firstCover = games[0]
        check(try await storage.cover(firstCover) == jpeg, "Cover round trip")
        do { _ = try await storage.setCover(game.id, jpeg: Data([1, 2, 3])); fatalError("Invalid cover accepted") }
        catch { checks += 1 }
        check(try await storage.cover(firstCover) == jpeg, "Failed cover leaves the previous image")
        games = try await storage.setCover(game.id, jpeg: nil)
        check(try await storage.cover(games[0]) == nil, "Removed cover falls back to console art")
        games = try await storage.selectLayout(game.id, .swapAB)
        check(games[0].resolvedLayout == .swapAB, "Per-game controller layout round trip")
        check(ArcadeControllerLayout.swapAB.mapped("a") == "b" && ArcadeControllerLayout.swapAB.mapped("b") == "a", "Face buttons swapped")
        check(ArcadeControllerLayout.swapAB.mapped("menu") == "menu" && ArcadeControllerLayout.standard.mapped("a") == "a", "Menu and standard mappings unchanged")
        check(try await storage.selectLayout(game.id, .standard)[0].controllerLayout == nil, "Can return to default")
        let gameFolder = storage.directory(game)
        let resume = gameFolder.appendingPathComponent(ArcadeSaveSlot.resume.stateFile)
        try Data([1, 2, 3]).write(to: resume)
        try ArcadeStorage.recordThumbnail(jpeg, in: gameFolder, slot: .resume)
        check(try await storage.saves(game.id).first?.image == jpeg, "Thumbnail bound to correct state")
        try Data([1, 2, 3, 4]).write(to: resume, options: .atomic)
        check(try await storage.saves(game.id).first?.image == nil, "State change hides obsolete image")
        check(try Data(contentsOf: storage.rom(game)) == oldBytes, "Changes never replace ROM")
        games = try await storage.importGame(fixtures.appendingPathComponent("single.zip"))
        check(games.count == 2, "Nested ZIP import")
        check(games[0].title == "Nested Game", "ZIP member filename")
        for name in ["bad.nes", "bad.z64", "empty.gba", "multi.zip", "traversal.zip", "none.zip", "corrupt.zip"] {
            await mustReject(storage, fixtures.appendingPathComponent(name), "Should reject " + name)
        }
        check(try await storage.load().count == 2, "Failed import must not change index")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        check(!files.contains { $0.hasPrefix("import-") }, "Staging cleaned up")
        let removed = games[0]
        try Data([1, 2, 3]).write(to: storage.directory(removed).appendingPathComponent("resume.state"))
        games = try await storage.remove(removed.id)
        check(games.count == 1 && games[0].id == game.id, "Delete only selected game")
        check(!FileManager.default.fileExists(atPath: storage.directory(removed).path), "ROM and saves really removed")
        check(FileManager.default.fileExists(atPath: storage.rom(game).path), "Other game retained")
        check(FileManager.default.fileExists(atPath: fixtures.appendingPathComponent("single.zip").path), "Import original retained")
        check(try await storage.load().count == 1, "Deletion persists")
        check(try await storage.remove(removed.id).count == 1, "Repeated deletion is harmless")
        let target = root.appendingPathComponent("keep-outside")
        try FileManager.default.moveItem(at: storage.directory(game), to: target)
        try FileManager.default.createSymbolicLink(at: storage.directory(game), withDestinationURL: target)
        do { _ = try await storage.setCover(game.id, jpeg: Data([255, 216, 255])); fatalError("Cover escaped through symlink") }
        catch { checks += 1 }
        do { _ = try await storage.remove(game.id); fatalError("Symlink deleted") } catch { checks += 1 }
        check(FileManager.default.fileExists(atPath: target.appendingPathComponent(game.fileName).path), "Symlink target retained")
        // Corrupt on-disk paths cannot escape the game directory.
        var broken = games; broken[0].fileName = "../private.nes"
        try JSONEncoder().encode(broken).write(to: root.appendingPathComponent("library.json"))
        do { _ = try await storage.load(); fatalError("Index traversal accepted") } catch { checks += 1 }
        print("PASS: \(checks) Arcade catalog, ZIP, persistence, rollback and original-preservation checks")
    }

    private static func requireSystem(_ filename: String) throws -> ArcadeSystem {
        guard let system = ArcadeSystem.matching(filename) else { throw ArcadeError.unsupported }
        return system
    }
}
