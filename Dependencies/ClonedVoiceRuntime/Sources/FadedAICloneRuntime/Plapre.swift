// Adapted for local iOS inference from 42futures/plapre-pico-coreml swift-cli
// https://huggingface.co/42futures/plapre-pico-coreml/tree/5e10176a9edce39b150c659e3f73da1c2d819d74
// syvai Plapre Pico, 42futures. CC BY 4.0 https://creativecommons.org/licenses/by/4.0/
// Replaced command line, model storage, input limits, cancellation and WAV output.
import Foundation
import CoreML
import Tokenizers
import CryptoKit

public enum PicoSpeech {
    public static let assets: [(String,Int,String)] = [
        ("KanadeDecoder.mlpackage/Data/com.apple.CoreML/model.mlmodel", 199364, "ee0b31302fb2709b2ad5cde88ed77e8dde6170f4b711a03835b1ee1b17fb60d1"),
        ("KanadeDecoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 364989440, "62bc709a567546e34ab6ca1bb10ff5ed1ad3aabc70a46b06fd0e690fc8b4847b"),
        ("KanadeDecoder.mlpackage/Manifest.json", 617, "a7ca92a31786231a39ab39f39e16d12d06481957"),
        ("PlaprePico.mlpackage/Data/com.apple.CoreML/model.mlmodel", 956591, "eb9711d00982520e62e667a7f524df950ca1d1080991bdd9cba6d2327b891511"),
        ("PlaprePico.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 236583492, "c1dd3d9d15681944a818427977e95f785d0f07e59e30100015e1cb3b7d59a689"),
        ("PlaprePico.mlpackage/Manifest.json", 617, "c78e07552932f45ecf7e129fe6c76dda54c8434e"),
        ("Vocoder.mlpackage/Data/com.apple.CoreML/model.mlmodel", 1298631, "982ea75647bdbbcec542f1b19b739ac2620e115e75a27a05e5c6eb9794422c41"),
        ("Vocoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 85215120, "2f1b0ee1106eb66c74b00639159b27c910123caa778ffb2b7b4ece2eb88a180c"),
        ("Vocoder.mlpackage/Manifest.json", 617, "adc53ad73f2ad32bd0560e28d2d96c07d79d986a"),
        ("rope_cos.npy", 65664, "ec4e0e0d915f53c7b1e11a86e98c84a1cf1590c003a3d252ea85aef969902695"),
        ("rope_sin.npy", 65664, "caa4ecff352b8d9143fb02969390eed82a45eba8caa873dbe373f3798b6ae7ac"),
        ("speakers.json", 13422, "6dc06af6feeb96e613219d2d1ad8e0c9976375ab"),
        ("tokenizer.json", 2962493, "f43dfa611e42bb1cc1503267776080b7940dda2c"),
        ("tokenizer_config.json", 257926, "0a42be69f693417400e55d32428a99fa153fe0f9"),
    ]
    public static let base = URL.applicationSupportDirectory.appendingPathComponent("VoicePlaprePico",isDirectory:true)
    public static func verify(_ url: URL, size:Int, hash:String) throws {
        let data = try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count == size else { throw URLError(.cannotDecodeContentData) }
        let bytes: [UInt8]
        if hash.count == 64 { bytes = Array(SHA256.hash(data:data)) }
        else { bytes = Array(Insecure.SHA1.hash(data:Data("blob \(size)\0".utf8) + data)) }
        guard bytes.map({String(format:"%02x",$0)}).joined() == hash else { throw URLError(.cannotDecodeContentData) }
    }
    public static func install(progress:@escaping @Sendable (Double)->Void) async throws {
        let total = assets.reduce(0) { $0 + $1.1 }
        var done = 0
        for (path,size,hash) in assets {
            try Task.checkCancellation()
            let file = base.appendingPathComponent(path)
            if (try? verify(file,size:size,hash:hash)) == nil {
                let origin = "https://huggingface.co/42futures/plapre-pico-coreml/resolve/5e10176a9edce39b150c659e3f73da1c2d819d74/"
                guard let url = URL(string:origin+path) else { throw URLError(.badURL) }
                let (temp,response) = try await URLSession.shared.download(from:url)
                defer { try? FileManager.default.removeItem(at:temp) }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                try verify(temp,size:size,hash:hash)
                try Task.checkCancellation()
                try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
                if FileManager.default.fileExists(atPath:file.path) { try FileManager.default.removeItem(at:file) }
                try FileManager.default.moveItem(at:temp,to:file)
            }
            done += size
            progress(Double(done)/Double(total))
        }
    }

    public static func samples(text:String,speaker:String) async throws -> [Float] {
        let int8 = false
        guard ["tor","ida","liv","ask","kaj"].contains(speaker) else { throw URLError(.badURL) }
        for (path,size,hash) in assets {
            try Task.checkCancellation()
            try verify(base.appendingPathComponent(path),size:size,hash:hash)
        }
        let speakerEmb = try loadSpeaker(speaker)

        let tokenizer = try await measureAsync("Tokenizer load") {
            try await AutoTokenizer.from(modelFolder: PlapreConfig.repoRoot)
        }
        let textTokens = tokenizer.encode(text: text, addSpecialTokens: false).map { Int32($0) }

        // Build input sequence: [EOS, text_marker, tokens..., audio_marker]
        var inputSeq: [Int32] =
            [PlapreConfig.eosToken, PlapreConfig.textMarkerToken] + textTokens + [
                PlapreConfig.audioMarkerToken
            ]
        let inputLen = inputSeq.count
        guard inputLen < 480, speakerEmb.count == 128 else { throw URLError(.dataLengthExceedsMaximum) }

        while inputSeq.count < PlapreConfig.prefillSequenceLength {
            inputSeq.append(PlapreConfig.eosToken)
        }

        // Load RoPE tables

        let ropeCosF32 = try loadRopeTable("rope_cos.npy")
        let ropeSinF32 = try loadRopeTable("rope_sin.npy")
        guard ropeCosF32.count >= 512*64, ropeSinF32.count >= 512*64 else { throw URLError(.cannotDecodeContentData) }
        let ropeCos16: [Float16] = ropeCosF32.map { Float16($0) }
        let ropeSin16: [Float16] = ropeSinF32.map { Float16($0) }

        // Compile models

        let decodeModel = try measure("Compile PlaprePico") {
            try compileModel(
                at: PlapreConfig.modelURL(for: "PlaprePico", useInt8: int8))
        }
        let kanadeModel = try measure("Compile KanadeDecoder") {
            try compileModel(
                at: PlapreConfig.modelURL(for: "KanadeDecoder", useInt8: false))
        }
        let vocoderModel = try measure("Compile Vocoder") {
            try compileModel(
                at: PlapreConfig.modelURL(for: "Vocoder", useInt8: false))
        }

        // Pre-allocate MLMultiArrays (performance-critical: single allocation, reused for all steps)
        let pInputIds = try MLMultiArray(shape: [1, 1], dataType: .int32)
        let pCausalMask = try MLMultiArray(
            shape: [1, 1, 1, NSNumber(value: PlapreConfig.maxContextLength)], dataType: .float16)
        let pCos = try MLMultiArray(
            shape: [1, 1, 1, NSNumber(value: PlapreConfig.headDimension)], dataType: .float16)
        let pSin = try MLMultiArray(
            shape: [1, 1, 1, NSNumber(value: PlapreConfig.headDimension)], dataType: .float16)
        let pUpdateMask = try MLMultiArray(
            shape: [1, 1, NSNumber(value: PlapreConfig.maxContextLength), 1], dataType: .float16)
        let pSpeakerEmb = try makeFloat16Array(
            speakerEmb, shape: [1, PlapreConfig.speakerEmbeddingDimension])
        let pIsSpeaker = try MLMultiArray(shape: [1], dataType: .float16)

        // Initialize causal mask to all -inf
        pCausalMask.withUnsafeMutableBufferPointer(ofType: Float16.self) { ptr, _ in
            for i in 0..<PlapreConfig.maxContextLength { ptr[i] = Float16(-65504.0) }
        }

        let inputProvider = DecodeInputProvider([
            "input_ids": pInputIds,
            "causal_mask": pCausalMask,
            "cos": pCos,
            "sin": pSin,
            "update_mask": pUpdateMask,
            "speaker_embedding": pSpeakerEmb,
            "is_speaker_step": pIsSpeaker,
        ])

        // State for stateful model
        var state = decodeModel.makeState()
        var lastLogits = [Float16](repeating: 0, count: PlapreConfig.vocabSize)

        func runDecodeStep(token: Int32, pos: Int, isSpeaker: Bool = false) throws {
            try Task.checkCancellation()
            pInputIds.withUnsafeMutableBufferPointer(ofType: Int32.self) { ptr, _ in ptr[0] = token
            }
            pCausalMask.withUnsafeMutableBufferPointer(ofType: Float16.self) { ptr, _ in
                ptr[pos] = Float16(0.0)
            }

            let ropeOffset = pos * PlapreConfig.headDimension
            pCos.withUnsafeMutableBufferPointer(ofType: Float16.self) { ptr, _ in
                for i in 0..<PlapreConfig.headDimension { ptr[i] = ropeCos16[ropeOffset + i] }
            }
            pSin.withUnsafeMutableBufferPointer(ofType: Float16.self) { ptr, _ in
                for i in 0..<PlapreConfig.headDimension { ptr[i] = ropeSin16[ropeOffset + i] }
            }
            pUpdateMask.withUnsafeMutableBufferPointer(ofType: Float16.self) { ptr, _ in
                if pos > 0 { ptr[pos - 1] = Float16(0.0) }
                ptr[pos] = Float16(1.0)
            }
            pIsSpeaker.withUnsafeMutableBufferPointer(ofType: Float16.self) { ptr, _ in
                ptr[0] = isSpeaker ? Float16(1.0) : Float16(0.0)
            }

            let output = try decodeModel.prediction(from: inputProvider, using: state)
            guard let arr = output.featureValue(for:"logits")?.multiArrayValue, arr.count >= PlapreConfig.vocabSize else { throw URLError(.cannotDecodeContentData) }
            arr.withUnsafeBufferPointer(ofType: Float16.self) { ptr in
                for i in 0..<PlapreConfig.vocabSize { lastLogits[i] = ptr[i] }
            }
        }

        // === Prefill ===

        let inputTokens = Array(inputSeq.prefix(inputLen))

        state = decodeModel.makeState()
        pCausalMask.withUnsafeMutableBufferPointer(ofType: Float16.self) { ptr, _ in
            for i in 0..<PlapreConfig.maxContextLength { ptr[i] = Float16(-65504.0) }
        }
        pUpdateMask.withUnsafeMutableBufferPointer(ofType: Float16.self) { ptr, _ in
            for i in 0..<PlapreConfig.maxContextLength { ptr[i] = Float16(0.0) }
        }
        try runDecodeStep(token: inputTokens[0], pos: 0, isSpeaker: true)

        for i in 1..<inputTokens.count {
            try runDecodeStep(token: inputTokens[i], pos: i, isSpeaker: false)
        }

        let firstToken = sampleFromLogits(
            lastLogits, temperature: PlapreConfig.defaultTemperature, topK: PlapreConfig.defaultTopK
        )

        // === Autoregressive decode ===

        var generatedTokens: [Int32] = [firstToken]
        let maxTokens = min(
            PlapreConfig.maxGenerationTokens, PlapreConfig.maxContextLength - inputLen - 1)

        var nextToken = firstToken
        var consecutiveNonAudio = 0

        for step in 1..<maxTokens {
            let pos = inputLen + step - 1
            try runDecodeStep(token: nextToken, pos: pos)
            nextToken = sampleFromLogits(
                lastLogits, temperature: PlapreConfig.defaultTemperature,
                topK: PlapreConfig.defaultTopK)
            generatedTokens.append(nextToken)

            if nextToken == PlapreConfig.eosToken {

                break
            }

            if nextToken >= PlapreConfig.audioTokenOffset && nextToken <= PlapreConfig.audioTokenMax
            {
                consecutiveNonAudio = 0
            } else {
                consecutiveNonAudio += 1
                if consecutiveNonAudio >= PlapreConfig.nonAudioStopThreshold {
                    break
                }
            }

        }

        // === Audio synthesis ===
        let audioTokens = generatedTokens.filter {
            $0 >= PlapreConfig.audioTokenOffset && $0 <= PlapreConfig.audioTokenMax
        }

        guard !audioTokens.isEmpty else {
            throw URLError(.cannotDecodeContentData)
        }

        // === Kanade + Vocoder in chunks ===
        let numChunks =
            (audioTokens.count + PlapreConfig.kanadeChunkSize - 1) / PlapreConfig.kanadeChunkSize

        var waveform: [Float] = []

        for chunkIdx in 0..<numChunks {
            try Task.checkCancellation()
            let start = chunkIdx * PlapreConfig.kanadeChunkSize
            let end = min(start + PlapreConfig.kanadeChunkSize, audioTokens.count)
            let chunkTokens = Array(audioTokens[start..<end])

            var kanadeIndices = chunkTokens.map { $0 - Int32(PlapreConfig.audioTokenOffset) }
            let actualCount = kanadeIndices.count
            while kanadeIndices.count < PlapreConfig.kanadeChunkSize {
                kanadeIndices.append(kanadeIndices.last ?? 0)
            }

            // Kanade: tokens → mel
            let kanadeInput: [String: MLFeatureValue] = [
                "token_indices": .init(
                    multiArray: try makeInt32Array(kanadeIndices, shape: [PlapreConfig.kanadeChunkSize])
                ),
                "speaker_embedding": .init(
                    multiArray: try makeFloat32Array(
                        speakerEmb, shape: [1, PlapreConfig.speakerEmbeddingDimension])),
            ]
            let kanadeProvider = try MLDictionaryFeatureProvider(dictionary: kanadeInput)
            let kanadeOutput = try await kanadeModel.prediction(from: kanadeProvider)
            guard let mel = kanadeOutput.featureValue(for:"mel")?.multiArrayValue else { throw URLError(.cannotDecodeContentData) }

            // Vocoder: mel → waveform
            let vocoderInput: [String: MLFeatureValue] = [
                "mel": .init(multiArray: mel)
            ]
            let vocoderProvider = try MLDictionaryFeatureProvider(dictionary: vocoderInput)
            let vocoderOutput = try await vocoderModel.prediction(from: vocoderProvider)
            guard let wave = vocoderOutput.featureValue(for:"waveform")?.multiArrayValue else { throw URLError(.cannotDecodeContentData) }
            let chunkWaveform = readFloat32Array(wave)

            let samplesPerToken = chunkWaveform.count / PlapreConfig.kanadeChunkSize
            let usableSamples = actualCount * samplesPerToken
            waveform.append(contentsOf: chunkWaveform.prefix(usableSamples))
        }
        return waveform
    }
}

/// Configuration constants for the Plapre Pico TTS pipeline.
/// These values are fixed by the model architecture and must match the converted CoreML models.
enum PlapreConfig {
    // MARK: - Audio Parameters
    static let sampleRate = 24_000
    static let audioTokensPerSecond = 25

    // MARK: - Model Architecture
    static let vocabSize = 20_802
    static let maxContextLength = 512
    static let prefillSequenceLength = 512
    static let hiddenDimension = 576
    static let headDimension = 64
    static let numKVHeads = 3
    static let speakerEmbeddingDimension = 128

    // MARK: - Token Ranges
    static let eosToken: Int32 = 0
    static let textMarkerToken: Int32 = 8_000
    static let audioMarkerToken: Int32 = 8_001
    static let audioTokenOffset = 8_002
    static let audioTokenMax = 20_801

    // MARK: - Inference Parameters
    static let defaultTemperature: Float = 0.8
    static let defaultTopK = 50
    static let maxGenerationTokens = 500
    static let nonAudioStopThreshold = 10

    // MARK: - Vocoder Parameters
    static let kanadeChunkSize = 100  // 4 seconds at 25 tok/s

    static var repoRoot: URL { PicoSpeech.base }
    static func modelURL(for name: String, useInt8: Bool) -> URL {
        if name == "PlaprePico" && useInt8 {
            return repoRoot.appendingPathComponent("PlaprePico_int8.mlpackage")
        }
        return repoRoot.appendingPathComponent("\(name).mlpackage")
    }
}

/// Compiles a CoreML model and configures it for CPU-only execution.
func compileModel(at url: URL) throws -> MLModel {

    guard FileManager.default.fileExists(atPath: url.path) else {
        throw CoreMLError.modelNotFound(url.path)
    }

    let compiled = try MLModel.compileModel(at: url)
    defer { try? FileManager.default.removeItem(at:compiled) }
    let config = MLModelConfiguration()
    config.computeUnits = .cpuOnly
    return try MLModel(contentsOf: compiled, configuration: config)
}

/// Creates an MLMultiArray with Float16 data from Float values.
func makeFloat16Array(_ values: [Float], shape: [Int]) throws -> MLMultiArray {
    let arr = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: .float16)
    let count = values.count
    arr.withUnsafeMutableBufferPointer(ofType: Float16.self) { ptr, _ in
        for i in 0..<count {
            ptr[i] = Float16(values[i])
        }
    }
    return arr
}

/// Creates an MLMultiArray with Float32 data.
func makeFloat32Array(_ values: [Float], shape: [Int]) throws -> MLMultiArray {
    let arr = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: .float32)
    arr.withUnsafeMutableBufferPointer(ofType: Float.self) { dst, _ in
        for i in 0..<values.count {
            dst[i] = values[i]
        }
    }
    return arr
}

/// Creates an MLMultiArray with Int32 data.
func makeInt32Array(_ values: [Int32], shape: [Int]) throws -> MLMultiArray {
    let arr = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: .int32)
    arr.withUnsafeMutableBufferPointer(ofType: Int32.self) { dst, _ in
        for i in 0..<values.count {
            dst[i] = values[i]
        }
    }
    return arr
}

