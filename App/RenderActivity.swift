import ActivityKit
import AVFAudio
import CastBrowserFeature
import CoreMLLLM
import CryptoKit
import Observation
import SwiftUI
import UIKit

/// Separate tickets prevent one window completing another window's image work.
@MainActor @Observable final class PublicImageWork {
    static let shared = PublicImageWork()
    private var tickets = Set<UUID>()
    var active: Bool { !tickets.isEmpty }
    func begin() -> UUID {
        let id = UUID()
        tickets.insert(id)
        return id
    }
    func end(_ id: UUID) { tickets.remove(id) }
}

@MainActor @Observable final class ChatIslandStatus {
    static let shared = ChatIslandStatus()
    private var replies = Set<UUID>()
    var replying: Bool { !replies.isEmpty }
    var hasPortrait = false

    func setReply(_ id: UUID, active: Bool) {
        if active { replies.insert(id) } else { replies.remove(id) }
    }
}

private struct SurfaceWork: Equatable {
    var state: RenderActivityAttributes.ContentState
    var observedAt: Date?
    var figure: String?
    var paired = false
    var foregroundOnly = true

    init(_ surface: RenderActivityAttributes.Surface, _ phase: String, progress: Double? = nil,
         detail: String? = nil, running: Bool = true, observedAt: Date? = nil,
         paired: Bool = false, foregroundOnly: Bool = true, songJobID: UUID? = nil) {
        // Avoid sending a new lock-screen update for every network chunk.
        let fraction = progress.flatMap { $0.isFinite ? (min(1, max(0, $0)) * 100).rounded(.down) / 100 : nil }
        state = .init(progress: fraction ?? 0, phase: phase, progressIsKnown: fraction != nil, isRunning: running)
        state.surface = surface
        state.songJobID = songJobID
        state.detail = detail
        self.observedAt = observedAt
        self.paired = paired
        self.foregroundOnly = foregroundOnly
    }
}

/// Keep frequent status changes isolated from the home screen and its navigation.
@MainActor struct RenderActivityMonitor: View {
    let model: Model
    let pcRevision: String
    let pairing: String?
    let enabled: Bool
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @ObservedObject private var song = PhoneSongStudio.shared
    @ObservedObject private var session = SongStudioSession.shared
    @ObservedObject private var video = PhoneVideoStudio.shared
    @State private var cast: CastLibraryBridge.ActivityStatus?
    @State private var sampleRevision = false
    @AppStorage("fadedai.mascot.status.v1") private var selectedFigure = "youngYN"

    private struct Revision: Equatable {
        let sampleRevision: Bool
        let songUnavailable: Bool
        let figure: String
        let pc: String
        let enabled: Bool
        let phase: ScenePhase
        let work: SurfaceWork?
    }

