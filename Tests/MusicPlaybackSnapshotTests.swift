import XCTest
@testable import SweatCaster

final class MusicPlaybackSnapshotTests: XCTestCase {
    func testShuffleSurvivesReopeningWithoutResurrectingRemovedSongs() throws {
        let a = MusicTrack(id: "abcdefghijk", title: "A", artist: "Test")
        let b = MusicTrack(id: "bcdefghijkl", title: "B", artist: "Test")
        let value = MusicPlaybackSnapshot(queue: [b, a], index: 0, position: 0, repeats: false,
                                          originalOrder: [a.id, a.id, b.id])
        let copy = try JSONDecoder().decode(MusicPlaybackSnapshot.self, from: JSONEncoder().encode(value))
        let restored = MusicPlaybackSnapshot.originalQueue(try XCTUnwrap(copy.originalOrder), from: copy.queue)
        XCTAssertEqual(restored.map(\.id), [a.id, b.id])
    }

    func testMixComparisonKeepsPositionWhenTempoAndExcerptStartDiffer() {
        for tempo in [0.8, 1, 1.25, 1.4] {
            let b = MusicMixTimeline.offset(current: 52, previousStart: 28, previousRate: 1,
                                            excerptDuration: 30, nextRate: tempo)
            XCTAssertEqual(b, 24 / tempo, accuracy: 0.001)
            let a = MusicMixTimeline.offset(current: b, previousStart: 0, previousRate: tempo,
                                            excerptDuration: 30, nextRate: 1)
            XCTAssertEqual(a, 24, accuracy: 0.001)
        }
        XCTAssertEqual(MusicMixTimeline.offset(current: 60, previousStart: 0, previousRate: 1,
                                               excerptDuration: 30, nextRate: 1.25), 23.95, accuracy: 0.001)
        XCTAssertEqual(MusicMixTimeline.offset(current: .nan, previousStart: 0, previousRate: 1,
                                               excerptDuration: 30, nextRate: 1), 0)
    }

    func testStoppedAtMediaEndIsRecognizedEvenWithoutEndNotification() {
        XCTAssertTrue(MusicPlaybackCompletion.reachedEnd(position: 90, duration: 90, requested: true, paused: true, seeking: false))
        XCTAssertTrue(MusicPlaybackCompletion.reachedEnd(position: 89.98, duration: 90, requested: true, paused: true, seeking: false))
    }

    func testManualPauseBufferingAndSeekNeverCountAsSongCompletion() {
        XCTAssertFalse(MusicPlaybackCompletion.reachedEnd(position: 90, duration: 90, requested: false, paused: true, seeking: false))
        XCTAssertFalse(MusicPlaybackCompletion.reachedEnd(position: 90, duration: 90, requested: true, paused: false, seeking: false))
        XCTAssertFalse(MusicPlaybackCompletion.reachedEnd(position: 90, duration: 90, requested: true, paused: true, seeking: true))
        XCTAssertFalse(MusicPlaybackCompletion.reachedEnd(position: 45, duration: 90, requested: true, paused: true, seeking: false))
        XCTAssertFalse(MusicPlaybackCompletion.reachedEnd(position: 89.5, duration: 90, requested: true, paused: true, seeking: false))
    }

    func testUnknownAndInvalidDurationsDoNotSkipTracks() {
        for duration in [0.0, -1.0, .infinity, .nan] {
            XCTAssertFalse(MusicPlaybackCompletion.reachedEnd(position: 10, duration: duration, requested: true, paused: true, seeking: false))
        }
        for position in [Double.infinity, .nan, -1] {
            XCTAssertFalse(MusicPlaybackCompletion.reachedEnd(position: position, duration: 90, requested: true, paused: true, seeking: false))
        }
    }

    func testActivePlaylistIsRestoredAlongWithItsQueue() throws {
        let playlistID = UUID()
        let value = MusicPlaybackSnapshot(queue: [.init(id: "abcdefghijk", title: "Sang", artist: "Test")],
                                          index: 0, position: 0, repeats: false, playlistID: playlistID)
        let reopened = try JSONDecoder().decode(MusicPlaybackSnapshot.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(reopened.playlistID, playlistID)
        XCTAssertEqual(reopened, value)
    }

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
        legacy.removeValue(forKey: "playlistID")
        let reopened = try JSONDecoder().decode(MusicPlaybackSnapshot.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(reopened, value)
        XCTAssertFalse(reopened.miniPlayerDismissed)
        XCTAssertNil(reopened.playlistID)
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
    func testLargeImportedQueueKeepsSelectionAndAlbum() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let tracks = (0..<210).map { i in
            MusicTrack(id: "import-" + UUID().uuidString + ".mp3", title: String(i),
                       artist: "Test", duration: 30, album: "Album")
        }
        let state = MusicPlaybackSnapshot(queue: tracks, index: 205, position: 5, repeats: false, repeatsOne: true)
        try state.save(to: file)
        XCTAssertEqual(try MusicPlaybackSnapshot.load(from: file), state)
        XCTAssertNil(MusicTrack.importName("import-../bad.mp3"))
        XCTAssertNil(MusicTrack.importName("import-" + UUID().uuidString + ".exe"))
    }

    func testResumeIsClampedBeforeEnd() {
        let track = MusicTrack(id: "abcdefghijk", title: "", artist: "", duration: 20)
        XCTAssertEqual(MusicPlaybackSnapshot(queue: [track], index: 0, position: 25, repeats: false).resumePosition, 19)
    }
}