/// Reads Float32 values from an MLMultiArray.
func readFloat32Array(_ array: MLMultiArray) -> [Float] {
    let count = array.count
    var result = [Float](repeating: 0, count: count)
    array.withUnsafeBufferPointer(ofType: Float.self) { ptr in
        for i in 0..<count {
            result[i] = ptr[i]
        }
    }
    return result
}

enum CoreMLError: LocalizedError {
    case modelNotFound(String)

    var errorDescription: String? {
        switch self {
        case .modelNotFound(let path):
            return "Model not found: \(path)"
        }
    }
}

// MARK: - Decode Input Provider

/// Custom MLFeatureProvider that returns fresh MLFeatureValue on each access.
/// Critical for performance: prevents CoreML from caching stale array data.
class DecodeInputProvider: MLFeatureProvider {
    let featureNames: Set<String> = [
        "input_ids", "causal_mask", "cos", "sin",
        "update_mask", "speaker_embedding", "is_speaker_step"
    ]
    let arrays: [String: MLMultiArray]

    init(_ arrays: [String: MLMultiArray]) { self.arrays = arrays }

    func featureValue(for name: String) -> MLFeatureValue? {
        guard let arr = arrays[name] else { return nil }
        return MLFeatureValue(multiArray: arr)
    }
}