    var body: some View {
        let work = enabled ? currentWork : nil
        // Progress from an unrelated PC job must not renew a stale phone or Cast sample.
        let revision = Revision(sampleRevision: sampleRevision, songUnavailable: session.pcStatusUnavailable, figure: work?.figure ?? selectedFigure,
                                pc: work == nil ? pcRevision : (work?.paired == true ? pairing ?? "" : ""),
                                enabled: enabled, phase: phase, work: work)
        let expiry = enabled && phase == .active ? LiveObservation.nextExpiry(
            [LiveObservation.stamp(model.jobsObservationWindow), LiveObservation.stamp(model.codeJobsObservationWindow),
             session.lastPCUpdate], cast: cast?.observedAt, at: .now) : nil
        return Color.clear
            .allowsHitTesting(false)
            .task(id: expiry) {
                guard let expiry else { return }
                // One wake-up per expiry while visible. Do not poll, restart or resubmit work.
                do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow) + 0.1)) }
                catch { return }
                if !Task.isCancelled { sampleRevision.toggle() }
            }
            .onChange(of: enabled && phase == .active, initial: true) { _, _ in refreshCast() }
            .onReceive(NotificationCenter.default.publisher(for: CastLibraryBridge.playbackChanged)) { _ in
                refreshCast()
            }
            .task(id: revision) {
                repeat {
                    await RenderLiveActivity.shared.sync(jobs: model.jobs, codeJobs: model.observedCodeJobs,
                        videoWindow: model.jobsObservationWindow, codeWindow: model.codeJobsObservationWindow,
                        pairing: pairing, connected: model.connected, enabled: enabled, work: work,
                        background: phase == .background, figure: revision.figure)
                    if enabled { WidgetSnapshotPublisher.publishStatus(model: model, agent: agent, session: session) }
                    // Long local operations can be indeterminate. Recheck only their in-memory
                    // state while visible. Remote status always requires a fresh observation.
                    guard phase == .active, let work, work.observedAt == nil else { return }
                    do { try await Task.sleep(for: .seconds(35)) } catch { return }
                } while !Task.isCancelled && currentWork == work
            }
    }

    private func refreshCast() {
        let next = enabled ? CastLibraryBridge.activity : nil
        if cast != next { cast = next }
    }

    private var currentWork: SurfaceWork? {
        if let cast, LiveObservation.fresh(cast.observedAt, at: .now, lifetime: 45) {
            var value = SurfaceWork(.cast, cast.phase, progress: cast.progress, detail: cast.detail,
                                    running: cast.playing == true, observedAt: cast.observedAt, foregroundOnly: false)
            value.state.castToken = cast.token
            value.state.playing = cast.playing
            value.state.filmTitle = cast.title
            return value
        }
        if PublicImageWork.shared.active { return SurfaceWork(.image, "Skaber billede") }
        if video.busy {
            return SurfaceWork(.localVideo, video.stopping ? "Stopper videoopgaven" : "Arbejder med video",
                               progress: video.fraction)
        }
        if song.busy && song.showingSongStatus {
            return SurfaceWork(.song, "Skaber sang på iPhone", songJobID: song.generatingSongID)
        }
        if session.busy {
            if let pending = session.pendingPCSubmission, pending.targetID == (model.api as? LiveAPI)?.queueTargetID,
               pairing != nil {
                return SurfaceWork(.song, "Tjekker sang på PC", paired: true, songJobID: pending.receipt.id)
            }
            return SurfaceWork(.song, "Sangstudiet arbejder")
        }
        if model.connected, pairing != nil, session.connectionID == (model.api as? LiveAPI)?.queueTargetID,
           !session.pcStatusUnavailable, let stamp = session.lastPCUpdate,
           LiveObservation.fresh(stamp, at: .now), let job = session.catalog?.jobs.first(where: { !$0.finished }) {
            // Only the engine's rendering stage confirms that generation has begun.
            let phase = job.progressStep == 2 ? "Laver sang" : job.progressTitle
            return SurfaceWork(.song, phase, observedAt: stamp, paired: true, foregroundOnly: false, songJobID: job.id)
        }

        // Never put task text, names, tool inputs or model identifiers in the activity.
        var waiting = 0, queued = 0, running = 0
        var owners = Set<UUID>()
        for task in agent.records where FadedWorkDockEntry.current(task) {
            owners.insert(task.owner)
            if task.state == .running { running += 1 }
            if task.state == .queued { queued += 1 }
            if task.state == .awaitingApproval { waiting += 1 }
        }
        // Fælles opgaver bruger den valgte statusfigur. Ved én anden ejer
        // bruges den bots kendte figur. Ingen identifikator sendes til widgetten.
        func assistant(_ phase: String, detail: String?, running: Bool, foregroundOnly: Bool = true) -> SurfaceWork {
            var value = SurfaceWork(.assistant, phase, detail: detail, running: running, foregroundOnly: foregroundOnly)
            // Læs den observerede profilkilde, så et figurskift opdaterer
            // aktiviteten uden at afkode profilbilleder eller vente på et jobskift.
            if owners.count == 1, let owner = owners.first, owner != ChatView.mainPreferenceOwnerID,
               !MigratedAppData.shared.villageBots.isEmpty {
                value.figure = VillageCharacterCatalog.indexedFigure(for: owner)
            }
            return value
        }
        let counts = [running > 0 ? "\(running) aktive" : nil, queued > 0 ? "\(queued) i kø" : nil,
                      waiting > 0 ? "\(waiting) afventer dig" : nil].compactMap { $0 }
        let detail = running + queued + waiting > 1 ? counts.joined(separator: " · ") : nil
        if waiting > 0 {
            var work = assistant("Afventer din godkendelse", detail: detail, running: false, foregroundOnly: false)
            work.state.approvalsPending = waiting
            return work
        }
        if running > 0 {
            return assistant(running == 1 ? "Arbejder på din opgave" : "Arbejder på dine opgaver", detail: detail, running: true)
        }
        if ChatIslandStatus.shared.replying {
            return SurfaceWork(.assistant, "Skriver svar", running: true, foregroundOnly: true)
        }
        if let download { return download }
        if model.connected, pairing != nil {
            let now = Date()
            if LiveObservation.fresh(LiveObservation.stamp(model.jobsObservationWindow), at: now),
               model.jobs.contains(where: { $0.status.active && $0.status != .queued }) { return nil }
            if LiveObservation.fresh(LiveObservation.stamp(model.codeJobsObservationWindow), at: now),
               model.observedCodeJobs.contains(where: { $0.status == "running" }) { return nil }
        }
        if queued > 0 {
            return assistant(queued == 1 ? "Opgaven står i kø" : "Opgaver i kø", detail: detail, running: false)
        }
        return nil
    }

    private var download: SurfaceWork? {
        let gguf = GGUFModelDownloads.shared
        if let pending = gguf.pending, !gguf.interrupted, !gguf.isPausing {
            return transfer(gguf.progress, bytes: pending.file.bytes)
        }
        let images = StudioImageDownloads.shared
        if let model = images.activeModel, !images.isInterrupted, !images.isUserPaused, !images.isWaitingForModelCheck {
            if images.validationLabel != nil { return SurfaceWork(.download, "Kontrollerer modellen") }
            return transfer(images.progress, bytes: model.downloadFiles.reduce(0) { $0 + $1.bytes })
        }
        let phone = PhoneModelDownloads.shared
        if phone.preparingModelID != nil { return SurfaceWork(.download, "Klargør modellen") }
        if phone.directModelID != nil { return transfer(phone.directProgress) }
        let core = ModelDownloader.shared
        if core.isDownloading && !core.isPaused { return transfer(core.progress) }
        if (song.busy && !song.deletingModel) || (song.referenceBusy && !song.deletingReferenceModel) {
            return SurfaceWork(.song, "Henter sangmodel", progress: song.downloadFraction,
                               detail: song.downloadSize.isEmpty ? nil : song.downloadSize)
        }
        return nil
    }

    private func transfer(_ progress: Double?, bytes: Int64? = nil) -> SurfaceWork {
        let size = bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) + " i alt" }
        return SurfaceWork(.download, "Henter model", progress: progress, detail: size, foregroundOnly: false)
    }
}

