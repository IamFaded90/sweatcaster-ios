import Foundation
#if canImport(UIKit)
import Combine
#endif

/// No free text, filenames, account, task or conversation identifiers in an observation.
struct LabObservation: Codable, Equatable {
    enum Engine: String, Codable {
        case xxs, hauhau9, swiftlet, gguf, apple, systemVoice, supertonic, clone, pico, pocket, eleven, release, auto, connection, speech
        var name: String {
            switch self {
            case .xxs: return "Qwen 9B · XXS"
            case .hauhau9: return "HauhauCS 9B"
            case .swiftlet: return "Swiftlet MoE"
            case .gguf: return "Anden GGUF"
            case .apple: return "Apple · kontrol"
            case .systemVoice: return "iPhone-stemme"
            case .supertonic: return "Supertonic"
            case .clone: return "Chatterbox"
            case .pico: return "Plapre Pico"
            case .pocket: return "Pocket TTS"
            case .eleven: return "ElevenLabs"
            case .release: return "Frigivelse"
            case .auto: return "Automatisk modelvalg"
            case .connection: return "Forbindelse"
            case .speech: return "Talegenkendelse"
            }
        }
    }
    enum Code: String, Codable {
        case ok, cancelled, failed, memory, heat, pressure, context, unavailable, limit, denied, busy
    }
    let engine: Engine
    let code: Code
    let milliseconds: Int
    let firstTokenMS: Int?
    let beforeMiB: Int?
    let peakMiB: Int?
    let afterMiB: Int?
    let lowestAvailableMiB: Int?
    let warnings: Int
    let samples: Int
}

@MainActor final class LabMetrics {
    struct Reading {
        let footprint: Int?
        let available: Int?
    }
    private struct Window {
        let engine: LabObservation.Engine
        let start: Double
        let before: Int?
        var peak: Int?
        var low: Int?
        var count = 0
        var warnings = 0
        mutating func add(_ sample: Reading) {
            if let value = sample.footprint { peak = max(peak ?? value,value) }
            if let value = sample.available { low = min(low ?? value,value) }
            count += 1
        }
    }
    #if canImport(UIKit)
    static let shared = LabMetrics(read:{
        Reading(footprint:LocalCompute.footprint().map { Int($0/1_048_576) },
                available:Int(LocalCompute.headroom/1_048_576))
    })
    let objectWillChange = ObservableObjectPublisher()
    static func engine(_ model: GGUFPhoneModel) -> LabObservation.Engine {
        if model.id == "swiftlet:heretic35" { return .swiftlet }
        let file = model.url.lastPathComponent
        if PhoneMemoryBudget.CompactQwen9B.isXXS(filename:file,bytes:model.bytes) { return .xxs }
        if PhoneMemoryBudget.Hauhau9B.matches(filename:file,bytes:model.bytes) { return .hauhau9 }
        return .gguf
    }
    #endif

    private let read: () -> Reading
    private let time: () -> Double
    private var running: [UUID:Window] = [:]
    private var sampler: Task<Void,Never>?
    private(set) var rows: [LabObservation] = []
    private(set) var tests: [LabTestProgress.Result] = []
    private(set) var sampling = false
    init(read:@escaping () -> Reading, time:@escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.read = read
        self.time = time
    }
    private func notify() {
        #if canImport(UIKit)
        objectWillChange.send()
        #endif
    }
    func remember(_ progress: LabTestProgress) {
        guard !progress.active else { return }
        notify()
        tests = LabTestProgress.Step.allCases.compactMap { progress.results[$0] }
    }
    func clear() {
        notify()
        sampler?.cancel()
        sampler = nil
        running.removeAll()
        sampling = false
        rows = []
        tests = []
    }
    func begin(_ engine: LabObservation.Engine) -> UUID {
        let id = UUID()
        let first = read()
        var window = Window(engine:engine,start:time(),before:first.footprint)
        window.add(first)
        running[id] = window
        if sampler == nil {
            notify()
            sampling = true
            sampler = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds:200_000_000) } catch { return }
                    guard !Task.isCancelled, let self else { return }
                    self.tick()
                }
            }
        }
        return id
    }
    func tick() {
        guard !running.isEmpty else { return }
        let now = read()
        for id in Array(running.keys) { running[id]?.add(now) }
    }
    // Include the decoder's own samples during prefill and generation. They
    // also catch peaks between the main actor's periodic observations.
    func decoded(_ id: UUID, peakBytes: UInt64?) {
        guard let peakBytes else { return }
        running[id]?.add(.init(footprint:Int(peakBytes/1_048_576),available:nil))
    }
    func pressure() {
        tick()
        for id in Array(running.keys) { running[id]?.warnings += 1 }
        mark(.release,.pressure)
    }
    func mark(_ engine: LabObservation.Engine, _ code: LabObservation.Code) {
        let id = begin(engine)
        end(id,code)
    }
    func end(_ id: UUID, _ code: LabObservation.Code, firstToken: Double? = nil) {
        guard var window = running.removeValue(forKey:id) else { return }
        let last = read()
        window.add(last)
        func ms(_ seconds: Double) -> Int { seconds.isFinite ? Int(max(0,min(seconds,86400)) * 1000) : 0 }
        let row = LabObservation(engine:window.engine,code:code,milliseconds:ms(time()-window.start),
            firstTokenMS:firstToken.flatMap { $0.isFinite && $0 >= 0 ? ms($0) : nil },
            beforeMiB:window.before,peakMiB:window.peak,afterMiB:last.footprint,
            lowestAvailableMiB:window.low,warnings:window.warnings,samples:window.count)
        notify()
        rows = [row] + rows.prefix(29)
        if running.isEmpty {
            sampler?.cancel()
            sampler = nil
            sampling = false
        }
    }
}
#if canImport(UIKit)
extension LabMetrics: ObservableObject {}
#endif
