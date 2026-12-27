import Foundation
import AVFoundation
import XCTest
import YouTubeKit
@testable import SweatCaster

final class MusicCatalogTests: XCTestCase {
    func testUnrecognisedFormatIsNotEmptyResults() throws {
        XCTAssertThrowsError(try MusicCatalog.tracks(in: #"ytInitialData = {"unknownLayout":[]}"#))
        XCTAssertTrue(try MusicCatalog.tracks(in: #"ytInitialData = {"messageRenderer":{"text":{"simpleText":"Ingen resultater"}}}"#).isEmpty)
    }

    @MainActor func testApplyingRevisedMixPreservesPausedPositionAndCurrentItem() {
        let player = MusicPlayer.shared
        let tracks = (0..<4).map { MusicTrack(id: String(format: "%011d", $0), title: "Sang \($0)", artist: "Test", duration: 90) }
        player.play(Array(tracks.prefix(3)), at: 1, playlistID: UUID())
        player.pause(); player.seek(17)
        let item = player.player.currentItem
        defer { player.pause(); while !player.queue.isEmpty { player.remove(at: 0) } }
        player.replaceUpcoming([tracks[1], tracks[3], tracks[3]], announcements: [:], voice: "")
        XCTAssertEqual(player.queue, [tracks[0], tracks[1], tracks[3]])
        XCTAssertEqual(player.index, 1); XCTAssertEqual(player.position, 17)
        XCTAssertFalse(player.canPause); XCTAssertFalse(player.loading)
        XCTAssertTrue(player.player.currentItem === item)
        XCTAssertNil(player.playlistID)
    }

    @MainActor func testHostSpeechDoesNotCancelMusicAndCancelledSpeechCannotStartLate() async throws {
        let player = MusicPlayer.shared, speech = ChristelPlayer()
        let folder = URL.applicationSupportDirectory.appendingPathComponent("FadedMusic", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let track = MusicTrack(id: String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(11)), title: "Test", artist: "Test", duration: 10)
        let file = folder.appendingPathComponent(track.id + ".m4a")
        let oldVolume = player.player.volume
        defer {
            speech.stop(); player.pause(); while !player.queue.isEmpty { player.remove(at: 0) }
            player.player.volume = oldVolume; try? FileManager.default.removeItem(at: file)
        }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let silence = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 441_000))
        silence.frameLength = 441_000
        try XCTUnwrap(silence.floatChannelData)[0].update(repeating: 0, count: Int(silence.frameLength))
        do {
            let output = try AVAudioFile(forWriting: file, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1])
            try output.write(from: silence)
        }
        let data = try Data(contentsOf: file)
        player.player.volume = 0; player.play(track)
        var deadline = Date().addingTimeInterval(5)
        while !player.playing && Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(player.playing)
        speech.start(parts: [data], agentID: nil, pausesMusic: false, failure: "Test") { $0 }
        deadline = Date().addingTimeInterval(3)
        while !speech.playing && Date() < deadline { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(speech.playing); XCTAssertTrue(player.canPause, "Music-host speech must never pause its own queue")
        speech.stop()
        var delivery: CheckedContinuation<Data, Never>?
        speech.start(parts: [0], agentID: nil, pausesMusic: false, failure: "Test") { _ in
            await withCheckedContinuation { delivery = $0 }
        }
        deadline = Date().addingTimeInterval(2)
        while delivery == nil && Date() < deadline { await Task.yield() }
        speech.stop()
        try XCTUnwrap(delivery).resume(returning: data)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(speech.playing); XCTAssertFalse(speech.loading); XCTAssertTrue(player.canPause)
    }

    @MainActor func testTwoDownloadedSongsPlayThroughWithoutPressingNext() async throws {
        let player = MusicPlayer.shared
        let folder = URL.applicationSupportDirectory.appendingPathComponent("FadedMusic", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tracks = (0..<2).map { _ in
            MusicTrack(id: String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(11)),
                       title: "Lokal afspilningstest", artist: "Test", duration: 1)
        }
        let files = tracks.map { folder.appendingPathComponent($0.id + ".m4a") }
        let oldVolume = player.player.volume
        player.pause()
        player.player.volume = 0
        defer {
            player.pause()
            while !player.queue.isEmpty { player.remove(at: 0) }
            player.player.volume = oldVolume
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let silence = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        silence.frameLength = 44_100
        let samples = try XCTUnwrap(silence.floatChannelData)[0]
        samples.update(repeating: 0, count: Int(silence.frameLength))
        for file in files {
            let output = try AVAudioFile(forWriting: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000
            ])
            try output.write(from: silence)
        }
        player.setRepeatAll(false)
        player.play(tracks)
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline && (player.index == 0 || player.canPause) {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(player.index, 1, "The second local file must start without a user tap")
        XCTAssertFalse(player.canPause, "Both files should finish, with no repeat selected")
        XCTAssertNil(player.notice)
    }

    @MainActor func testAddingToActivePlaylistUpdatesQueueWithoutRestartingCurrentSong() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = MusicLibrary(folder: folder)
        let player = MusicPlayer.shared
        defer {
            player.pause()
            while !player.queue.isEmpty { player.remove(at: 0) }
            try? FileManager.default.removeItem(at: folder)
        }
        let first = MusicTrack(id: "aaaaaaaaaaa", title: "Første", artist: "Test", duration: 90)
        let second = MusicTrack(id: "bbbbbbbbbbb", title: "Næste", artist: "Test", duration: 90)
        library.createPlaylist("Aktiv")
        library.createPlaylist("En anden")
        let active = try XCTUnwrap(library.saved.playlists.first?.id)
        let other = try XCTUnwrap(library.saved.playlists.last?.id)
        library.add(first, to: active)
        player.play([first], playlistID: active)
        player.seek(25)
        library.add(second, to: other)
        XCTAssertEqual(player.queue, [first], "Saving to an unrelated playlist must not change playback")
        library.add(second, to: active)
        library.add(second, to: active)
        XCTAssertEqual(player.queue, [first, second])
        XCTAssertEqual(player.index, 0)
        XCTAssertEqual(player.position, 25)
        XCTAssertTrue(player.canPause)
        XCTAssertEqual(try MusicPlaybackSnapshot.load()?.playlistID, active)

        player.pause()
        library.remove(second, from: active)
        XCTAssertEqual(player.queue, [first])
        library.add(second, to: active)
        XCTAssertEqual(player.queue, [first, second])
        XCTAssertFalse(player.canPause, "Editing a paused playlist must not start audio")
        library.remove(first, from: active)
        library.remove(second, from: active)
        library.add(first, to: active)
        library.add(second, to: active)
        XCTAssertFalse(player.canPause, "Refilling an emptied playlist must not restart audio")
        library.deletePlaylist(active)
        XCTAssertNil(player.playlistID)
        XCTAssertEqual(player.queue, [first, second], "Deleting the saved list must not interrupt listening")
    }

    @MainActor func testNaturalEndAdvancesOnceAndDoesNotOverridePause() {
        let player = MusicPlayer.shared
        let first = MusicTrack(id: "aaaaaaaaaaa", title: "Første", artist: "Test", duration: 90)
        let second = MusicTrack(id: "bbbbbbbbbbb", title: "Næste", artist: "Test", duration: 90)
        defer {
            player.pause()
            player.setRepeatAll(false)
            while !player.queue.isEmpty { player.remove(at: 0) }
        }
        // Synchronous main-actor steps: loading is cancelled before any network request starts.
        player.play([first, second])
        player.setRepeatAll(false)
        let ended = AVPlayerItem(url: URL(fileURLWithPath: "/unused-first.m4a"))
        player.player.replaceCurrentItem(with: ended)
        player.playbackDidEnd(ended)
        XCTAssertEqual(player.current, second)
        XCTAssertTrue(player.canPause)
        player.playbackDidEnd(ended)
        XCTAssertEqual(player.current, second, "Duplicate or stale completion cannot skip another track")
        XCTAssertTrue(player.canPause)

        let last = AVPlayerItem(url: URL(fileURLWithPath: "/unused-last.m4a"))
        player.player.replaceCurrentItem(with: last)
        player.pause()
        player.setRepeatAll(true)
        player.playbackDidEnd(last)
        XCTAssertEqual(player.current, second)
        XCTAssertFalse(player.canPause, "A late completion must not undo Pause or the sleep timer")
    }

    @MainActor func testNaturalEndStopsAtLastTrackUnlessRepeatWasChosen() {
        let player = MusicPlayer.shared
        let first = MusicTrack(id: "aaaaaaaaaaa", title: "Første", artist: "Test", duration: 90)
        let last = MusicTrack(id: "bbbbbbbbbbb", title: "Sidste", artist: "Test", duration: 90)
        defer {
            player.pause()
            player.setRepeatAll(false)
            while !player.queue.isEmpty { player.remove(at: 0) }
        }
        for repeats in [false, true] {
            player.play([first, last], at: 1)
            player.setRepeatAll(repeats)
            let item = AVPlayerItem(url: URL(fileURLWithPath: "/unused-last.m4a"))
            player.player.replaceCurrentItem(with: item)
            player.playbackDidEnd(item)
            XCTAssertEqual(player.current, repeats ? first : last)
            XCTAssertEqual(player.canPause, repeats)
            XCTAssertEqual(player.queue, [first, last])
        }
    }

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
