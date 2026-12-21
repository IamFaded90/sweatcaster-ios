import Foundation

// Only fixed identifiers and timings are shareable. Human-facing details remain in the sheet.
struct LabTestProgress {
    enum Step: String, CaseIterable, Identifiable, Codable {
        case memory, tools, services, model, recognition, voice
        var id: String { rawValue }
    }
    enum Status: String, Codable { case waiting, running, passed, review, skipped, failed, stopped }
    struct Result: Codable, Equatable {
        let step: Step
        let status: Status
        let milliseconds: Int
    }
    private(set) var runID: UUID?
    private(set) var results: [Step:Result] = [:]
    var active: Bool { runID != nil }
    var finishedCount: Int { results.values.filter { $0.status != .running && $0.status != .waiting }.count }

    mutating func begin() -> UUID? {
        guard !active else { return nil }
        let id = UUID()
        runID = id
        results = [:]
        return id
    }

    @discardableResult mutating func record(_ id: UUID, _ step: Step, _ status: Status, _ elapsed: Double = 0) -> Bool {
        guard id == runID, status != .waiting else { return false }
        let duration = elapsed.isFinite ? Int(max(0,min(elapsed,86400)) * 1000) : 0
        results[step] = Result(step:step,status:status,milliseconds:duration)
        return true
    }

    mutating func end(_ id: UUID) {
        guard runID == id else { return }
        for step in Step.allCases where results[step]?.status == .running { record(id,step,.stopped) }
        runID = nil
    }

    // Reject echoes, concatenated answers and guesses containing the target as a substring.
    static func matched(_ reply:String, value:Int) -> Bool {
        reply.trimmingCharacters(in:.whitespacesAndNewlines) == String(value)
    }
}

#if canImport(UIKit) && canImport(SwiftUI)
import UIKit
import SwiftUI
import QuartzCore

// Opt in via launch argument on a test device. No prompt or response text is logged.
@MainActor private final class LabFrameSample: NSObject, ObservableObject {
    private var link: CADisplayLink?
    private var previous: CFTimeInterval?
    private var frames = 0, stalls = 0
    private var longest = 0.0

    func update(_ active: Bool) {
        guard ProcessInfo.processInfo.arguments.contains("-LabFrameMeter") else { return }
        if active && link == nil {
            frames = 0; stalls = 0; longest = 0; previous = nil
            let timer = CADisplayLink(target: self, selector: #selector(sample(_:)))
            link = timer
            timer.add(to: .main, forMode: .common)
        } else if !active, let timer = link {
            timer.invalidate()
            link = nil
            print("LabFrameMeter intervals=\(frames) over50ms=\(stalls) longestMs=\(Int(longest * 1000))")
        }
    }

    @objc private func sample(_ sender: CADisplayLink) {
        defer { previous = sender.timestamp }
        guard let last = previous else { return }
        let dt = sender.timestamp - last
        frames += 1
        if dt > 0.05 { stalls += 1 }
        longest = max(longest, dt)
    }
}

struct LabFrameMeter: ViewModifier {
    let streaming: Bool
    @Environment(\.scenePhase) private var phase
    @StateObject private var sample = LabFrameSample()
    func body(content: Content) -> some View {
        content.onChange(of: streaming && phase == .active, initial: true) { _, value in
            sample.update(value)
        }.onDisappear { sample.update(false) }
    }
}
#endif
