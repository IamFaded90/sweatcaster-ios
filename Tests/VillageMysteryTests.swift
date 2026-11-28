import XCTest
@testable import SweatCaster

final class VillageMysteryTests: XCTestCase {
    func testOldSavedCasesOpenWithDefaultSceneWithoutLosingEvidence() throws {
        var game = VillageMystery.start(seed: 2, roles: [])
        game.visit(1); game.question(2)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(game)) as? [String: Any])
        object.removeValue(forKey: "sceneLocation"); object.removeValue(forKey: "sceneRole")
        let restored = try JSONDecoder().decode(VillageMystery.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(restored.currentLocation, 0)
        XCTAssertEqual(restored.currentRole, 0)
        XCTAssertEqual(restored.clues, [1]); XCTAssertEqual(restored.questioned, [2])
    }

    func testExploringAndSelectingPeopleDoesNotSilentlyRevealEvidence() throws {
        var game = VillageMystery.start(seed: 4, roles: [])
        game.move(to: 2); game.select(role: 1)
        XCTAssertTrue(game.clues.isEmpty); XCTAssertTrue(game.questioned.isEmpty)
        game.move(to: -1); game.select(role: 9)
        let restored = try JSONDecoder().decode(VillageMystery.self, from: JSONEncoder().encode(game))
        XCTAssertEqual(restored.currentLocation, 2)
        XCTAssertEqual(restored.currentRole, 1)
        XCTAssertFalse(restored.canAccuse)
    }

    func testResumeDescribesOnlyDiscoveredProgressAndLastRoom() {
        var game = VillageMystery.start(seed: 2, roles: [])
        game.move(to: 2); game.visit(0)
        XCTAssertTrue(game.resumeLine.contains("1 af tre spor"))
        XCTAssertTrue(game.resumeLine.contains("Caféen"))
        XCTAssertFalse(game.resumeLine.contains(game.roles[game.culprit].name))
    }

    func testCorruptSavedSceneCannotBeUsedAsAnArrayIndex() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = VillageMystery.Store(file: root.appendingPathComponent("game.json"))
        var game = VillageMystery.start(seed: 1, roles: [])
        game.sceneLocation = 99
        try storage.save(game)
        XCTAssertThrowsError(try storage.load())
    }

    func testCaseCannotFinishUntilEvidenceAndAlibisAreCollected() {
        var game = VillageMystery.start(seed: 7, roles: [])
        XCTAssertNil(game.verdict); XCTAssertFalse(game.accuse(0))
        for i in 0..<3 { game.visit(i); game.question(i) }
        XCTAssertTrue(game.canAccuse); XCTAssertTrue(game.accuse(game.culprit))
        XCTAssertTrue(game.verdict?.contains("korrekt") == true)
        XCTAssertFalse(game.accuse(1))
    }
    func testAllCulpritVariantsHaveConsistentEvidence() {
        for seed in UInt32(0)...8 {
            let game = VillageMystery.start(seed: seed, roles: [])
            XCTAssertTrue(game.clue(1).contains("nr. \(game.culprit + 1)"))
            XCTAssertFalse(game.clue(2).contains(game.roles[game.culprit].name))
        }
    }
    func testProgressSurvivesReopenAndCanBeDeleted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = VillageMystery.Store(file: root.appendingPathComponent("game.json"))
        var game = VillageMystery.start(seed: 1, roles: []); game.visit(1); game.question(2)
        try storage.save(game); XCTAssertEqual(try storage.load(), game)
        try storage.remove(); XCTAssertNil(try storage.load())
    }
}
