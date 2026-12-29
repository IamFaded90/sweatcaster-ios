import Foundation
import UIKit
import WidgetKit

/// Skriver hjemmeskærms-widgettens snapshot fra appens ægte kilder og
/// genindlæser widget-tidslinjerne ved hver skrivning.
/// - Musikfelterne skrives fra MusicPlayer de samme steder, som allerede
///   opdaterer Dynamic Island (refreshIsland + når coveret er hentet).
/// - Statusfelterne skrives fra RenderActivityMonitor, som i forvejen
///   samler PC-forbindelse, godkendelser og sangstatus til Live Activity.
/// Felter uden en ægte kilde bliver stående tomme — der gættes aldrig.
@MainActor enum WidgetSnapshotPublisher {
    static func publishMusic(player: MusicPlayer) {
        let track = player.current
        let artwork = player.widgetArtwork
        // Cover-filen i gruppen skiftes kun, når den hører til en anden sang,
        // så widgetten aldrig viser et gammelt cover til en ny sang.
        if WidgetSnapshotStore.read().artworkID != artwork?.id {
            WidgetSnapshotStore.writeArtwork(artwork?.data)
        }
        WidgetSnapshotStore.update { snapshot in
            snapshot.songTitle = track.map { String($0.title.prefix(72)) }
            snapshot.songArtist = track.map { String($0.artist.prefix(48)) }
            snapshot.artworkID = artwork?.id
            snapshot.isPlaying = player.playing
            if track != nil, player.duration.isFinite, player.duration > 0 {
                snapshot.progress = min(1, max(0, player.position / player.duration))
                snapshot.progressKnown = true
            } else {
                snapshot.progress = 0
                snapshot.progressKnown = false
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func publishStatus(model: Model, agent: PhoneAgentCoordinator, session: SongStudioSession) {
        // Samme filter og sortering som arbejdsdocken og Live Activity:
        // kun aktuelle opgaver, godkendelser først, nyeste øverst.
        let awaiting = AgentWorkProjection.ordered(agent.records.filter {
            FadedWorkDockEntry.current($0) && $0.state == .awaitingApproval
        })
        let top = awaiting.first
        let topSource = top.flatMap { record -> String? in
            if record.owner == ChatView.mainPreferenceOwnerID { return "FadedAI" }
            return VillageBot.list(from: MigratedAppData.shared.villageBots)
                .first { $0.id == record.owner }?.name
        }
        // Seneste aktivitet: nyeste afsluttede sang på tværs af telefonens
        // og PC-katalogets sangjobs — samme sammenlægning som SongActivityLink.
        let finishedSongs = (PhoneSongStudio.shared.songs + (session.catalog?.jobs ?? []))
            .filter { $0.finished && $0.state != "removed" }
        let latest = finishedSongs.max {
            ($0.progress?.updated ?? $0.created) < ($1.progress?.updated ?? $1.created)
        }
        let connected = model.connected
        WidgetSnapshotStore.update { snapshot in
            snapshot.pcOnline = connected
            if connected {
                snapshot.pcLastSeen = .now
            } else if snapshot.pcLastSeen == nil {
                snapshot.pcLastSeen = session.lastPCUpdate
            }
            snapshot.awaitingCount = awaiting.count
            snapshot.topAwaitingTitle = top?.pending?.title ?? top?.message
            snapshot.topAwaitingSource = topSource
            snapshot.topAwaitingAt = top?.updated
            if let latest {
                snapshot.latestActivityText =
                    (latest.state == "completed" ? "Sang færdig: " : "Sang stoppede: ") + latest.title
                snapshot.latestActivityAt =
                    Date(timeIntervalSince1970: latest.progress?.updated ?? latest.created)
                snapshot.latestActivitySongID = latest.id.uuidString
            } else {
                snapshot.latestActivityText = nil
                snapshot.latestActivityAt = nil
                snapshot.latestActivitySongID = nil
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Udfører en frisk musikkommando fra widgetten i MusicPlayer.
    /// Forældede kommandoer (appen var helt lukket) smides væk.
    static func consumeMusicCommand() {
        guard let command = WidgetSnapshotStore.takeCommand(), command.isFresh else { return }
        let player = MusicPlayer.shared
        switch command.kind {
        case .toggle: player.toggle()
        case .next: player.next()
        case .previous: player.previous()
        }
        publishMusic(player: player)
    }
}

/// Modtager til widgettens musikkommandoer i appens proces.
/// Installeres én gang fra MusicPlayer.init:
/// - FadedMusicControl.handle sættes, så intents udført i appens proces
///   kalder MusicPlayer direkte (samme mønster som FadedCastControl).
/// - En Darwin-observer fanger kommandoer fra widget-udvidelsen, mens
///   appen lever (under afspilning gør den det pga. audio-baggrunden),
///   og didBecomeActive tager resten, mens de stadig er friske.
@MainActor final class WidgetMusicCommandReceiver {
    static let shared = WidgetMusicCommandReceiver()
    private var installed = false
    private var activeObserver: NSObjectProtocol?

    func install() {
        guard !installed else { return }
        installed = true
        FadedMusicControl.handle = { command in
            let player = MusicPlayer.shared
            switch command {
            case .toggle: player.toggle()
            case .next: player.next()
            case .previous: player.previous()
            }
            WidgetSnapshotPublisher.publishMusic(player: player)
            return true
        }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            fadedWidgetCommandCallback,
            WidgetSnapshotStore.commandNotification as CFString,
            nil, .deliverImmediately)
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in WidgetSnapshotPublisher.consumeMusicCommand() }
        }
    }
}

private func fadedWidgetCommandCallback(
    _ center: CFNotificationCenter?, _ observer: UnsafeMutableRawPointer?,
    _ name: CFNotificationName?, _ object: UnsafeRawPointer?,
    _ userInfo: CFDictionary?
) {
    DispatchQueue.main.async {
        Task { @MainActor in WidgetSnapshotPublisher.consumeMusicCommand() }
    }
}
