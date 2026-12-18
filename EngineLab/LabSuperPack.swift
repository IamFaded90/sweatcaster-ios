import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

// Based on FadedAI's VoicePack.swift and NativeSpeech.swift. This target only
// accepts the pinned Core ML graph and never downloads anything to speak.
struct LabSuperPack: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let name, hash: String
        let size: Int

        func checkSize(_ url: URL) throws {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, size > 0, info.fileSize == size else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }

        #if canImport(CryptoKit)
        func verify(_ url: URL) throws {
            try checkSize(url)
            // Hub uses Git blob IDs for small text files and LFS SHA-256 for weights.
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            var large = SHA256()
            var small = Insecure.SHA1()
            small.update(data: Data("blob \(size)\0".utf8))
            while let block = try file.read(upToCount: 1024 * 1024), !block.isEmpty {
                try Task.checkCancellation()
                if hash.count == 64 { large.update(data: block) } else { small.update(data: block) }
            }
            let digest = hash.count == 64 ? Array(large.finalize()) : Array(small.finalize())
            guard digest.map({ String(format: "%02x", $0) }).joined() == hash else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        #endif
    }

    static let version = "2b5b939dfa1bca362c5212dcafeb8aadde90b1bc"
    static let voiceIDs = ["F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5"]
    let repository, revision, prefix: String
    let files: [Asset]
    let voices: [String]
    var bytes: Int { files.reduce(0) { $0 + $1.size } }

    static func decode(_ data: Data) throws -> Self {
        let pack = try JSONDecoder().decode(Self.self, from: data)
        let models = ["TextEncoder_v2", "DurationPredictor_v2", "Vocoder"]
            + [128, 256, 512].map { "VectorEstimatorVariants/VectorEstimator_v2_L\($0)_int6" }
        let parts = ["analytics/coremldata.bin", "coremldata.bin", "model.mil", "weights/weight.bin"]
        var names = Set(["LICENSE", "tts.json", "unicode_indexer.json"])
        for model in models {
            for part in parts { names.insert("\(model).mlmodelc/\(part)") }
        }
        for voice in voiceIDs { names.insert("voice_styles/\(voice).json") }
        guard pack.repository == "FluidInference/supertonic-3-coreml",
              pack.revision == version, pack.prefix.isEmpty, pack.voices == voiceIDs,
              pack.files.count == names.count, Set(pack.files.map(\.name)) == names,
              pack.files.allSatisfy({ (1...100_000_000).contains($0.size)
                  && [40, 64].contains($0.hash.utf8.count)
                  && $0.hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
              }), pack.bytes == 219_480_008 else { throw CocoaError(.fileReadCorruptFile) }
        return pack
    }

    static func language(_ locale: String) throws -> String {
        switch locale {
        case "da-DK": return "da"
        case "en-US": return "en"
        default: throw CocoaError(.featureUnsupported)
        }
    }

    func styleURL(in folder: URL, id: String) throws -> URL {
        guard voices.contains(id) else { throw CocoaError(.fileReadNoSuchFile) }
        return folder.appendingPathComponent("voice_styles/\(id).json")
    }

    func installed(in folder: URL) -> Bool {
        guard let marker = try? Data(contentsOf: folder.appendingPathComponent("verified")),
              marker == Data(revision.utf8) else { return false }
        return files.allSatisfy { (try? $0.checkSize(folder.appendingPathComponent($0.name))) != nil }
    }

    #if canImport(CryptoKit)
    func download(in folder: URL, progress: @Sendable (Double) async -> Void) async throws {
        guard let base = URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/") else {
            throw URLError(.badURL)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var directory = folder
        var policy = URLResourceValues()
        policy.isExcludedFromBackup = true
        try directory.setResourceValues(policy)
        let marker = folder.appendingPathComponent("verified")
        if fm.fileExists(atPath: marker.path) { try fm.removeItem(at: marker) }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var done = 0
        let total = bytes
        for item in files {
            try Task.checkCancellation()
            let file = folder.appendingPathComponent(item.name)
            // Resuming only retains complete files after rechecking their hashes.
            if (try? item.verify(file)) == nil {
                try Task.checkCancellation()
                let (temp, response) = try await session.download(from: base.appendingPathComponent(item.name))
                defer { try? fm.removeItem(at: temp) }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      response.url?.scheme == "https" else { throw URLError(.badServerResponse) }
                try item.verify(temp)
                try Task.checkCancellation()
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
                try fm.moveItem(at: temp, to: file)
            }
            done += item.size
            await progress(Double(done) / Double(total))
        }
        try Task.checkCancellation()
        try Data(revision.utf8).write(to: marker, options: .atomic)
    }
    #endif

    static func wav(_ samples: [Float]) throws -> Data {
        let rate = 44_100
        guard !samples.isEmpty, samples.count <= rate * 120, samples.allSatisfy(\.isFinite),
              samples.contains(where: { abs($0) >= 1 / 32767 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let byteCount = samples.count * 2
        var data = Data()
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