// MARK: - Sampling

/// Samples a token from logits using top-K filtering and temperature scaling.
/// Performance-critical: operates directly on Float16 buffer to avoid NSNumber overhead.
func sampleFromLogits(_ logits: [Float16], temperature: Float = PlapreConfig.defaultTemperature, topK: Int = PlapreConfig.defaultTopK) -> Int32 {
    return logits.withUnsafeBufferPointer { ptr -> Int32 in
        var topIndices = [Int](repeating: 0, count: topK)
        var topValues = [Float16](repeating: Float16(-65504.0), count: topK)
        var minIdx = 0

        for i in 0..<PlapreConfig.vocabSize {
            if ptr[i] > topValues[minIdx] {
                topValues[minIdx] = ptr[i]
                topIndices[minIdx] = i
                minIdx = 0
                for j in 1..<topK {
                    if topValues[j] < topValues[minIdx] { minIdx = j }
                }
            }
        }

        if temperature <= 0 {
            var bestIdx = 0
            for j in 1..<topK {
                if topValues[j] > topValues[bestIdx] { bestIdx = j }
            }
            return Int32(topIndices[bestIdx])
        }

        var logits32 = [Float](repeating: 0, count: topK)
        for j in 0..<topK { logits32[j] = Float(topValues[j]) / temperature }

        let maxVal = logits32.max() ?? 0
        var exps = logits32.map { exp($0 - maxVal) }
        let sum = exps.reduce(0, +)
        for j in 0..<topK { exps[j] /= sum }

        let r = Float.random(in: 0..<1)
        var cumsum: Float = 0
        for j in 0..<topK {
            cumsum += exps[j]
            if cumsum >= r { return Int32(topIndices[j]) }
        }
        return Int32(topIndices[topK - 1])
    }
}

