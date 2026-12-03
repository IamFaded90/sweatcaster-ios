import AVFAudio
import XCTest
import OfflineSongRuntime
import MusicWorkbenchRuntime
@testable import SweatCaster

final class SongRevisionAudioTests: XCTestCase {
    func testPCReferenceAndTempoKeepStereoAndPitch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("stereo.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100 * 4))
        buffer.frameLength = 44_100 * 4
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for frame in 0..<Int(buffer.frameLength) {
            channels[0][frame] = Float(sin(Double(frame) * 2 * .pi * 440 / 44_100)) * 0.2
            channels[1][frame] = -channels[0][frame]
        }
        var writer: AVAudioFile? = try AVAudioFile(forWriting: source, settings: format.settings)
        try writer?.write(from: buffer); writer = nil
        let copy = directory.appendingPathComponent("pc.wav")
        let prepared = try await SongReferenceAudio.prepare(source, seconds: 4)
        try prepared.write(to: copy)
        let pc = try AVAudioFile(forReading: copy)
        XCTAssertEqual(pc.processingFormat.sampleRate, 44_100)
        XCTAssertEqual(pc.processingFormat.channelCount, 2)
        let read = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: pc.processingFormat, frameCapacity: 44_100))
        try pc.read(into: read)
        let stereo = try XCTUnwrap(read.floatChannelData)
        XCTAssertGreaterThan(abs(stereo[0][100]), 0.001, "Opposite-phase stereo must not collapse to mono silence")
        XCTAssertEqual(stereo[0][100], -stereo[1][100], accuracy: 0.0001)
        let output = directory.appendingPathComponent("faster.wav")
        try await WorkbenchAudio.tempo(source, rate: 1.25, to: output) { _ in }
        let seconds = try await WorkbenchAudio.duration(output)
        XCTAssertEqual(seconds, 3.2, accuracy: 0.005)
        let signal = try await WorkbenchAudio.channels(output)
        let range = 22_050..<66_150
        let crossings = range.filter { signal.0[$0 - 1] <= 0 && signal.0[$0] > 0 }.count
        XCTAssertEqual(Double(crossings), 440, accuracy: 4, "Tempo must not pitch the vocal up")
        XCTAssertLessThan(range.reduce(0.0) { $0 + Double(abs(signal.0[$1] + signal.1[$1])) } / Double(range.count), 0.005)
    }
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

    func testStereoWAVAndAACCanBeImportedThenReusedAsReferences() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for compressed in [false, true] {
            let source = directory.appendingPathComponent(compressed ? "source.m4a" : "source.wav")
            if compressed {
                // Exercise decoding a real download independently of AAC encoder
                // availability on the test runner.
                let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "reference-stereo",
                    withExtension: "m4a", subdirectory: "Fixtures"))
                try FileManager.default.copyItem(at: fixture, to: source)
            } else {
                let rate = 48_000.0
                let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
                let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)))
                samples.frameLength = samples.frameCapacity
                let channels = try XCTUnwrap(samples.floatChannelData)
                for index in 0..<Int(samples.frameLength) {
                    channels[0][index] = Float(sin(Double(index) * 2 * .pi * 440 / rate)) * 0.2
                    channels[1][index] = Float(sin(Double(index) * 2 * .pi * 900 / rate)) * 0.3
                }
                let disk = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 2, interleaved: true))
                let writer = try AVAudioFile(forWriting: source, settings: disk.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                try writer.write(from: samples)
                if #available(iOS 18, macOS 15, *) { writer.close() }
            }
            let original = try Data(contentsOf: source)
            // Reproduce an AAC/MP4 download incorrectly named .mp3, as reported
            // by the user. Both the original and the mislabeled copy must survive.
            let selected = compressed ? directory.appendingPathComponent("download.mp3") : source
            if selected != source { try FileManager.default.copyItem(at: source, to: selected) }
            let first = try await PhoneSongEngine.importReference(selected, into: directory, maximumSeconds: 0.48)
            let second = try await PhoneSongEngine.importReference(first.url, into: directory, maximumSeconds: 0.48)
            XCTAssertNotEqual(first.url, second.url)
            XCTAssertEqual(first.seconds, second.seconds, accuracy: 0.001)
            XCTAssertEqual(try Data(contentsOf: source), original, "Reference preparation never changes the source")
            XCTAssertEqual(try Data(contentsOf: selected), original, "A misleading filename never causes source mutation")
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.hasPrefix("ace-container-") })
            let read = try AVAudioFile(forReading: second.url)
            XCTAssertEqual(read.length, 23_040)
            let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: read.processingFormat, frameCapacity: 23_040))
            try read.read(into: output)
            let data = try XCTUnwrap(output.floatChannelData)
            XCTAssertEqual(output.frameLength, 23_040)
            XCTAssertGreaterThan((0..<23_040).reduce(Float(0)) { $0 + abs(data[0][$1] - data[1][$1]) }, 100)
        }
    }

    func testCorruptReferenceIsRejectedWithoutReplacingAnExistingCopy() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("broken.wav")
        let bytes = Data("RIFF incomplete audio".utf8)
        try bytes.write(to: source)
        let existing = directory.appendingPathComponent("existing.wav")
        try Data([1, 2, 3]).write(to: existing)
        do {
            _ = try await PhoneSongEngine.importReference(source, into: directory)
            XCTFail("An invalid file must not become an accepted reference")
        } catch { }
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try Data(contentsOf: existing), Data([1, 2, 3]))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)), ["broken.wav", "existing.wav"])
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
