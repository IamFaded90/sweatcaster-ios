import Foundation

@main struct LabSuperChecks {
    static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first
            ?? "EngineLab/SuperRuntime/Sources/LabSuperRuntime/SupertonicPack.json")
        let data = try Data(contentsOf: url)
        let pack = try LabSuperPack.decode(data)
        precondition(pack.bytes == 219_480_008 && pack.files.count == 37)
        precondition(pack.voices.count == 10 && Set(pack.voices).count == 10)
        for (locale, expected) in [("da-DK", "da"), ("en-US", "en")] {
            let code = try LabSuperPack.language(locale)
            precondition(code == expected)
        }
        precondition((try? LabSuperPack.language("en-GB")) == nil)
        let original = String(decoding: data, as: UTF8.self)
        for (old, bad) in [
            (LabSuperPack.version, "main"),
            (pack.repository, "other/repo"),
            ("tts.json", "../tts.json"),
            ("tts.json", "LICENSE"),
            ("voice_styles/M1.json", "voice_styles/M8.json"),
            (pack.files[0].hash, "bad"),
            (String(pack.files[0].size), "0")
        ] {
            let tampered = Data(original.replacingOccurrences(of: old, with: bad).utf8)
            precondition((try? LabSuperPack.decode(tampered)) == nil)
        }

        // Tiny local stand-ins test marker and file checks without downloading any weights.
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("lab-super-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        precondition((try? pack.styleURL(in: folder, id: "../F1")) == nil)
        for id in pack.voices {
            let file = try pack.styleURL(in: folder, id: id)
            precondition(file.lastPathComponent == "\(id).json")
        }
        let asset = LabSuperPack.Asset(name: "voice", hash: "test", size: 2)
        let sample = LabSuperPack(repository: pack.repository, revision: pack.revision, prefix: "",
                                  files: [asset], voices: [])
        let path = folder.appendingPathComponent("voice")
        let marker = folder.appendingPathComponent("verified")
        try Data([1, 2]).write(to: path)
        precondition(!sample.installed(in: folder))
        try Data("old".utf8).write(to: marker)
        precondition(!sample.installed(in: folder))
        try Data(pack.revision.utf8).write(to: marker)
        precondition(sample.installed(in: folder))
        try Data([1]).write(to: path)
        precondition(!sample.installed(in: folder))
        try fm.removeItem(at: path)
        precondition(!sample.installed(in: folder))
        let short = folder.appendingPathComponent("two-bytes")
        try Data([1, 2]).write(to: short)
        try fm.createSymbolicLink(at: path, withDestinationURL: short)
        precondition(!sample.installed(in: folder))

        for invalid: [Float] in [[], [0], [.nan], [.infinity], [-.infinity], [0, .nan, 1]] {
            precondition((try? LabSuperPack.wav(invalid)) == nil)
        }
        let audio = try LabSuperPack.wav([-3, 0, 3])
        precondition(audio.count == 50 && audio.prefix(4) == Data("RIFF".utf8))
        precondition(audio[8..<12] == Data("WAVE".utf8))
        precondition(audio[24..<28] == Data([0x44, 0xac, 0, 0]))
        precondition(audio[40..<44] == Data([6, 0, 0, 0]))
        precondition(audio.suffix(6) == Data([1, 128, 0, 0, 255, 127]))
        #if LAB_SUPER_CORE
        let words = [
            String(repeating: "Å", count: 210),
            String(repeating: "ø", count: 221),
            String(repeating: "@", count: 69),
            "Hej! Hvornår er vejret bedst i Aalborg? Det er et spørgsmål om æbler, pærer og øl.",
            "Hello! I am speaking English now."
        ]
        let indexURL = folder.appendingPathComponent("indexer.json")
        try JSONEncoder().encode(Array(0...1024)).write(to: indexURL)
        let processor = try Supertonic3UnicodeProcessor(unicodeIndexerURL: indexURL)
        for (i, input) in words.enumerated() {
            let lang = i == words.count - 1 ? "en" : "da"
            let chunks = try Supertonic3TextChunker.fitted(text: input, language: lang, maxLen: 70)
            precondition(!chunks.isEmpty && chunks.allSatisfy { $0.count <= 70 })
            if !input.contains(" ") { precondition(chunks.joined() == input) }
            for chunk in chunks {
                let result = try processor.encode(texts: [chunk], languages: [lang])
                precondition(result.ids[0].count == 128 && result.mask[0][0].count == 128)
                let scalars = Supertonic3UnicodeProcessor.preprocess(text: chunk, lang: lang).unicodeScalars.count
                precondition(Int(result.mask[0][0].reduce(0, +)) == scalars)
            }
        }
        precondition((try? processor.encode(texts: [words[0]], languages: ["da"])) == nil)
        precondition((try? processor.encode(texts: ["Hej"], languages: ["bad"])) == nil)
        let latent = Supertonic3LatentSampler.sampleNoisyLatent(
            durations: [1], sampleRate: 44100, baseChunkSize: 512, chunkCompress: 6, latentDim: 24, rng: { 0.6 })
        precondition(latent.dims.channels == 144 && latent.dims.length == 15)
        precondition(latent.noisyLatent.count == 144 * 15 && latent.noisyLatent.allSatisfy(\.isFinite))
        print("Supertonic text OK • 128-scalar window, long Danish words, expansion, masks and latent shape")
        #endif
        print("Supertonic OK • 37 pinned files, 10 voices, da/en, invalid paths/markers, PCM WAV")
    }
}
