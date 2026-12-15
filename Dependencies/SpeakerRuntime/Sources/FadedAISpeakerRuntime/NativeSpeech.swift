import Foundation
import CoreML
import FluidAudio

public actor NativeSpeech {
    public static let shared = NativeSpeech()
    private var active: NativeVoicePack?
    private var downloading: Set<NativeVoicePack> = []
    private var current: NativeVoicePack?
    private var short: PocketTtsSmallManager?
    private var multi: Supertonic3Manager?
    private var danish: PlapreEngine?
    private var idle: Task<Void, Never>?
    private var releasePending = false

    public func install(_ pack: NativeVoicePack, report: @escaping @Sendable (Double) -> Void) async throws {
        guard active != pack, downloading.insert(pack).inserted else { throw Failure.busy }
        defer { downloading.remove(pack) }
        if current == pack { discard() }
        try await pack.download(report)
    }
    public func remove(_ pack: NativeVoicePack) throws {
        guard active != pack, !downloading.contains(pack) else { throw Failure.busy }
        if current == pack { discard() }
        try pack.erase()
    }
    public enum Failure: LocalizedError {
        case busy, unavailable, audio, language, americanVoice
        public var errorDescription: String? {
            switch self {
            case .americanVoice: "Hent Phonon i Stemmecenter for automatisk amerikansk engelsk, eller vælg en amerikansk iPhone-stemme."
            case .busy: "Stemmen er i brug. Stop afspilningen eller vent, og prøv igen."
            case .unavailable: "Stemmepakken er ikke klar. Tjek den i stemmecentret."
            case .audio: "Stemmen gav ingen brugbar lyd."
            case .language: "Stemmen understøtter ikke dette sprog. Vælg en anden lokal stemme."
            }
        }
    }

    private func discard() {
        idle?.cancel()
        idle = nil
        short = nil
        multi = nil
        danish = nil
        current = nil
        releasePending = false
    }
    public func release() {
        if active == nil { discard() } else { releasePending = true }
    }
    private func finished() {
        active = nil
        if releasePending { discard(); return }
        idle = Task {
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            if !Task.isCancelled { release() }
        }
    }

    /// The same local render loop serves one-shot callers and interactive playback.
    public func render(_ text: String, pack: NativeVoicePack, speaker: String, language: String,
                       rate: Double, streaming: Bool,
                       emit: @escaping @Sendable (Data) -> Void) async throws {
        guard pack.supports(language) else { throw Failure.language }
        guard !text.isEmpty, text.utf8.count <= 4096, pack.voices.contains(speaker), rate.isFinite else {
            throw Failure.unavailable
        }
        let start = ContinuousClock.now
        while active != nil {
            if start.duration(to: .now) > .seconds(10) { throw Failure.busy }
            try await Task.sleep(for: .milliseconds(30))
        }
        try Task.checkCancellation()
        guard !downloading.contains(pack) else { throw Failure.busy }
        idle?.cancel()
        if current != pack { discard() }
        active = pack
        defer { finished() }
        if current == nil { try pack.validate() }
        current = pack
        switch pack {
        case .supertonic:
            let model = multi ?? Supertonic3Manager(directory: pack.folder, vectorEstimator: .aneBucketed(.int6))
            if multi == nil {
                // Refuse to enter FluidAudio’s automatic download path during speech.
                let folder = pack.folder.appendingPathComponent(Repo.supertonic3.folderName)
                let required = ModelNames.Supertonic3.requiredFiles(veVariant: "ane-int6")
                guard required.allSatisfy({ FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }) else {
                    throw Failure.unavailable
                }
                try await model.initialize()
            }
            multi = model
            try Task.checkCancellation()
            let style = try Supertonic3VoiceStyle.load(from: pack.assets.appendingPathComponent("voice_styles/\(speaker).json"))
            let result = try await model.synthesize(text: text, language: language.hasPrefix("en") ? "en" : "da",
                                                    style: style, speed: Float(max(0.7, min(1.5, rate))))
            try Task.checkCancellation()
            emit(try VoiceWave.encode(result.samples, rate: 44_100))
        case .plapre:
            let engine = try danish ?? PlapreEngine(directory: pack.assets)
            danish = engine
            let samples = try engine.render(text, speaker: speaker)
            try Task.checkCancellation()
            emit(try VoiceWave.encode(samples, rate: 24_000))
        case .phonon, .pocket:
            let manager = short ?? PocketTtsSmallManager(model: pack == .pocket ? .english18m : .phonon31m)
            if short == nil {
                try await manager.load(from: pack.assets)
                short = manager
            }
            try Task.checkCancellation()
            let frames = try await manager.synthesizeStreaming(text: text, voice: speaker)
            var buffer: [Float] = []
            var count = 0
            for try await frame in frames {
                try Task.checkCancellation()
                count += frame.samples.count
                guard count <= 24_000 * 90 else { throw Failure.audio }
                buffer += frame.samples
                if streaming && buffer.count >= (count == buffer.count ? 11_520 : 23_040) {
                    emit(try VoiceWave.encode(buffer, rate: 24_000))
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            try Task.checkCancellation()
            guard count > 0 else { throw Failure.audio }
            if !buffer.isEmpty { emit(try VoiceWave.encode(buffer, rate: 24_000)) }
        }
    }
}

enum VoiceWave {
    static func encode(_ samples: [Float], rate: Int) throws -> Data {
        guard !samples.isEmpty, samples.count <= rate * 120, samples.allSatisfy(\.isFinite) else {
            throw NativeSpeech.Failure.audio
        }
        var data = Data()
        let byteCount = samples.count * 2
        data.reserveCapacity(44 + byteCount)
        func put<T: FixedWidthInteger>(_ x: T) {
            withUnsafeBytes(of: x.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        put(UInt32(36 + byteCount))
        data.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: "data".utf8)
        put(UInt32(byteCount))
        let pcm = samples.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
