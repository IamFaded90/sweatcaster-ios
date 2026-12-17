// Converts verified video and Code Bot statuses to the existing Live Activity.

import Foundation

/// Observation windows use the time of a successful poll, never the age of a render.
/// A lost connection can keep an old activity visible as stale, but must not block
/// another channel with a fresh sample.
enum LiveObservation {
    static func stamp(_ window: Int) -> Date? {
        guard window > 0 else { return nil }
        return Date(timeIntervalSinceReferenceDate: Double(window) * 15)
    }

    static func fresh(_ stamp: Date?, at now: Date, lifetime: TimeInterval = 50) -> Bool {
        guard let stamp else { return false }
        return (0..<lifetime).contains(now.timeIntervalSince(stamp))
    }

    static func nextExpiry(_ samples: [Date?], cast: Date?, at now: Date) -> Date? {
        var dates = samples.compactMap { fresh($0, at: now) ? $0?.addingTimeInterval(50) : nil }
        if let cast, fresh(cast, at: now, lifetime: 45) {
            dates.append(cast.addingTimeInterval(45))
        }
        return dates.min()
    }
}

struct RenderWork {
    let id: String
    let kind: RenderActivityAttributes.Kind
    let state: RenderActivityAttributes.ContentState
    let active: Bool
    let priority: Int

    init(video: Job) {
        id = video.id
        kind = .video
        let progress = video.status == .completed ? 1 : (video.progress.isFinite ? min(1, max(0, video.progress)) : 0)
        let known = video.status == .completed || (video.status != .queued && video.progress.isFinite && video.progress >= 0)
        state = .init(progress: progress, phase: video.status.title, progressIsKnown: known,
                      isRunning: video.status.active && video.status != .queued)
        active = video.status.active
        priority = video.status == .rendering ? 0 : video.status == .queued ? 3 : 1
    }

    init(code: CodeBatchList.Job) {
        id = code.id
        kind = .code
        let phase: String
        switch code.status {
        case "queued": phase = "Kodejob i kø"
        case "running": phase = "Code Bot arbejder"
        case "review": phase = "Kodeforslag klar til godkendelse"
        case "applied", "completed": phase = "Kodejob afsluttet"
        case "declined": phase = "Ingen ændring foreslået"
        case "failed": phase = "Kodejob mislykkedes"
        case "cancelled": phase = "Kodejob annulleret"
        default: phase = "Ukendt status fra PC’en"
        }
        active = code.status == "queued" || code.status == "running"
        state = .init(progress: 0, phase: phase, progressIsKnown: false, isRunning: code.status == "running")
        priority = code.status == "running" ? 2 : 4
    }
}