@MainActor final class RenderLiveActivity {
    static let shared = RenderLiveActivity()
    // On cold launch the catalogue may still be empty. Only use the activity
    // issued for this pairing and this reset generation as a PC lookup hint.
    func hasPCSong(_ id: UUID, pairing: String?) -> Bool {
        guard let pairing else { return false }
        let key = digest("render-activity\n" + pairing)
        return Activity<RenderActivityAttributes>.activities.contains {
            $0.attributes.pairingKey == key && $0.content.state.surface == .song &&
            $0.content.state.songJobID == id
        }
    }
    // A cold-started intent must never restore permission from a previous app session.
    private(set) var controlsEnabled = false

    private struct Snapshot {
        let videoJobs: [Job]
        let codeJobs: [CodeBatchList.Job]
        let videoWindow: Int
        let codeWindow: Int
        let pairingKey: String?
        let connected: Bool
        let enabled: Bool
        let work: SurfaceWork?
        let background: Bool
        let figure: String

        var jobs: [RenderWork] { videoJobs.map(RenderWork.init(video:)) + codeJobs.map(RenderWork.init(code:)) }

        func observedAt(_ kind: RenderActivityAttributes.Kind) -> Date? {
            let window = kind == .video ? videoWindow : codeWindow
            return LiveObservation.stamp(window)
        }

        func state(for job: RenderWork) -> RenderActivityAttributes.ContentState {
            var state = job.state
            state.lastUpdatedAt = job.kind == .video
                ? videoJobs.first { $0.id == job.id }?.updated_at : observedAt(job.kind)
            return state
        }
    }

    private var pending: Snapshot?
    private var updating = false

    fileprivate func sync(jobs: [Job], codeJobs: [CodeBatchList.Job], videoWindow: Int, codeWindow: Int,
                          pairing: String?, connected: Bool, enabled: Bool, work: SurfaceWork?, background: Bool,
                          figure: String) async {
        guard !Task.isCancelled else { return }
        if !enabled || work?.state.surface != .cast { controlsEnabled = false }
        pending = Snapshot(videoJobs: jobs, codeJobs: codeJobs, videoWindow: videoWindow, codeWindow: codeWindow,
                           pairingKey: pairing.map { digest("render-activity\n" + $0) },
                           connected: connected, enabled: enabled, work: work, background: background, figure: figure)
        guard !updating else { return }
        updating = true
        defer { updating = false }
        while let latest = pending {
            pending = nil
            await apply(latest)
        }
    }

