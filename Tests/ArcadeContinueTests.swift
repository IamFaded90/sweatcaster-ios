import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import SweatCaster
#endif

final class ArcadeContinueTests: XCTestCase {
    #if !SWIFT_PACKAGE
    func testLockedSlotRejectsRestoreAndDeletionWithoutModifyingState() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ArcadeStorage(root: root)
        let game = ArcadeGame(id: UUID(), title: "Test", system: .gameBoy, fileName: "game.gb",
                              imported: Date(), lastPlayed: nil, favorite: false)
        let folder = storage.directory(game)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode([game]).write(to: root.appendingPathComponent("library.json"))
        let expected = UUID()
        let slots = try await storage.createNamedSave(game.id, name: "Test", saveID: expected)
        let slot = try XCTUnwrap(slots.first?.save)
        XCTAssertEqual(slot.id, expected)
        let state = folder.appendingPathComponent(slot.stateFileName)
        for value in 1...4 {
            try Data([UInt8(value)]).write(to: state)
            try ArcadeStorage.rotateBackups(in: folder, stateFile: slot.stateFileName, backupFile: slot.backupFileName)
        }
        try Data([5]).write(to: state)
        let staged = folder.appendingPathComponent("trial.state")
        for failAtInstall in [false, true] {
            try Data(failAtInstall ? [UInt8(6)] : []).write(to: staged)
            XCTAssertThrowsError(try ArcadeStorage.rotateBackups(in: folder, stateFile: slot.stateFileName,
                backupFile: slot.backupFileName, stagedState: staged, beforeInstall: { throw ArcadeError.invalidFile }))
            XCTAssertEqual(try Data(contentsOf: state), Data([5]))
            for i in 1...3 {
                XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(slot.backupFileName(i))), Data([UInt8(5-i)]))
            }
        }
        _ = try await storage.setNamedSaveLocked(game.id, saveID: expected, locked: true)
        do {
            try await storage.restoreNamedSaveBackup(game.id, saveID: expected, backupFile: slot.backupFileName(1))
            XCTFail("Locked save restored")
        } catch ArcadeError.invalidFile {}
        do {
            _ = try await storage.deleteNamedSave(game.id, saveID: expected)
            XCTFail("Locked save deleted")
        } catch ArcadeError.invalidFile {}
        XCTAssertEqual(try Data(contentsOf: state), Data([5]))
        for index in 1...3 {
            let file = folder.appendingPathComponent(slot.backupFileName(index))
            XCTAssertEqual(try Data(contentsOf: file), Data([UInt8(5 - index)]))
        }
    }
    #endif

    func testLegacyLibraryKeepsIdentityAndDoesNotInventPlayTime() throws {
        let game = ArcadeGame(id: UUID(), title: "Test", system: .gameBoy, fileName: "game.gb",
                              imported: Date(), lastPlayed: nil, favorite: true)
        let encoded = try JSONEncoder().encode(game)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        old.removeValue(forKey: "playedSeconds")
        for value in [nil, -5, 65] as [Int?] {
            old["playedSeconds"] = value
            let data = try JSONSerialization.data(withJSONObject: old)
            let restored = try JSONDecoder().decode(ArcadeGame.self, from: data)
            XCTAssertEqual(restored.id, game.id)
            XCTAssertTrue(restored.favorite)
            XCTAssertEqual(restored.playedSeconds, max(0, value ?? 0))
        }
    }

    func testChangingSlotNameCannotRedirectBackups() throws {
        let now = Date()
        var slot = ArcadeNamedSave(id: UUID(), name: "Test", createdAt: now, updatedAt: now, locked: true)
        let original = slot.stateFileName
        slot.name = "../resume"
        let restored = try JSONDecoder().decode(ArcadeNamedSave.self, from: JSONEncoder().encode(slot))
        XCTAssertTrue(restored.locked)
        XCTAssertEqual(restored.stateFileName, original)
        let files = [original, restored.thumbnailFileName] + (1...3).map { restored.backupFileName($0) }
        XCTAssertEqual(Set(files).count, 5)
        XCTAssertTrue(files.allSatisfy { $0.hasPrefix("slot-") && !$0.contains("/") })
    }

    func testCurrentGameMatchesConsoleAndFavoritesAndRequiresActualPlay() {
        let now = Date(timeIntervalSince1970: 12345)
        let plain = ArcadeGame(id: UUID(), title: "Test", system: .gameBoy, fileName: "a.gb",
                               imported: now, lastPlayed: now, favorite: false)
        let color = ArcadeGame(id: UUID(), title: "Test", system: .gameBoy, fileName: "b.gbc",
                               imported: now, lastPlayed: now.addingTimeInterval(-12), favorite: true)
        let unused = ArcadeGame(id: UUID(), title: "Ny", system: .ds, fileName: "d.nds",
                                imported: now.addingTimeInterval(30), favorite: true)
        let games = [plain, color, unused]
        XCTAssertEqual(ArcadeGame.mostRecentlyPlayed(in: games, console: nil, favoritesOnly: false)?.id, plain.id)
        XCTAssertEqual(ArcadeGame.mostRecentlyPlayed(in: games, console: nil, favoritesOnly: true)?.id, color.id)
        XCTAssertEqual(ArcadeGame.mostRecentlyPlayed(in: games, console: .gameBoyColor, favoritesOnly: false)?.id, color.id)
        XCTAssertNil(ArcadeGame.mostRecentlyPlayed(in: games, console: .gameBoy, favoritesOnly: true))
        XCTAssertNil(ArcadeGame.mostRecentlyPlayed(in: games, console: .ds, favoritesOnly: false))
    }

    func testOldThumbnailCannotRepresentANewSave() {
        let date = Date(timeIntervalSince1970: 12345)
        let shot = ArcadeStateThumbnail(savedAt: date, stateBytes: 120, jpeg: Data([1]))
        XCTAssertTrue(shot.matches(savedAt: date, stateBytes: 120))
        XCTAssertFalse(shot.matches(savedAt: date.addingTimeInterval(1), stateBytes: 120))
        XCTAssertFalse(shot.matches(savedAt: date, stateBytes: 128))
    }
}
