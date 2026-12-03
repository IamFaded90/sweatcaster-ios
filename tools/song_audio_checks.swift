import AVFAudio
import Foundation

/// Exercise both audio regressions using the same DSP and Core Audio calls
/// as the app, before the simulator job resolves or compiles model packages.
@main struct SongAudioChecks {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        print("Checking opposite-phase stereo at 1.25x tempo")
        let source = directory.appendingPathComponent("source.wav")
        let format = WorkbenchAudio.format()
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100 * 4)!
        buffer.frameLength = buffer.frameCapacity
        let channels = buffer.floatChannelData!
        for i in 0..<Int(buffer.frameLength) {
            channels[0][i] = Float(sin(Double(i) * 2 * .pi * 440 / 44_100)) * 0.2
            channels[1][i] = -channels[0][i]
        }
        let writer = try WorkbenchAudio.makeWriter(at: source)
        try writer.write(from: buffer)
        writer.close()

        let faster = directory.appendingPathComponent("faster.wav")
        try await WorkbenchAudio.tempo(source, rate: 1.25, to: faster) { _ in }
        let output = try AVAudioFile(forReading: faster)
        precondition(output.length == 141_120, "Unexpected tempo duration")
        output.framePosition = 22_049
        try output.read(into: buffer, frameCount: 44_101)
        precondition(buffer.frameLength == 44_101)
        let crossings = (1..<44_101).filter { channels[0][$0 - 1] <= 0 && channels[0][$0] > 0 }.count
        precondition(abs(crossings - 440) <= 4, "Expected 440 Hz, measured \(crossings) Hz")
        precondition((0..<44_101).allSatisfy { abs(channels[0][$0] + channels[1][$0]) < 0.0001 })

        print("Importing stereo AAC with an MP3 extension")
        let fixture = URL(fileURLWithPath: "Tests/Fixtures/reference-stereo.m4a")
        let mislabeled = directory.appendingPathComponent("download.mp3")
        try FileManager.default.copyItem(at: fixture, to: mislabeled)
        let first = try await ACEReferenceAudioLoader.prepare(mislabeled, in: directory, maxSeconds: 0.48)
        print("Re-importing prepared 48 kHz stereo WAV")
        let second = try await ACEReferenceAudioLoader.prepare(first.url, in: directory, maxSeconds: 0.48)
        let copied = try AVAudioFile(forReading: second.url)
        precondition(copied.length == 23_040 && copied.processingFormat.channelCount == 2)
        precondition(copied.processingFormat.sampleRate == 48_000 && second.url != first.url)
        let samples = AVAudioPCMBuffer(pcmFormat: copied.processingFormat, frameCapacity: 23_040)!
        try copied.read(into: samples)
        precondition(samples.frameLength == 23_040)
        let stereo = samples.floatChannelData!
        precondition((0..<23_040).reduce(Float(0)) { $0 + abs(stereo[0][$1] - stereo[1][$1]) } > 100)
        let original = try Data(contentsOf: fixture)
        let selected = try Data(contentsOf: mislabeled)
        precondition(selected == original)
        print("Decoding through the final AAC packet")
        let full = try await ACEReferenceAudioLoader.prepare(mislabeled, in: directory, maxSeconds: 2)
        // The fixture has one second of music plus AAC priming. Allow a short
        // resampler tail, but detect dropping or duplicating a whole AAC packet.
        let frames = full.info.originalFrames
        precondition(!full.info.reachedLimit && abs(frames - 48_000) <= 128,
                     "Expected one second of AAC, decoded \(frames) frames")
        let hop = ACEReferencePCM.hop
        let padded = ((frames + hop - 1) / hop) * hop
        let fullFile = try AVAudioFile(forReading: full.url)
        precondition(full.info.alignedFrames == padded && fullFile.length == Int64(padded))
        print("Tempo, stereo, AAC import and reference reuse passed")
    }
}
