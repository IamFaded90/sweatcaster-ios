import XCTest
@testable import SweatCaster

final class MusicPlaybackSnapshotTests: XCTestCase {
    func testClosedPlayerStaysClosedAfterRelaunchWithoutLosingQueue() throws {
        let track = MusicTrack(id: "abcdefghijk", title: "Sang", artist: "Kunstner", duration: 200)
        let value = MusicPlaybackSnapshot(queue: [track], index: 0, position: 42,
                                          repeats: true, miniPlayerDismissed: true)
        let reopened = try JSONDecoder().decode(MusicPlaybackSnapshot.self, from: JSONEncoder().encode(value))
        XCTAssertTrue(reopened.valid)
        XCTAssertTrue(reopened.miniPlayerDismissed)
        XCTAssertEqual(reopened.queue, [track])
        XCTAssertEqual(reopened.resumePosition, 42)
    }

    func testExistingSavedQueueStillLoadsBeforeDismissalFlagExisted() throws {
        let track = MusicTrack(id: "abcdefghijk", title: "Sang", artist: "Kunstner", duration: 200)
        let value = MusicPlaybackSnapshot(queue: [track], index: 0, position: 42, repeats: false)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        legacy.removeValue(forKey: "miniPlayerDismissed")
        let reopened = try JSONDecoder().decode(MusicPlaybackSnapshot.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(reopened, value)
        XCTAssertFalse(reopened.miniPlayerDismissed)
    }

    func testQueueAndPositionSurviveWithoutAutoplayFlag() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("player.json")
        let value = MusicPlaybackSnapshot(queue: [.init(id: "abcdefghijk", title: "Sang", artist: "Kunstner", duration: 200)], index: 0, position: 42, repeats: true)
        try value.save(to: file)
        XCTAssertEqual(try MusicPlaybackSnapshot.load(from: file), value)
        XCTAssertEqual(value.resumePosition, 42)
    }
    func testBadIndexPathAndNonfinitePositionsAreRejected() {
        let track = MusicTrack(id: "../../music", title: "", artist: "")
        XCTAssertFalse(MusicPlaybackSnapshot(queue: [track], index: 0, position: 0, repeats: false).valid)
        XCTAssertFalse(MusicPlaybackSnapshot(queue: [], index: 8, position: .infinity, repeats: false).valid)
    }
    func testResumeIsClampedBeforeEnd() {
        let track = MusicTrack(id: "abcdefghijk", title: "", artist: "", duration: 20)
        XCTAssertEqual(MusicPlaybackSnapshot(queue: [track], index: 0, position: 25, repeats: false).resumePosition, 19)
    }
}
