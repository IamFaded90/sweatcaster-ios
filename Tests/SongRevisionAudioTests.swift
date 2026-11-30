import AVFAudio
import XCTest
import OfflineSongRuntime
@testable import SweatCaster

final class SongRevisionAudioTests: XCTestCase {
    @MainActor func testReferenceFollowsPhoneToPCAndRemovalClearsBothRoutes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("reference.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        let channel = try XCTUnwrap(buffer.floatChannelData)[0]
        for index in 0..<48_000 { channel[index] = Float(sin(Double(index) * 2 * .pi * 440 / 48_000)) * 0.25 }
        var writer: AVAudioFile? = try AVAudioFile(forWriting: source, settings: format.settings)
        try writer?.write(from: buffer); writer = nil
        let original = try Data(contentsOf: source)

        let session = SongStudioSession()
        session.phoneMusicURL = source; session.phoneMusicName = "Valgt musik"; session.phoneMusicSeconds = 1
        session.onPhone = false
        try await session.preparePCReferences()
        let payload = try XCTUnwrap(session.draft.source)
        XCTAssertEqual(String(data: payload.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(session.sourceName, "Valgt musik")
        XCTAssertEqual(session.phoneMusicURL, source)
        XCTAssertEqual(try Data(contentsOf: source), original)
        session.onPhone = true
        session.onPhone = false
        try await session.preparePCReferences()
        XCTAssertEqual(session.draft.source, payload, "A route change keeps the selected audio")

        session.draft.voice = Data([9]); session.voiceName = "Min stemme"
        session.clearPhoneMusic()
        XCTAssertNil(session.phoneMusicURL)
        XCTAssertNil(session.phoneMusicSeconds)
        XCTAssertNil(session.draft.source, "Removed audio must not return when selecting PC")
        XCTAssertEqual(session.sourceName, "")
        XCTAssertEqual(session.draft.voice, Data([9]), "Removing music leaves the separate voice intact")
        XCTAssertEqual(try Data(contentsOf: source), original, "An external reference is never deleted")
        session.clearPhoneVoice()
        XCTAssertNil(session.draft.voice)
        XCTAssertEqual(session.voiceName, "")
        session.phoneStyleURL = source; session.phoneStyleName = "Sang B"
        try await session.preparePCReferences()
        XCTAssertEqual(session.draft.styleReference, payload, "The independent style file follows the route change")
        session.clearStyleReference()
        XCTAssertNil(session.phoneStyleURL)
        XCTAssertNil(session.draft.styleReference)
        XCTAssertEqual(session.phoneStyleName, "")
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    @MainActor func testMissingSharedReferenceCannotSilentlyStartWithoutAudio() async throws {
        let session = SongStudioSession()
        session.phoneMusicURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        session.phoneMusicName = "Mangler"
        do {
            try await session.preparePCReferences()
            XCTFail("A selected but unreadable reference must stop before the PC submission")
        } catch {
            XCTAssertNil(session.draft.source)
            XCTAssertNotNil(session.phoneMusicURL, "Keep the selection visible so it can be replaced")
        }
    }

    @MainActor func testPhoneSongErrorsNeverClaimAnUnstartedRemoteJob() {
        let memory = PhoneSongStudio.failureMessage(LocalComputeError.lowMemory)
        XCTAssertTrue(memory.contains("RAM"))
        XCTAssertFalse(memory.contains("job kan allerede"))
        let unreadable = PhoneSongStudio.failureMessage(CocoaError(.fileReadNoPermission))
        XCTAssertTrue(unreadable.contains("Vælg den igen"))
        let unknown = PhoneSongStudio.failureMessage(NSError(domain: "AudioTest", code: -50))
        XCTAssertTrue(unknown.contains("AudioTest -50"))
        XCTAssertFalse(unknown.contains("job kan allerede"))
    }

    func testPhoneReferenceIsIndependentStereoCopyAndBoundsTheClip() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("original.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        samples.frameLength = 44_100
        let channel = try XCTUnwrap(samples.floatChannelData)[0]
        for index in 0..<44_100 { channel[index] = Float(sin(Double(index) * 2 * .pi * 440 / 44_100)) * 0.2 }
        var writer: AVAudioFile? = try AVAudioFile(forWriting: source, settings: format.settings)
        try writer?.write(from: samples); writer = nil
        let original = try Data(contentsOf: source)
        let imported = try await PhoneSongEngine.importReference(source,
            into: directory.appendingPathComponent("copies"), maximumSeconds: 0.48)
        XCTAssertEqual(imported.seconds, 0.48, accuracy: 0.001)
        XCTAssertEqual(try Data(contentsOf: source), original)
        // Simulate the provider/source no longer being available after selection.
        try FileManager.default.removeItem(at: source)
        let copy = try AVAudioFile(forReading: imported.url)
        XCTAssertEqual(copy.processingFormat.sampleRate, 48_000)
        XCTAssertEqual(copy.processingFormat.channelCount, 2)
        XCTAssertTrue(copy.fileFormat.isInterleaved, "WAV on disk must not inherit the planar processing format")
        XCTAssertFalse(copy.processingFormat.isInterleaved)
        XCTAssertGreaterThanOrEqual(copy.length, 23_040)
        XCTAssertLessThan(copy.length, 23_040 + 1_920)
    }

    func testPhoneReferenceRejectsMissingFileBeforeInference() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            _ = try await PhoneSongEngine.importReference(directory.appendingPathComponent("missing.wav"), into: directory)
            XCTFail("A missing reference must fail during selection, before the music model is started")
        } catch { XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path)) }
    }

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
