import CoreML
import Foundation

/// Adapted from 42futures/plapre-pico-coreml Swift CLI, revision 5e10176
/// (syvai/plapre-pico, CC BY 4.0). CPU-only, bounded generation, no CLI or Python.
/// Keep compiled temporary models in memory between utterances and reset KV state per line.
final class PlapreEngine {
    // MLModel may page weights in after initialization. Keep its temporary
    // directories alive for the lifetime of the engine, including failures.
    private final class Compilation {
        var urls: [URL] = []
        deinit {
            for url in urls { try? FileManager.default.removeItem(at: url) }
        }
    }
    private let compilation: Compilation
    private let lm, decoder, vocoder: MLModel
    private let tokenizer: PlapreText
    private let speakers: [String: [Float]]
    private let cosine, sine: [Float16]

    init(directory: URL) throws {
        func data(_ name: String) throws -> Data { try Data(contentsOf: directory.appendingPathComponent(name)) }
        func rope(_ name: String) throws -> [Float16] {
            let bytes = try data(name)
            guard bytes.starts(with: [0x93,78,85,77,80,89]), let newline = bytes.firstIndex(of: 10),
                  newline < 512, bytes.count - newline - 1 >= 512 * 64 * 2 else { throw NativeSpeech.Failure.unavailable }
            return Array(bytes.dropFirst(newline + 1).prefix(512 * 64 * 2)).withUnsafeBytes { raw in
                (0..<(512 * 64)).map {
                    Float16(bitPattern: UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: UInt16.self)))
                }
            }
        }
        let files = Compilation()
        compilation = files
        func load(_ name: String) throws -> MLModel {
            try Task.checkCancellation()
            let compiled = try MLModel.compileModel(at: directory.appendingPathComponent(name + ".mlpackage"))
            files.urls.append(compiled)
            let config = MLModelConfiguration()
            config.computeUnits = .cpuAndNeuralEngine
            do { return try MLModel(contentsOf: compiled, configuration: config) }
            catch {
                try Task.checkCancellation()
                config.computeUnits = .cpuOnly
            }
            return try MLModel(contentsOf: compiled, configuration: config)
        }
        tokenizer = try PlapreText(data("tokenizer.json"))
        speakers = try JSONDecoder().decode([String: [Float]].self, from: data("speakers.json"))
        cosine = try rope("rope_cos.npy")
        sine = try rope("rope_sin.npy")
        lm = try load("PlaprePico_int8")
        decoder = try load("KanadeDecoder")
        vocoder = try load("Vocoder")
    }

    private func sample(_ array: MLMultiArray) throws -> Int {
        guard array.count == 20_802, array.dataType == .float16 else { throw NativeSpeech.Failure.audio }
        var best = [(Float, Int)]()
        array.withUnsafeBufferPointer(ofType: Float16.self) { values in
            guard values.count >= 20_802 else { return }
            for i in 0..<20_802 {
                let score = Float(values[i])
                guard score.isFinite, best.count < 50 || score > best[49].0 else { continue }
                let pos = best.firstIndex(where: { $0.0 < score }) ?? best.count
                best.insert((score, i), at: pos)
                if best.count > 50 { best.removeLast() }
            }
        }
        guard let peak = best.first else { throw NativeSpeech.Failure.audio }
        let weights = best.map { exp(($0.0 - peak.0) / 0.8) }
        var draw = Float.random(in: 0..<weights.reduce(0, +))
        for (pair, weight) in zip(best, weights) {
            draw -= weight
            if draw < 0 { return pair.1 }
        }
        return peak.1
    }

    func render(_ text: String, speaker: String) throws -> [Float] {
        guard let vector = speakers[speaker], vector.count == 128 else { throw NativeSpeech.Failure.unavailable }
        let prompt = try tokenizer.encode(text)
        let state = lm.makeState()
        let token = try MLMultiArray(shape: [1,1], dataType: .int32)
        let causal = try MLMultiArray(shape: [1,1,1,512], dataType: .float16)
        let update = try MLMultiArray(shape: [1,1,512,1], dataType: .float16)
        let cos = try MLMultiArray(shape: [1,1,1,64], dataType: .float16)
        let sin = try MLMultiArray(shape: [1,1,1,64], dataType: .float16)
        let emb = try MLMultiArray(shape: [1,128], dataType: .float16)
        let isSpeaker = try MLMultiArray(shape: [1], dataType: .float16)
        for i in 0..<512 { causal[i] = -65504; update[i] = 0 }
        for i in vector.indices { emb[i] = NSNumber(value: vector[i]) }
        var tokens: [Int] = []
        var previous = 0
        var finished = false
        for pos in 0..<512 {
            try Task.checkCancellation()
            token[0] = NSNumber(value: pos < prompt.count ? prompt[pos] : previous)
            causal[pos] = 0
            if pos > 0 { update[pos-1] = 0 }
            update[pos] = 1
            isSpeaker[0] = NSNumber(value: pos == 0 ? 1 : 0)
            for i in 0..<64 {
                cos[i] = NSNumber(value: Float(cosine[pos*64+i]))
                sin[i] = NSNumber(value: Float(sine[pos*64+i]))
            }
            let step: [String: MLMultiArray] = ["input_ids":token,"causal_mask":causal,"update_mask":update,
                "speaker_embedding":emb,"cos":cos,"sin":sin,"is_speaker_step":isSpeaker]
            let input = try MLDictionaryFeatureProvider(dictionary: step.mapValues { MLFeatureValue(multiArray: $0) })
            let output = try lm.prediction(from: input, using: state)
            if pos + 1 < prompt.count { continue }
            guard let logits = output.featureValue(for: "logits")?.multiArrayValue else { throw NativeSpeech.Failure.audio }
            previous = try sample(logits)
            if previous == 0 { finished = true; break }
            if previous >= 8002 { tokens.append(previous - 8002) }
        }
        guard finished, !tokens.isEmpty else { throw NativeSpeech.Failure.audio }
        let voice = try MLMultiArray(shape: [1,128], dataType: .float32)
        for i in vector.indices { voice[i] = NSNumber(value: vector[i]) }
        var samples = [Float]()
        for start in stride(from: 0, to: tokens.count, by: 100) {
            try Task.checkCancellation()
            let codes = try MLMultiArray(shape: [100], dataType: .int32)
            for i in 0..<100 { codes[i] = NSNumber(value: tokens[min(start + i, tokens.count - 1)]) }
            let input = try MLDictionaryFeatureProvider(dictionary: [
                "token_indices": MLFeatureValue(multiArray: codes), "speaker_embedding": MLFeatureValue(multiArray: voice)])
            let decoded = try decoder.prediction(from: input)
            guard let mel = decoded.featureValue(for: "mel") else { throw NativeSpeech.Failure.audio }
            let wave = try vocoder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["mel":mel]))
            guard let block = wave.featureValue(for: "waveform")?.multiArrayValue,
                  block.dataType == .float32, block.count >= 100 else { throw NativeSpeech.Failure.audio }
            let take = min(100, tokens.count - start) * (block.count / 100)
            block.withUnsafeBufferPointer(ofType: Float.self) { samples.append(contentsOf: $0.prefix(take)) }
        }
        return samples
    }
}