    private func apply(_ snapshot: Snapshot) async {
        let enabled = snapshot.enabled && ActivityAuthorizationInfo().areActivitiesEnabled
        defer {
            ChatIslandStatus.shared.hasPortrait = enabled && Activity<RenderActivityAttributes>.activities.contains {
                $0.activityState == .active && $0.content.state.portraitJPEG != nil
            }
        }
        let pairingKey = enabled ? snapshot.pairingKey : nil
        let surface = enabled ? snapshot.work : nil
        if surface?.state.surface != .cast { controlsEnabled = false }
        let jobs = surface == nil && pairingKey != nil && snapshot.connected ? snapshot.jobs : []
        let now = Date()
        let active = jobs.filter(\.active)
        let job = active.filter { LiveObservation.fresh(snapshot.observedAt($0.kind), at: now) }
            .min { $0.priority < $1.priority } ?? active.min { $0.priority < $1.priority }
        // All local surfaces share a single, session-neutral activity. Only PC work
        // may carry a pairing key. Switching PC or disabling activities clears it.
        let targetPairing = surface?.paired == false ? nil : pairingKey
        let key = surface != nil ? "current-work" :
            job.flatMap { work in pairingKey.map { jobKey(pairing: $0, job: work) } }
        var current: Activity<RenderActivityAttributes>?

        for activity in Activity<RenderActivityAttributes>.activities {
            if enabled, key == nil, activity.content.state.surface == .song,
               let id = activity.content.state.songJobID,
               confirmedSong(id, source: activity.attributes.pairingKey, current: pairingKey) {
                // Build a fresh snapshot. ContentState.phase and progress are immutable.
                let result = RenderActivityAttributes.ContentState(
                    progress: 1, phase: "Klar", progressIsKnown: true, isRunning: false,
                    lastUpdatedAt: .now, surface: .song, songJobID: id,
                    portraitJPEG: activity.content.state.portraitJPEG
                )
                await activity.end(ActivityContent(state: result, staleDate: nil),
                                   dismissalPolicy: .after(.now.addingTimeInterval(90)))
                continue
            }
            guard enabled, activity.attributes.pairingKey == targetPairing else {
                await activity.end(nil, dismissalPolicy: .immediate)
                continue
            }
            // Preserve only this paired song's last observation. Never start a
            // replacement activity or advance its timestamp while a poll is delayed or fails.
            if key == nil, pairingKey != nil, activity.content.state.surface == .song,
               let id = activity.content.state.songJobID,
               (SongStudioSession.shared.pcStatusUnavailable ||
                !LiveObservation.fresh(SongStudioSession.shared.lastPCUpdate, at: now)),
               SongStudioSession.shared.catalog?.jobs.contains(where: { $0.id == id && !$0.finished }) == true {
                if activity.activityState == .active {
                    await activity.update(ActivityContent(state: activity.content.state, staleDate: .now))
                }
                continue
            }
            if surface == nil, !snapshot.connected, pairingKey != nil,
               activity.attributes.kind != nil || activity.content.state.surface == .song {
                if activity.activityState == .active {
                    await activity.update(ActivityContent(state: activity.content.state, staleDate: .now))
                }
                continue
            }
            if activity.attributes.jobKey == key && current == nil {
                current = activity
                continue
            }
            let previous = pairingKey.flatMap { pairing in
                jobs.first { jobKey(pairing: pairing, job: $0) == activity.attributes.jobKey }
            }
            let finished = previous.flatMap { $0.active ? nil : withPortrait(snapshot.state(for: $0), figure: snapshot.figure) }
            let dismissal: ActivityUIDismissalPolicy = finished == nil || key != nil ? .immediate : .after(.now.addingTimeInterval(90))
            await activity.end(finished.map { ActivityContent(state: $0, staleDate: nil) }, dismissalPolicy: dismissal)
        }

        guard let key, pending == nil else { return }
        let content: ActivityContent<RenderActivityAttributes.ContentState>
        if let surface {
            var state = surface.state
            let stamp = surface.observedAt ?? .now
            state.lastUpdatedAt = stamp
            let lifetime: TimeInterval = state.surface == .cast ? 45 : 50
            let expires = surface.foregroundOnly && snapshot.background ? Date.now : stamp.addingTimeInterval(lifetime)
            content = ActivityContent(state: withPortrait(state, figure: snapshot.figure), staleDate: expires)
        } else if let job, let stamp = snapshot.observedAt(job.kind) {
            content = ActivityContent(state: withPortrait(snapshot.state(for: job), figure: snapshot.figure),
                                      staleDate: stamp.addingTimeInterval(50))
        } else { return }
        if let current {
            if current.content.state != content.state || current.content.staleDate != content.staleDate {
                await current.update(content)
            }
        } else if let expiry = content.staleDate, expiry > .now, UIApplication.shared.applicationState == .active {
            do {
                let attributes = RenderActivityAttributes(jobKey: key, kind: job?.kind, pairingKey: targetPairing)
                _ = try Activity.request(attributes: attributes, content: content)
            } catch {
                AppDiagnostics.record(error)
                return
            }
        }
        if pending == nil, UIApplication.shared.applicationState == .active, surface?.state.surface == .cast,
           let expiry = content.staleDate, expiry > .now {
            controlsEnabled = true
        }
    }

