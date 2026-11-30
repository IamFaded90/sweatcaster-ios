import AVFoundation
import MusicWorkbenchRuntime
import XCTest

final class MusicWorkbenchAudioTests: XCTestCase {
    func testExcerptResamplesStereoAndMixPreservesSource() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 144_000))
        buffer.frameLength = 144_000
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for n in 0..<144_000 { channels[0][n] = Float(sin(Double(n) * .pi * 2 * 100 / 48_000)) * 0.2; channels[1][n] = Float(sin(Double(n) * .pi * 2 * 900 / 48_000)) * 0.2 }
        let disk = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true))
        var writer: AVAudioFile? = try AVAudioFile(forWriting: source, settings: disk.settings,
            commonFormat: .pcmFormatFloat32, interleaved: false)
        try writer?.write(from: buffer); writer = nil
        let original = try Data(contentsOf: source)
        let excerpt = directory.appendingPathComponent("excerpt.wav")
        let length = try await WorkbenchAudio.excerpt(source, start: 1, seconds: 2, to: excerpt)
        XCTAssertEqual(length, 2, accuracy: 0.01)
        XCTAssertTrue(try AVAudioFile(forReading: excerpt).fileFormat.isInterleaved)
        let output = directory.appendingPathComponent("mix.wav")
        try await WorkbenchAudio.mix(files: ["original": excerpt], gains: [:], bass: 4, warmth: 0, reverb: 0,
            compress: false, seconds: length, to: output) { _ in }
        let pcm = try await WorkbenchAudio.channels(output)
        XCTAssertTrue(try AVAudioFile(forReading: output).fileFormat.isInterleaved)
        XCTAssertEqual(pcm.0.count, Int(length * 44_100))
        XCTAssertGreaterThan(pcm.0.map { abs($0) }.max() ?? 0, 0.01)
        XCTAssertNotEqual(pcm.0, pcm.1)
        XCTAssertTrue(pcm.0.allSatisfy { $0.isFinite && abs($0) <= 1.01 })
        XCTAssertEqual(try Data(contentsOf: source), original)
    }
    func testCancelledEditDoesNotComplete() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await WorkbenchAudio.excerpt(URL(fileURLWithPath: "/missing"), start: 0, seconds: 30, to: URL(fileURLWithPath: "/unused"))
        }
        do { _ = try await task.value; XCTFail("Cancelled work must fail") }
        catch is CancellationError { }
        catch { XCTFail("Must stop before opening files: \(error)") }
    }
}
