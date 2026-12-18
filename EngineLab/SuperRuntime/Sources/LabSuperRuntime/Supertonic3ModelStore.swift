// Adapted from FluidAudio e2ea498 (Apache-2.0) by FadedAI. Read only the selected local int6 models. Remove hub downloads, logging and unused variants.
@preconcurrency import CoreML
import Foundation

public actor Supertonic3ModelStore {

    private let computeUnits: MLComputeUnits
    private var textEncoderModel: MLModel?
    private var durationPredictorModel: MLModel?
    private var vocoderModel: MLModel?

    /// Lazily-loaded fixed-length VectorEstimators keyed by latent bucket length
    /// (used only in `.aneBucketed` mode).
    private var bucketModels: [Int: MLModel] = [:]

    private(set) var config: Supertonic3Config = .defaults

    private let repoDir: URL

    init(directory: URL, computeUnits: MLComputeUnits) {
        self.repoDir = directory
        self.computeUnits = computeUnits
    }

    func unicodeIndexerURL() -> URL {
        repoDir.appendingPathComponent("unicode_indexer.json")
    }

    func loadIfNeeded() async throws {
        if textEncoderModel != nil { return }

        let data = try Data(contentsOf: repoDir.appendingPathComponent("tts.json"))
        let settings = try JSONDecoder().decode(Supertonic3Config.self, from: data)
        guard settings.ae.sampleRate == Supertonic3Constants.sampleRate,
              settings.ae.baseChunkSize == Supertonic3Constants.baseChunkSize,
              settings.ttl.chunkCompressFactor == Supertonic3Constants.chunkCompressFactor,
              settings.ttl.latentDim == Supertonic3Constants.latentDim else {
            throw Supertonic3Error.configLoadFailed("Unexpected Supertonic 3 dimensions")
        }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = computeUnits

        textEncoderModel = try loadModel(
            repoDir: repoDir,
            fileName: "TextEncoder_v2.mlmodelc", config: cfg)
        durationPredictorModel = try loadModel(
            repoDir: repoDir,
            fileName: "DurationPredictor_v2.mlmodelc", config: cfg)
        vocoderModel = try loadModel(
            repoDir: repoDir,
            fileName: "Vocoder.mlmodelc", config: cfg)

    }

    // MARK: - Accessors

    public func textEncoder() throws -> MLModel { try unwrap(textEncoderModel, name: "text_encoder") }
    public func durationPredictor() throws -> MLModel {
        try unwrap(durationPredictorModel, name: "duration_predictor")
    }
    /// Resolve the VectorEstimator for a chunk of `latentLength` TTL slots.
    ///
    /// Returns the model plus the latent length the caller must feed it: in
    /// dynamic modes that equals `latentLength` (no padding); in bucketed mode
    /// it is the smallest published bucket ≥ `latentLength`, and the caller pads
    /// the latent/mask up to that length. Bucket models are loaded lazily and
    /// cached.
    public func vectorEstimator(forLatentLength latentLength: Int) throws -> (model: MLModel, paddedLength: Int) {
        guard let bucket = [128, 256, 512].first(where: { $0 >= latentLength })
        else {
            throw Supertonic3Error.inferenceFailed(
                stage: "vector_estimator",
                underlying:
                    "latent length \(latentLength) exceeds largest ANE bucket "
                    + "512")
        }
        if let cached = bucketModels[bucket] { return (cached, bucket) }

        let veCfg = MLModelConfiguration()
        veCfg.computeUnits = computeUnits
        let model = try loadModel(
            repoDir: repoDir,
            fileName: "VectorEstimatorVariants/VectorEstimator_v2_L\(bucket)_int6.mlmodelc",
            config: veCfg)
        bucketModels[bucket] = model
        return (model, bucket)
    }
    public func vocoder() throws -> MLModel { try unwrap(vocoderModel, name: "vocoder") }

    public func unload() {
        textEncoderModel = nil
        durationPredictorModel = nil
        bucketModels.removeAll()
        vocoderModel = nil
    }

    // MARK: - Helpers

    private func unwrap(_ model: MLModel?, name: String) throws -> MLModel {
        guard let model else { throw Supertonic3Error.notInitialized }
        return model
    }

    private func loadModel(
        repoDir: URL, fileName: String, config: MLModelConfiguration
    ) throws -> MLModel {
        try Task.checkCancellation()
        let modelURL = repoDir.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw Supertonic3Error.modelFileNotFound(fileName)
        }
        do {
            let model = try MLModel(contentsOf: modelURL, configuration: config)
            return model
        } catch {
            throw Supertonic3Error.corruptedModel(fileName, underlying: "\(error)")
        }
    }
}
