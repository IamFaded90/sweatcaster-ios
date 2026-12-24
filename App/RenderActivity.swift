import ActivityKit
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

private struct SurfaceWork: Equatable {
    var state: RenderActivityAttributes.ContentState
    var observedAt: Date?
    var paired = false
    var foregroundOnly = true

    init(_ surface: RenderActivityAttributes.Surface, _ phase: String, progress: Double? = nil,
         detail: String? = nil, running: Bool = true, observedAt: Date? = nil,
         paired: Bool = false, foregroundOnly: Bool = true) {
        // Avoid sending a new lock-screen update for every network chunk.
        let fraction = progress.flatMap { $0.isFinite ? (min(1, max(0, $0)) * 100).rounded(.down) / 100 : nil }
        state = .init(progress: fraction ?? 0, phase: phase, progressIsKnown: fraction != nil, isRunning: running)
        state.surface = surface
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

    private struct Revision: Equatable {
        let sampleRevision: Bool
        let pc: String
        let enabled: Bool
        let phase: ScenePhase
        let work: SurfaceWork?
    }

    var body: some View {
        let work = enabled ? currentWork : nil
        // Progress from an unrelated PC job must not renew a stale phone or Cast sample.
        let revision = Revision(sampleRevision: sampleRevision,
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
                        background: phase == .background)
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
        if song.busy && song.showingSongStatus { return SurfaceWork(.song, "Skaber sang på iPhone") }
        if session.busy { return SurfaceWork(.song, "Sangstudiet arbejder") }
        if model.connected, pairing != nil, session.connectionID == (model.api as? LiveAPI)?.queueTargetID,
           !session.pcStatusUnavailable, let stamp = session.lastPCUpdate,
           LiveObservation.fresh(stamp, at: .now), let job = session.catalog?.jobs.first(where: { !$0.finished }) {
            return SurfaceWork(.song, job.progressTitle, observedAt: stamp, paired: true, foregroundOnly: false)
        }

        // Never put task text, names, tool inputs or model identifiers in the activity.
        var waiting = 0, queued = 0, running = 0
        for task in agent.records where FadedWorkDockEntry.current(task) {
            if task.state == .running { running += 1 }
            if task.state == .queued { queued += 1 }
            if task.state == .awaitingApproval { waiting += 1 }
        }
        let counts = [running > 0 ? "\(running) aktive" : nil, queued > 0 ? "\(queued) i kø" : nil,
                      waiting > 0 ? "\(waiting) afventer dig" : nil].compactMap { $0 }
        let detail = running + queued + waiting > 1 ? counts.joined(separator: " · ") : nil
        if waiting > 0 {
            var work = SurfaceWork(.assistant, "Afventer din godkendelse", detail: detail, running: false, foregroundOnly: false)
            work.state.approvalsPending = waiting
            return work
        }
        if running > 0 {
            return SurfaceWork(.assistant, running == 1 ? "Arbejder på din opgave" : "Arbejder på dine opgaver", detail: detail)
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
            return SurfaceWork(.assistant, queued == 1 ? "Opgaven står i kø" : "Opgaver i kø", detail: detail, running: false)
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
                          pairing: String?, connected: Bool, enabled: Bool, work: SurfaceWork?, background: Bool) async {
        guard !Task.isCancelled else { return }
        if !enabled || work?.state.surface != .cast { controlsEnabled = false }
        pending = Snapshot(videoJobs: jobs, codeJobs: codeJobs, videoWindow: videoWindow, codeWindow: codeWindow,
                           pairingKey: pairing.map { digest("render-activity\n" + $0) },
                           connected: connected, enabled: enabled, work: work, background: background)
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
            guard enabled, activity.attributes.pairingKey == targetPairing else {
                await activity.end(nil, dismissalPolicy: .immediate)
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
            let finished = previous.flatMap { $0.active ? nil : snapshot.state(for: $0) }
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
            content = ActivityContent(state: state, staleDate: expires)
        } else if let job, let stamp = snapshot.observedAt(job.kind) {
            content = ActivityContent(state: snapshot.state(for: job), staleDate: stamp.addingTimeInterval(50))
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

    private func jobKey(pairing: String, job: RenderWork) -> String {
        let id = job.kind == .video ? job.id : "code:\(job.id)"
        return digest("\(pairing)\n\(id)")
    }

    private func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
