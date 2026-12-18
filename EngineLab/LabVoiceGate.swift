#if canImport(UIKit) || LAB_VOICE_GATE_CHECKS
import Foundation

// One local compute lane for chat and neural voices. Cancelling playback may leave a
// Core ML call returning on another executor. Keep the reservation until it returns.
@MainActor enum LabVoiceGate {
    private enum Work { case rendering, inferring, selecting }
    private static var active: Work?
    private static var clearing = false
    private static var pendingRelease = false
    private static var idle: Task<Void, Never>?
    enum Engine { case supertonic, clone, pico, pocket }
    private static var resident: Engine?
    static var busy: Bool { active != nil || clearing }
    static var needsPreparation: Bool { busy || resident != nil }

    private static func unload(releaseWeights: Bool = false) async {
        guard resident != nil || releaseWeights else { return }
        clearing = true
        defer { clearing = false }
        #if canImport(UIKit) && !LAB_VOICE_GATE_CHECKS
        let span = LabMetrics.shared.begin(.release)
        defer { LabMetrics.shared.end(span, .ok) }
        #endif
        if releaseWeights { GGUFPhoneRuntime.releaseIdleWeights() }
        if resident != nil {
            await LabClone.unload()
            await LabSuper.unload()
            resident = nil
        }
    }

    private static func reserve(_ work: Work) async throws {
        // A cancelled Core ML call may take several seconds to return. Auto
        // must never estimate free memory while it is still resident.
        let attempts = work == .selecting ? 600 : 80
        for _ in 0..<attempts {
            if !busy { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        guard !busy else { throw LabVoiceFailure.busy }
        // Test and claim in one actor turn, including across nested unloads.
        active = work
        idle?.cancel()
        idle = nil
    }

    static func prepareForSelection() async throws {
        try await reserve(.selecting)
        defer { active = nil }
        try Task.checkCancellation()
        await unload(releaseWeights: true)
        try Task.checkCancellation()
    }

    static func beginInference() async throws {
        try await reserve(.inferring)
        await unload()
        if Task.isCancelled { endInference(); throw CancellationError() }
    }

    static func endInference() {
        guard active == .inferring else { return }
        active = nil
        if pendingRelease {
            pendingRelease = false
            GGUFPhoneRuntime.releaseIdleWeights()
        }
    }

    static func releaseIfIdle() async {
        guard !busy, resident != nil else { return }
        idle?.cancel()
        await unload()
    }

    static func pressure() {
        idle?.cancel()
        if active == .inferring {
            pendingRelease = true
            return
        }
        GGUFPhoneRuntime.releaseIdleWeights()
        guard active != .rendering else { pendingRelease = true; return }
        Task { if !busy { await unload() } }
    }

    static func run<T: Sendable>(engine: Engine, minimumMiB: Int, _ body: @MainActor () async throws -> T) async throws -> T {
        try await reserve(.rendering)
        defer { active = nil }
        #if canImport(UIKit) && !LAB_VOICE_GATE_CHECKS
        let label: LabObservation.Engine
        switch engine {
        case .clone: label = .clone
        case .pico: label = .pico
        case .pocket: label = .pocket
        case .supertonic: label = .supertonic
        }
        let span = LabMetrics.shared.begin(label)
        #endif
        do {
            try Task.checkCancellation()
            GGUFPhoneRuntime.releaseIdleWeights()
            let minimum = UInt64(max(1,minimumMiB))
            if resident != engine || LocalCompute.headroom / 1_048_576 < minimum {
                await unload()
            }
            try Task.checkCancellation()
            #if os(iOS)
            if ProcessInfo.processInfo.thermalState == .critical { throw LabVoiceFailure.heat }
            #endif
            guard LocalCompute.headroom / 1_048_576 >= minimum else { throw LabVoiceFailure.memory }
            resident = engine
            let result = try await body()
            try Task.checkCancellation()
            if pendingRelease {
                await unload()
                try Task.checkCancellation()
            } else {
                idle = Task {
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                    if !busy && !Task.isCancelled { await unload() }
                }
            }
            pendingRelease = false
            #if canImport(UIKit) && !LAB_VOICE_GATE_CHECKS
            LabMetrics.shared.end(span, .ok)
            #endif
            return result
        } catch {
            await unload()
            pendingRelease = false
            #if canImport(UIKit) && !LAB_VOICE_GATE_CHECKS
            switch error {
            case LabVoiceFailure.memory: LabMetrics.shared.end(span, .memory)
            case LabVoiceFailure.heat: LabMetrics.shared.end(span, .heat)
            case is CancellationError: LabMetrics.shared.end(span, .cancelled)
            default: LabMetrics.shared.end(span, Task.isCancelled ? .cancelled : .failed)
            }
            #endif
            throw error
        }
    }
}
#endif