    // Widgetten har ikke appens ressourcekatalog. Medsend kun et lille,
    // genbrugt stillbillede fra de kendte lokale figurer. Bevar plads til
    // aktivitetens faste felter og behold status uden billede ved pladsmangel.
    private var portraits: [String: Data] = [:]

    private func withPortrait(_ state: RenderActivityAttributes.ContentState,
                              figure: String) -> RenderActivityAttributes.ContentState {
        let pose = state.surface == .cast && state.playing == true && figure == "youngYN" ? "youngYN-film" : figure
        guard let jpeg = portrait(for: pose) else { return state }
        var result = state
        result.portraitJPEG = jpeg
        guard let data = try? JSONEncoder().encode(result), data.count <= 3200 else { return state }
        return result
    }

    func portrait(for figure: String) -> Data? {
        if let data = portraits[figure] { return data }
        let source: UIImage?
        if figure == "youngYN-film" {
            source = MusePose.cinema.portraitTile ?? FadedYNStill.approvedPortrait
        } else if figure == "youngYN-music" {
            source = MusePose.music.portraitTile ?? FadedYNStill.approvedPortrait
        } else if FadedMascotFigure.isFigure(figure) {
            source = FadedMascotFigure.portraitImage(figure)
        } else if figure == "youngYN" {
            source = FadedYNStill.approvedPortrait ?? UIImage(named: FadedMascot.defaultPortraitName)
        } else if VillageCharacterCatalog.all.contains(where: { $0.id == figure }) {
            source = VillageProductionArt.still(character: figure)
        } else {
            return nil
        }
        guard let source, source.size.width > 0, source.size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        for side: CGFloat in [72, 56, 40] {
        let box = CGRect(x: 0, y: 0, width: side, height: side)
        let factor = max(box.width / source.size.width, box.height / source.size.height)
        let width = source.size.width * factor
        let height = source.size.height * factor
        let image = UIGraphicsImageRenderer(size: box.size, format: format).image { context in
            UIColor(white: 0.12, alpha: 1).setFill()
            context.fill(box)
            source.draw(in: CGRect(x: (box.width - width) / 2, y: (box.height - height) / 2,
                                   width: width, height: height))
        }
        guard let jpeg = image.jpegData(compressionQuality: 0.65), jpeg.count <= 1850 else { continue }
        portraits[figure] = jpeg
        return jpeg
        }
        return nil
    }

    private func confirmedSong(_ id: UUID, source: String?, current: String?) -> Bool {
        guard let file = SongLibrary().localURL(SongLibrary.trackID(id)),
              FileManager.default.isReadableFile(atPath: file.path),
              let audio = try? AVAudioFile(forReading: file), audio.length > 0 else { return false }
        guard let source else {
            return PhoneSongStudio.shared.songs.contains { $0.id == id && $0.state == "completed" }
        }
        let session = SongStudioSession.shared
        guard source == current, !session.pcStatusUnavailable, let stamp = session.lastPCUpdate,
              LiveObservation.fresh(stamp, at: .now) else { return false }
        return session.catalog?.jobs.contains { $0.id == id && $0.state == "completed" } == true
    }

    private func jobKey(pairing: String, job: RenderWork) -> String {
        let id = job.kind == .video ? job.id : "code:\(job.id)"
        return digest("\(pairing)\n\(id)")
    }

    private func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
