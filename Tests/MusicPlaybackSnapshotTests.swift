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

    func testMixedQueueKeepsGeneratedSongSelectedAfterClosingPlayer() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("player.json")
        let online = MusicTrack(id: "abcdefghijk", title: "Søgning", artist: "Test", duration: 80)
        try MusicPlaybackSnapshot(queue: [online], index: 0, position: 15, repeats: false).save(to: file)
        let local = MusicTrack(id: "faded-song-" + UUID().uuidString.lowercased(),
                               title: "Mit mix", artist: "FadedAI", duration: 60)
        let mixed = MusicPlaybackSnapshot(queue: [online, local], index: 1, position: 22,
                                          repeats: true, miniPlayerDismissed: true)
        try mixed.save(to: file)
        let restored = try XCTUnwrap(MusicPlaybackSnapshot.load(from: file))
        XCTAssertEqual(restored, mixed, "Generated music must replace the previous saved queue")
        XCTAssertEqual(restored.resumePosition, 22)
    }

    func testBadIndexPathAndNonfinitePositionsAreRejected() {
        let track = MusicTrack(id: "../../music", title: "", artist: "")
        XCTAssertFalse(MusicPlaybackSnapshot(queue: [track], index: 0, position: 0, repeats: false).valid)
        let malformedLocal = MusicTrack(id: "faded-song-../music", title: "", artist: "")
        XCTAssertFalse(MusicPlaybackSnapshot(queue: [malformedLocal], index: 0, position: 0, repeats: false).valid)
        XCTAssertFalse(MusicPlaybackSnapshot(queue: [], index: 8, position: .infinity, repeats: false).valid)
    }
    func testResumeIsClampedBeforeEnd() {
        let track = MusicTrack(id: "abcdefghijk", title: "", artist: "", duration: 20)
        XCTAssertEqual(MusicPlaybackSnapshot(queue: [track], index: 0, position: 25, repeats: false).resumePosition, 19)
    }
}
