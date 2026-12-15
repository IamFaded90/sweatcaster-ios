#!/bin/sh
# Real activity/command implementation against a fake receiver in a networkless test container.
set -eu
cd /src
src=Dependencies/CastBrowser/Sources/CastBrowserFeature
tmp=$(mktemp -d /tmp/cast-control.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
# Separate files are important to catch private access regressions.
tr -d '\r' < "$src/CastMediaRoute.swift" > "$tmp/routes.swift"
{
    echo 'import Foundation'
    tr -d '\r' < "$src/FilmDialogue.swift" | sed -n '/^struct FilmReceiverFrame:/,/^}/p'
    tr -d '\r' < "$src/CastPCSwitch.swift" | sed -n '/extension FilmReceiverFrame.Source {/,/^}/p'
    tr -d '\r' < "$src/WebCastiPhone.swift" | sed -n '/^extension Double {/,/^}/p'
} > "$tmp/receiver.swift"
{
    echo 'import Foundation'
    tr -d '\r' < "$src/CastLibraryBridge.swift" | sed -n \
        -e '/^@MainActor public enum CastLibraryBridge/p' \
        -e '/public static let playbackChanged/p' \
        -e '/public struct Playback {/,/private static weak var activeModel:/p' \
        -e '/^    static func update(_ model:/,/^}/p'
} > "$tmp/bridge.swift"
cat > "$tmp/check.swift" <<'SWIFT'
import Foundation
enum State { case playing, paused, buffering }
final class Info {
    var streamDuration = 600.0
    var customData: Any?
}
final class Status {
    var mediaInformation: Info? = Info()
    var playerState: State = .playing
}
final class Client {
    var mediaStatus: Status? = Status()
    var commands = 0
    var ignore = false
    func play() -> Bool { commands += 1; if !ignore { mediaStatus?.playerState = .playing }; return true }
    func pause() -> Bool { commands += 1; if !ignore { mediaStatus?.playerState = .paused }; return true }
}
@MainActor final class GCKCastContext {
    static let instance = GCKCastContext()
    static func sharedInstance() -> GCKCastContext { instance }
    var sessionManager: GCKCastContext { self }
    var currentCastSession: GCKCastContext? { self }
    var remoteMediaClient: Client? = Client()
}
struct FilmStatusCheck { func waitFor(_ ok: Bool) async throws {} }
@MainActor final class CastAppModel {
    enum Work { case running }
    var transferState: Work?
    var castInBackground = false, needsStatusCheck = false, hasActiveMedia = true
    var canControlConfirmedPlayback = true, isPlaying = true, fail = false
    var playbackPosition = 15.0, playbackDuration = 600.0, nowPlayingTitle = "Film", connectionTitle = "TV"
    let confirmedMediaRoute: CastMediaRoute? = .phone
    var mediaID = 1
    var afterProbe: (() -> Void)?
    var filmFrame: FilmReceiverFrame? {
        .init(source: .init(session: ObjectIdentifier(self), mediaID: mediaID, itemID: 1, title: nowPlayingTitle,
                           contentID: "film", subtitles: nil), position: playbackPosition)
    }
    func videoConfirmed(by id: UUID) -> String? { "test" }
    func confirmedFilmFrame() async throws -> FilmReceiverFrame {
        if fail { throw CocoaError(.userCancelled) }
        afterProbe?()
        return filmFrame!
    }
    func refreshRemote() { isPlaying = GCKCastContext.sharedInstance().remoteMediaClient?.mediaStatus?.playerState == .playing }
}
@main struct Check {
    @MainActor static func main() async {
        let model = CastAppModel()
        let client = GCKCastContext.sharedInstance().remoteMediaClient!
        let media = client.mediaStatus!
        let id = UUID().uuidString
        let tags = ["fadedaiAttempt": id]
        media.mediaInformation?.customData = tags
        CastLibraryBridge.update(model)
        precondition(CastLibraryBridge.activity?.playing == true && CastLibraryBridge.activity?.title == nil)
        model.castInBackground = true; model.needsStatusCheck = true
        var allowed = true
        @MainActor func check(_ play: Bool, _ expected: Bool, _ count: Int) async {
            let success = await CastLibraryBridge.controlCast(token: id, play: play) { allowed }
            precondition(success == expected && client.commands == count)
        }
        await check(false, true, 1)
        precondition(CastLibraryBridge.activity?.playing == false)
        await check(false, true, 1)
        await check(true, true, 2)
        precondition(CastLibraryBridge.activity?.playing == true)
        model.fail = true
        await check(false, false, 2)
        model.fail = false
        model.afterProbe = { allowed = false }
        await check(false, false, 2)
        allowed = true
        model.afterProbe = { model.mediaID = 2 }
        await check(false, false, 2)
        model.afterProbe = nil; model.mediaID = 1
        media.mediaInformation?.customData = ["fadedaiAttempt": UUID().uuidString]
        await check(false, false, 2)
        media.mediaInformation?.customData = tags; media.playerState = .buffering
        await check(false, false, 2)
        media.playerState = .playing; client.ignore = true
        await check(false, false, 3)
        model.transferState = .running; CastLibraryBridge.update(model)
        precondition(CastLibraryBridge.activity == nil)
        await check(false, false, 3)
        print("PASS: 10 controls including background, repeat, resume, offline, privacy, replacement, token, buffering, no acknowledgement and system transfer")
    }
}
SWIFT
swiftc -swift-version 5 -parse-as-library "$tmp"/*.swift -o "$tmp/check"
"$tmp/check"
