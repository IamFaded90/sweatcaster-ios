import AVFAudio
import XCTest
@testable import SweatCaster

final class SongRevisionAudioTests: XCTestCase {
    func testEditKeepsOriginalFileDurationAndStereo() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: source) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        samples.frameLength = 48_000
        let channels = try XCTUnwrap(samples.floatChannelData)
        for i in 0..<48_000 {
            channels[0][i] = Float(sin(Double(i) * 2 * .pi * 60 / 48_000)) * 0.9
            channels[1][i] = Float(sin(Double(i) * 2 * .pi * 4_000 / 48_000)) * 0.9
        }
        let diskFormat = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 2, interleaved: true))
        var writer: AVAudioFile? = try AVAudioFile(forWriting: source, settings: diskFormat.settings,
            commonFormat: .pcmFormatFloat32, interleaved: false)
        try writer?.write(from: samples); writer = nil
        let original = try Data(contentsOf: source)
        let output = try await SongRevisionAudio.adjust(source, edit: .more)
        defer { try? FileManager.default.removeItem(at: output) }
        XCTAssertNotEqual(output, source)
        XCTAssertEqual(try Data(contentsOf: source), original)
        let audio = try AVAudioFile(forReading: output)
        XCTAssertEqual(audio.length, 48_000)
        XCTAssertEqual(audio.processingFormat.channelCount, 2)
        let result = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 48_000))
        try audio.read(into: result)
        let edited = try XCTUnwrap(result.floatChannelData)
        var difference: Float = 0
        for i in 0..<Int(result.frameLength) {
            XCTAssertLessThanOrEqual(abs(edited[0][i]), 1.0001)
            XCTAssertLessThanOrEqual(abs(edited[1][i]), 1.0001)
            difference += abs(edited[0][i] - edited[1][i])
        }
        XCTAssertGreaterThan(difference, 100, "Stereo must not collapse to mono")
    }
}
