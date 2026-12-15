import Foundation
#if canImport(BackgroundTasks) && os(iOS)
import BackgroundTasks
import UIKit
#endif

/// Tracks one finite, user-started transfer per kind. Registration alone grants no runtime.
@MainActor
public enum FadedBackgroundWork {
    public enum Kind: String, CaseIterable, Sendable {
        case film, montage, clip, mix
        var title: String {
            switch self {
            case .film: "Sender film til Chromecast"
            case .montage: "Gemmer montage"
            case .clip: "Gemmer klip"
            case .mix: "Gemmer lydmix"
            }
        }
        var identifier: String { (Bundle.main.bundleIdentifier ?? "") + ".faded.transfer." + rawValue }
        public var setting: String {
            switch self {
            case .film: "faded.bg.film"
            case .mix: "faded.bg.mix"
            case .montage, .clip: "faded.bg.clips"
            }
        }
        public var enabled: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? true }
    }
    public enum State: Equatable, Sendable {
        case requesting, running, unavailable, expired, finished
    }

    private static var jobs = [Kind: Job]()
    private static var registered = Set<Kind>()
    private static var didRegister = false

    @MainActor private final class Job {
        let id: UUID
        let changed: @MainActor (State) -> Void
        var startDeadline: Task<Void, Never>?
        var progress = WorkProgress()
        var report: ((Int64) -> Void)?
        var close: ((Bool) -> Void)?
        init(id: UUID, changed: @escaping @MainActor (State) -> Void) {
            self.id = id
            self.changed = changed
        }
    }

    public static func register() {
        guard !didRegister else { return }
        didRegister = true
        #if canImport(BackgroundTasks) && os(iOS)
        if #available(iOS 26.0, *) {
            let allowed = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
            for kind in Kind.allCases where allowed.contains(kind.identifier) {
                if BGTaskScheduler.shared.register(forTaskWithIdentifier: kind.identifier, using: .main, launchHandler: { task in
                    MainActor.assumeIsolated {
                        guard let item = task as? BGContinuedProcessingTask, let job = jobs[kind], job.close == nil else {
                            task.setTaskCompleted(success: false)
                            return
                        }
                        let id = job.id
                        job.startDeadline?.cancel()
                        item.expirationHandler = {
                            Task { @MainActor in end(kind, id: id, state: .expired, success: false) }
                        }
                        item.progress.totalUnitCount = WorkProgress.scale
                        item.progress.completedUnitCount = job.progress.completed
                        job.report = { item.progress.completedUnitCount = $0 }
                        job.close = { success in
                            item.expirationHandler = nil
                            if success { item.progress.completedUnitCount = WorkProgress.scale }
                            item.setTaskCompleted(success: success)
                        }
                        job.changed(.running)
                    }
                }) { registered.insert(kind) }
            }
        }
        #endif
    }

    /// Explain static restrictions before a person tries to lock the screen.
    /// Actual capacity and background time are decided by iOS at submission and launch.
    static func restriction(for kind: Kind) -> String? {
        guard kind.enabled else { return "Baggrundstilstand er slået fra i Indstillinger." }
        #if canImport(BackgroundTasks) && os(iOS)
        guard #available(iOS 26.0, *) else { return "Ekstra baggrundstid kræver iOS 26 eller nyere." }
        guard registered.contains(kind) else { return "iOS kunne ikke registrere baggrundsopgaven i denne installation." }
        if UserDefaults.standard.bool(forKey: "faded.bg.respectLowPower"),
           ProcessInfo.processInfo.isLowPowerModeEnabled {
            return "Energisparefunktionen blokerer ny baggrundstid efter dit valg i Indstillinger."
        }
        return nil
        #else
        return "Ekstra baggrundstid kræver iOS 26 eller nyere."
        #endif
    }

    public static func start(_ kind: Kind, id: UUID, changed: @escaping @MainActor (State) -> Void) {
        guard restriction(for: kind) == nil, jobs[kind] == nil else {
            changed(.unavailable)
            return
        }
        #if canImport(BackgroundTasks) && os(iOS)
        if #available(iOS 26.0, *), UIApplication.shared.applicationState == .active {
            let job = Job(id: id, changed: changed)
            jobs[kind] = job
            changed(.requesting)
            let request = BGContinuedProcessingTaskRequest(identifier: kind.identifier, title: kind.title,
                subtitle: kind == .film ? "Overfører via iPhone" : "Behandler på iPhone")
            request.strategy = .fail
            do {
                try BGTaskScheduler.shared.submit(request)
                job.startDeadline = Task { @MainActor in
                    do { try await Task.sleep(for: .seconds(8)) } catch { return }
                    guard let current = jobs[kind], current.id == id, current.close == nil else { return }
                    end(kind, id: id, state: .unavailable, success: false)
                }
            } catch { end(kind, id: id, state: .unavailable, success: false) }
            return
        }
        #endif
        changed(.unavailable)
    }

    public static func isRunning(_ kind: Kind, id: UUID) -> Bool {
        guard let job = jobs[kind], job.id == id else { return false }
        return job.close != nil
    }

    public static func update(_ kind: Kind, id: UUID, fraction: Double) {
        guard let job = jobs[kind], job.id == id, job.progress.advance(fraction) else { return }
        job.report?(job.progress.completed)
    }

    public static func finish(_ kind: Kind, id: UUID, success: Bool) {
        end(kind, id: id, state: .finished, success: success)
    }

    public static func disable(_ kind: Kind) {
        if let job = jobs[kind] { end(kind, id: job.id, state: .expired, success: false) }
    }

    private static func end(_ kind: Kind, id: UUID, state: State, success: Bool) {
        guard let job = jobs[kind], job.id == id else { return }
        jobs[kind] = nil
        job.startDeadline?.cancel()
        if let close = job.close { close(success) }
        else {
            #if canImport(BackgroundTasks) && os(iOS)
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: kind.identifier)
            #endif
        }
        job.changed(state)
    }
}

/// Reserve the last unit until the operation really succeeds. Never advance on a timer.
struct WorkProgress {
    static let scale: Int64 = 10_000
    private(set) var completed: Int64 = 0

    mutating func advance(_ fraction: Double) -> Bool {
        guard fraction.isFinite, fraction > 0, fraction <= 1 else { return false }
        let units = min(Self.scale - 1, Int64(fraction * Double(Self.scale)))
        guard units > completed else { return false }
        completed = units
        return true
    }
}