// MARK: - Timing

func formatTime(_ seconds: Double) -> String {
    if seconds < 0.001 { return String(format: "%.2fµs", seconds * 1_000_000) }
    if seconds < 1.0 { return String(format: "%.1fms", seconds * 1000) }
    return String(format: "%.2fs", seconds)
}

func measure<T>(_ label: String, _ block: () throws -> T) rethrows -> T {
    let start = CFAbsoluteTimeGetCurrent()
    let result = try block()
    let elapsed = CFAbsoluteTimeGetCurrent() - start
    return result
}

func measureAsync<T>(_ label: String, _ block: () async throws -> T) async rethrows -> T {
    let start = CFAbsoluteTimeGetCurrent()
    let result = try await block()
    let elapsed = CFAbsoluteTimeGetCurrent() - start
    return result
}

/// Loads a precomputed RoPE table from an .npy file.
/// Parses the numpy float16 binary format and returns Float32 values.
func loadRopeTable(_ name: String) throws -> [Float] {
    let url = PlapreConfig.repoRoot.appendingPathComponent(name)

    guard FileManager.default.fileExists(atPath: url.path) else {
        throw DataLoadingError.fileNotFound(url.path)
    }

    let data = try Data(contentsOf: url)

    // Find header end (newline after header)
    var headerEnd = 0
    for i in 0..<data.count {
        if data[i] == 0x0A {
            if i > 5 {
                headerEnd = i + 1
                let remaining = data.count - headerEnd
                if remaining % 2 == 0 {  // float16 = 2 bytes
                    break
                }
            }
        }
    }

    let rawData = data.subdata(in: headerEnd..<data.count)
    let count = rawData.count / 2
    var result = [Float](repeating: 0, count: count)

    rawData.withUnsafeBytes { ptr in
        let f16 = ptr.bindMemory(to: Float16.self)
        for i in 0..<count {
            result[i] = Float(f16[i])
        }
    }

    return result
}

/// Loads a speaker embedding from speakers.json.
func loadSpeaker(_ name: String) throws -> [Float] {
    let url = PlapreConfig.repoRoot.appendingPathComponent("speakers.json")

    guard FileManager.default.fileExists(atPath: url.path) else {
        throw DataLoadingError.fileNotFound(url.path)
    }

    let data = try Data(contentsOf: url)
    let json = try JSONSerialization.jsonObject(with: data) as? [String: [Double]]

    guard let speakers = json else {
        throw DataLoadingError.invalidFormat("speakers.json")
    }

    guard let embedding = speakers[name] else {
        throw DataLoadingError.speakerNotFound(name, speakers.keys.sorted())
    }

    return embedding.map { Float($0) }
}

enum DataLoadingError: LocalizedError {
    case fileNotFound(String)
    case invalidFormat(String)
    case speakerNotFound(String, [String])

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "File not found: \(path)"
        case .invalidFormat(let file):
            return "Invalid format in: \(file)"
        case .speakerNotFound(let name, let available):
            return "Speaker '\(name)' not found. Available: \(available.joined(separator: ", "))"
        }
    }
}
