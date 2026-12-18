// Adapted from FluidAudio e2ea498 (Apache-2.0) by FadedAI. Local files only, no hub, logging or automatic downloads.
@preconcurrency import CoreML
import Foundation

public actor Supertonic3Manager {

    public static var manifest: URL? { Bundle.module.url(forResource: "SupertonicPack", withExtension: "json") }

    private let directory: URL
    private let computeUnits: MLComputeUnits
    private var store: Supertonic3ModelStore?
    private var synthesizer: Supertonic3Synthesizer?

    public init(
        directory: URL,
        computeUnits: MLComputeUnits = .cpuAndNeuralEngine
    ) {
        self.directory = directory
        self.computeUnits = computeUnits
    }

    public var isAvailable: Bool { synthesizer != nil }

    private func initialize() async throws {
        if synthesizer != nil { return }

        let store = Supertonic3ModelStore(
            directory: directory, computeUnits: computeUnits)
        try await store.loadIfNeeded()
        let indexerURL = await store.unicodeIndexerURL()
        let processor = try Supertonic3UnicodeProcessor(unicodeIndexerURL: indexerURL)

        self.store = store
        self.synthesizer = Supertonic3Synthesizer(store: store, processor: processor)
    }

    // MARK: - Synthesis

    /// Synthesize a 44.1 kHz mono Float32 utterance.
    ///
    /// - Parameters:
    ///   - text: Source utterance. The text is NFKD-normalized and chunked
    ///     internally; pass the full passage rather than pre-chunking it.
    ///   - language: One of `Supertonic3Constants.availableLanguages` (31
    ///     ISO codes + `"na"` for numeric / language-agnostic input).
    ///   - style: Voice style loaded from a Supertonic preset JSON via
    ///     `Supertonic3VoiceStyle.load(from:)`.
    ///   - totalSteps: Denoising step count (default 8 — mirrors the
    ///     reference CLI). Lower trades quality for latency.
    ///   - speed: Speech-rate multiplier (default 1.05). Divides the
    ///     predicted duration vector.
    ///   - silenceDuration: Silence inserted between chunks when the text
    ///     is split into multiple chunks. Default 0.05 s — see
    ///     `Supertonic3Constants.defaultSilenceDuration`.
    public func synthesize(
        text: String,
        language: String,
        style: Supertonic3VoiceStyle,
        totalSteps: Int = Supertonic3Constants.defaultTotalSteps,
        speed: Float = Supertonic3Constants.defaultSpeed,
        silenceDuration: Float = Supertonic3Constants.defaultSilenceDuration
    ) async throws -> (samples: [Float], duration: Float) {
        try Task.checkCancellation()
        try await initialize()
        try Task.checkCancellation()
        guard let synthesizer = synthesizer else {
            throw Supertonic3Error.notInitialized
        }
        return try await synthesizer.synthesize(
            text: text, language: language, style: style,
            totalSteps: totalSteps, speed: speed,
            silenceDuration: silenceDuration)
    }

    public func cleanup() async {
        if let store = store { await store.unload() }
        store = nil
        synthesizer = nil
    }
}
