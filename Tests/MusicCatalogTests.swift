import Foundation
import XCTest
import YouTubeKit
@testable import SweatCaster

final class MusicCatalogTests: XCTestCase {
    func testYouTubePlayerJSONFailureIsActionableWithoutBlamingTheSong() {
        let decoding = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "undefined"))
        let raw = SignatureSolverError.jsonDecodingFailed(decoding)
        XCTAssertTrue(raw.localizedDescription.contains("Failed to decode JSON response"))
        let errors: [Error] = [raw, decoding, YouTubeKitError.extractError]
        for error in errors {
            let translated = YouTubeAudio.normalized(error)
            XCTAssertEqual(translated.localizedDescription, YouTubeSongLink.Failure.extractorChanged.localizedDescription)
            XCTAssertFalse(translated.localizedDescription.contains("Failed to decode"))
        }
    }

    func testYouTubeAccessAndNetworkFailuresDoNotBecomePlayerUpdateErrors() {
        for error in [YouTubeKitError.videoPrivate, .membersOnly, .videoAgeRestricted] {
            XCTAssertEqual(YouTubeAudio.normalized(error).localizedDescription,
                           YouTubeSongLink.Failure.restricted.localizedDescription)
        }
        XCTAssertTrue(YouTubeAudio.normalized(CancellationError()) is CancellationError)
        let offline = URLError(.notConnectedToInternet)
        XCTAssertEqual((YouTubeAudio.normalized(offline) as? URLError)?.code, .notConnectedToInternet)
        XCTAssertEqual(YouTubeAudio.normalized(YouTubeKitError.videoUnavailable).localizedDescription,
                       YouTubeSongLink.Failure.unavailable.localizedDescription)
    }

    @MainActor func testClosingMiniPlayerCancelsLoadingAndTimerButKeepsResumePoint() throws {
        let player = MusicPlayer.shared
        let tracks = [MusicTrack(id: "aaaaaaaaaaa", title: "Første", artist: "Test", duration: 90),
                      MusicTrack(id: "bbbbbbbbbbb", title: "Næste", artist: "Test", duration: 90)]
        // Remain on the main actor: the cancelled loading task never reaches the network.
        defer { while !player.queue.isEmpty { player.remove(at: 0) } }
        for paused in [false, true] {
            player.play(tracks)
            player.seek(12)
            player.setSleep(minutes: 15)
            if paused { player.pause() }
            XCTAssertTrue(player.showsMiniPlayer, "Pause should keep the controls visible")
            player.dismissMiniPlayer()
            XCTAssertFalse(player.showsMiniPlayer)
            XCTAssertFalse(player.loading)
            XCTAssertFalse(player.canPause)
            XCTAssertFalse(player.playing)
            XCTAssertNil(player.player.currentItem)
            XCTAssertNil(player.sleepUntil)
            XCTAssertEqual(player.queue, tracks)
            XCTAssertEqual(player.position, 12)
            let saved = try XCTUnwrap(MusicPlaybackSnapshot.load())
            XCTAssertTrue(saved.miniPlayerDismissed)
            XCTAssertEqual(saved.resumePosition, 12)

            player.resume()
            XCTAssertTrue(player.showsMiniPlayer)
            XCTAssertTrue(player.loading)
            XCTAssertEqual(player.position, 12)
            player.dismissMiniPlayer()
            player.play(tracks[1])
            XCTAssertTrue(player.showsMiniPlayer, "A new song should reopen the player")
            XCTAssertEqual(player.position, 0)
            player.pause()
        }
    }

    @MainActor func testEditingPausedQueueKeepsNextSongSilentAndCanCancelPendingPlayback() async {
        let player = MusicPlayer.shared
        let first = MusicTrack(id: "aaaaaaaaaaa", title: "Første", artist: "Test")
        let next = MusicTrack(id: "bbbbbbbbbbb", title: "Næste", artist: "Test", duration: 90)
        player.play([first, next])
        defer { while !player.queue.isEmpty { player.remove(at: 0) } }
        XCTAssertTrue(player.loading)
        XCTAssertTrue(player.canPause)
        player.toggle()
        XCTAssertFalse(player.loading)
        XCTAssertFalse(player.canPause)
        player.remove(at: 0)
        XCTAssertEqual(player.current, next)
        XCTAssertEqual(player.duration, 90)
        XCTAssertFalse(player.loading)
        XCTAssertFalse(player.canPause)
        player.toggle()
        XCTAssertTrue(player.loading)
        XCTAssertTrue(player.canPause)
    }

    func testInterruptionResumesOnlyIfMusicWasRequestedAndSystemAllowsIt() {
        var intent = MusicPlaybackIntent.paused
        XCTAssertFalse(intent.beginInterruption())
        XCTAssertFalse(intent.endInterruption(allowed: true))
        intent = .requested
        XCTAssertTrue(intent.beginInterruption())
        XCTAssertFalse(intent.beginInterruption())
        XCTAssertTrue(intent.endInterruption(allowed: true))
        XCTAssertFalse(intent.endInterruption(allowed: true))
        intent = .requested
        XCTAssertTrue(intent.beginInterruption())
        XCTAssertFalse(intent.endInterruption(allowed: false))
        intent = .requested
        XCTAssertTrue(intent.beginInterruption())
        intent = .paused
        XCTAssertFalse(intent.endInterruption(allowed: true))
    }

    func testPublicMusicResultsPreserveTitlesAndAvoidDuplicates() throws {
        let source = #"""
        <script>var ytInitialData = {"contents":[
          {"videoRenderer":{"videoId":"abcdefghijk","title":{"runs":[{"text":"A {live} \"version\""}]},
            "ownerText":{"simpleText":"Artist"},"lengthText":{"simpleText":"1:02"}}},
          {"videoRenderer":{"videoId":"abcdefghijk","title":{"simpleText":"Repeated"}}},
          {"videoRenderer":{"videoId":"../bad","title":{"simpleText":"Invalid"}}}
        ]};</script>
        """#
        let tracks = try MusicCatalog.tracks(in: source)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(tracks[0].title, "A {live} \"version\"")
        XCTAssertEqual(tracks[0].artist, "Artist")
        XCTAssertEqual(tracks[0].duration, 62)
        XCTAssertEqual(tracks[0].durationLabel, "1:02")
        XCTAssertThrowsError(try MusicCatalog.tracks(in: "<html>Unavailable</html>"))
    }

    @MainActor func testFavoritesAndPlaylistsSurviveRelaunchAndCanBeRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "music-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = MusicLibrary(folder: folder)
        let track = MusicTrack(id: "abcdefghijk", title: "Song", artist: "Artist")
        library.createPlaylist(" Min liste ")
        let id = try XCTUnwrap(library.saved.playlists.first?.id)
        library.add(track, to: id)
        library.add(track, to: id)
        library.toggleFavorite(track)
        let reopened = MusicLibrary(folder: folder)
        XCTAssertEqual(reopened.saved.playlists.first?.tracks, [track])
        XCTAssertEqual(reopened.saved.favorites, [track])
        reopened.remove(track, from: id)
        reopened.deletePlaylist(id)
        reopened.toggleFavorite(track)
        let cleared = MusicLibrary(folder: folder)
        XCTAssertTrue(cleared.saved.playlists.isEmpty)
        XCTAssertTrue(cleared.saved.favorites.isEmpty)
        XCTAssertNil(cleared.localURL(.init(id: "../bad", title: "", artist: "")))
    }
}
