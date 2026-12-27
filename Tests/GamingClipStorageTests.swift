import AVFoundation
import CoreVideo
import VideoEditorKit
import XCTest
@testable import SweatCaster

final class GamingClipStorageTests: XCTestCase {
    func testDanishCaptionsCanBeReopenedAsEditableText() throws {
        let srt = "1\n00:00:00,000 --> 00:00:01,250\nHej\n\n2\n00:00:01,250 --> 00:00:03,000\nVerden\n"
        var settings = try XCTUnwrap(GamingClipStorage.captionSettings(srt, duration: 2.8))
        settings.transcript.document?.segments[0].editedText = "Goddag"
        let copy = try JSONDecoder().decode(VideoEditingConfiguration.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(copy.transcript.document?.segments.first?.editedText, "Goddag")
        XCTAssertEqual(copy.transcript.document?.segments.last?.timeMapping.sourceEndTime, 2.8)
        XCTAssertNil(GamingClipStorage.captionSettings("bad", duration: 10))
    }

    func testStudioTransferReopensEditsAcrossDownloadsAndDeletionPreservesSource() async throws {
        let temp = FileManager.default.temporaryDirectory
        let first = temp.appendingPathComponent("Sweat-\(UUID()).mp4")
        let second = temp.appendingPathComponent("Sweat-\(UUID()).mp4")
        let root = temp.appendingPathComponent("test-library-\(UUID())", isDirectory: true)
        defer {
            for item in [first, second, root] { try? FileManager.default.removeItem(at: item) }
        }
        try await makeVideo(at: first)
        try FileManager.default.copyItem(at: first, to: second)
        let bytes = try Data(contentsOf: first)
        let store = GamingClipStorage(root: root)
        let clip = try await store.studioClip(first, title: "Min første scene")
        let exported = await ExportedVideo.load(from: first)
        let saved = SavedVideo(first, originalVideoURL: store.original(clip),
                               editingConfiguration: .initial, metadata: exported)
        _ = try await store.save(saved, for: clip.id)
        try FileManager.default.removeItem(at: first)

        let reopened = GamingClipStorage(root: root)
        let current = try await reopened.studioClip(second, title: "En ny hentning")
        XCTAssertEqual(current.id, clip.id)
        XCTAssertEqual(current.title, "Min første scene")
        XCTAssertNotNil(current.edited)
        XCTAssertEqual(try Data(contentsOf: reopened.original(current)), bytes)
        let savedClips = try await reopened.load()
        XCTAssertEqual(savedClips.map(\.id), [clip.id])
        _ = try await reopened.remove(clip.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.folder(clip).path))
        let imported = try await reopened.studioClip(second, title: "Ny redigering")
        XCTAssertEqual(imported.id, clip.id)
        XCTAssertNil(imported.edited)
        XCTAssertEqual(try Data(contentsOf: second), bytes)
    }

    @MainActor func testStudioTransferRejectsPrivateAndUnrelatedVideos() {
        let temp = FileManager.default.temporaryDirectory
        let name = UUID().uuidString + ".mp4"
        XCTAssertNotNil(GamingClipStorage.studioFolder(for: PhoneVideoStudio.publicOutput.appendingPathComponent(name)))
        XCTAssertNotNil(GamingClipStorage.studioFolder(for: temp.appendingPathComponent("Sweat-" + name)))
        XCTAssertNil(GamingClipStorage.studioFolder(for: temp.appendingPathComponent(name)))
        XCTAssertNil(GamingClipStorage.studioFolder(for: temp.appendingPathComponent("PrivateVideoRenders/" + name)))
        XCTAssertNil(GamingClipStorage.studioFolder(for: temp.appendingPathComponent("PrivateVideoRenders/Sweat-" + name)))
        XCTAssertNil(GamingClipStorage.studioFolder(for: PhoneVideoStudio.publicOutput.appendingPathComponent("uafsluttet.tmp")))
    }

    func testImportSaveAndReopenPreserveOriginalAndOwnRecordedAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.mp4")
        try await makeVideo(at: source)
        let originalData = try Data(contentsOf: source)
        let storage = GamingClipStorage(root: root.appendingPathComponent("library"))
        let imported = try await storage.importClip(source)
        let first = try XCTUnwrap(imported.first)
        XCTAssertEqual(try Data(contentsOf: storage.original(first)), originalData)
        let voice = root.appendingPathComponent("voice.m4a")
        let voiceData = Data([1, 2, 3, 4])
        try voiceData.write(to: voice)
        var settings = VideoEditingConfiguration.initial
        settings.audio.recordedClip = .init(url: voice, duration: 1)
        let metadata = await ExportedVideo.load(from: source)
        let saved = SavedVideo(source, originalVideoURL: storage.original(first), editingConfiguration: settings, metadata: metadata)
        let savedClips = try await storage.save(saved, for: first.id)
        let edited = try XCTUnwrap(savedClips.first)
        XCTAssertNotEqual(storage.playback(edited), storage.original(edited))
        XCTAssertEqual(try Data(contentsOf: storage.original(edited)), originalData)
        try FileManager.default.removeItem(at: voice)
        let reopenedStorage = GamingClipStorage(root: storage.root)
        let reopenedClips = try await reopenedStorage.load()
        let reopened = try XCTUnwrap(reopenedClips.first)
        let restoredVoice = try XCTUnwrap(reopenedStorage.configuration(reopened)?.audio.recordedClip?.url)
        XCTAssertEqual(try Data(contentsOf: restoredVoice), voiceData)
        XCTAssertTrue(restoredVoice.path.hasPrefix(storage.folder(reopened).path))
        let failed = SavedVideo(root.appendingPathComponent("missing.mp4"), originalVideoURL: source, editingConfiguration: settings, metadata: metadata)
        do { _ = try await storage.save(failed, for: first.id); XCTFail("Missing edit must not replace a good project") }
        catch { }
        let afterFailure = try await storage.load()
        XCTAssertEqual(afterFailure.first?.edited, edited.edited)
        XCTAssertEqual(try Data(contentsOf: source), originalData)
    }

    func testCorruptProjectCannotEscapeItsDirectory() throws {
        let clip = GamingClip(id: UUID(), title: "Unsafe", original: "../original.mp4", duration: 1, updated: Date())
        XCTAssertFalse(clip.safe)
        let valid = GamingClip(id: UUID(), title: "Valid", original: "original.mp4", duration: 1, updated: Date())
        XCTAssertTrue(valid.safe)
    }

    func testClipToolsRenderTrimSlowMotionAndIndependentAudioWithoutChangingSource() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.mp4")
        try await makeVideo(at: source)
        let before = try Data(contentsOf: source)
        let music = root.appendingPathComponent("music.wav")
        let voice = root.appendingPathComponent("voice.wav")
        try makeAudio(at: music); try makeAudio(at: voice)
        var plan = GamingEditPlan.initial(duration: 1)
        plan.trimStart = 0.1; plan.trimEnd = 0.9; plan.slowLast = 0.2
        var mix = GamingAudioMix()
        mix.music = music; mix.voice = voice; mix.musicStart = 0.3
        mix.musicLength = 0.5; mix.musicVolume = 0.3; mix.voiceVolume = 0.8
        let (composition, audioMix) = try await GamingClipComposition.make(source: source, plan: plan, mix: mix)
        let duration = try await composition.load(.duration)
        XCTAssertEqual(duration.seconds, 1, accuracy: 0.01)
        XCTAssertEqual(audioMix.inputParameters.count, 2)
        let tracks = try await composition.loadTracks(withMediaType: .audio)
        XCTAssertEqual(tracks.count, 2)
        let musicRange = try await tracks[0].load(.timeRange)
        XCTAssertEqual(musicRange.duration.seconds, 0.5, accuracy: 0.01)
        let output = root.appendingPathComponent("edited.mp4")
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality))
        exporter.audioMix = audioMix
        try await exporter.export(to: output, as: .mp4)
        let rendered = try await AVURLAsset(url: output).load(.duration)
        XCTAssertEqual(rendered.seconds, 1, accuracy: 0.1)
        XCTAssertEqual(try Data(contentsOf: source), before)
    }

    func testAudioMixRejectsNonLocalFilesAndInvalidLevels() throws {
        var mix = GamingAudioMix()
        mix.music = URL(string: "https://example.com/audio.wav")
        XCTAssertThrowsError(try mix.validate())
        mix.music = nil; mix.voiceVolume = .nan
        XCTAssertThrowsError(try mix.validate())
        mix.voiceVolume = 1; mix.musicStart = -0.1
        XCTAssertThrowsError(try mix.validate())
    }

    private func makeAudio(at url: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100))
        buffer.frameLength = 44100
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for i in 0..<44100 { samples[i] = Float(sin(Double(i) * 2 * .pi * 440 / 44100)) * 0.1 }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    private func makeVideo(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input)
        XCTAssertTrue(writer.startWriting()); writer.startSession(atSourceTime: .zero)
        for frame in 0..<2 {
            let deadline = Date().addingTimeInterval(5)
            while !input.isReadyForMoreMediaData, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
            guard input.isReadyForMoreMediaData else { writer.cancelWriting(); throw GamingClipError.exportFailed }
            var optional: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &optional), kCVReturnSuccess)
            let buffer = try XCTUnwrap(optional)
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) { base.initializeMemory(as: UInt8.self, repeating: UInt8(frame * 100), count: CVPixelBufferGetBytesPerRow(buffer) * 64) }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 2)))
        }
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        input.markAsFinished(); await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}

extension GamingClipStorageTests {
    func testAssistantClipKeepsVerifiedSidecarAndOriginalAfterReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.mp4")
        try await makeVideo(at: source)
        let original = try Data(contentsOf: source)
        let shelf = GamingClipStorage(root: root.appendingPathComponent("library"))
        let parentClips = try await shelf.importClip(source)
        let parent = try XCTUnwrap(parentClips.first)
        let id = UUID()
        let srt = "1\n00:00:00,000 --> 00:00:00,900\nPrøve.\n"
        _ = try await shelf.importClip(source, title: "Test", parentID: parent.id, id: id, subtitleText: srt)
        let reopened = GamingClipStorage(root: shelf.root)
        let clips = try await reopened.load()
        let clip = try XCTUnwrap(clips.first { $0.id == id })
        XCTAssertEqual(clip.parentID, parent.id)
        let subtitle = try XCTUnwrap(reopened.subtitleURL(clip))
        XCTAssertEqual(try String(contentsOf: subtitle, encoding: .utf8), srt)
        do {
            _ = try await reopened.importClip(source, id: id, subtitleText: "Should not replace")
            XCTFail("Repeated import needs a new id")
        } catch { }
        XCTAssertEqual(try String(contentsOf: subtitle, encoding: .utf8), srt)
        XCTAssertEqual(try Data(contentsOf: reopened.original(parent)), original)
        XCTAssertEqual(try Data(contentsOf: source), original)

        _ = try await reopened.remove(parent.id)
        do {
            _ = try await reopened.importClip(source, title: "Forsinket redigering", parentID: parent.id)
            XCTFail("An edit finishing after deletion must not add another clip")
        } catch GamingClipError.sourceClipRemoved {}
        let afterRemoval = try await reopened.load()
        XCTAssertEqual(afterRemoval.map(\.id), [id])
        let reimported = try await reopened.importClip(source)
        XCTAssertEqual(reimported.count, 2)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testAssistantClipRequestAndSubtitleBounds() throws {
        typealias Request = GamingAssistantClipRequest
        XCTAssertTrue(Request.matches("Lav et kort klip med danske undertekster fra mine valgte klip"))
        XCTAssertFalse(Request.matches("Lav ikke undertekster fra mine valgte klip"))
        XCTAssertFalse(Request.matches("Hvordan gemmer jeg et klip med undertekster fra mine valgte klip?"))
        XCTAssertFalse(Request.matches("Er der undertekster på mine valgte klip?"))
        let id = UUID()
        XCTAssertNil(Request.selection(id.uuidString + "," + id.uuidString))
        XCTAssertNil(Request.selection("file:///private"))
        XCTAssertEqual(Request.sourceWindow(time: 19, duration: 20), 8..<20)
        let subtitle = try XCTUnwrap(Request.subtitles([
            .init(start: 0.3, end: 1.04, text: "Hej\n   der"),
            .init(start: 0.8, end: 12, text: "Næste"),
            .init(start: 14, end: 15, text: "Udenfor")
        ], duration: 6))
        XCTAssertEqual(subtitle, "1\n00:00:00,300 --> 00:00:01,040\nHej der\n\n2\n00:00:01,040 --> 00:00:06,000\nNæste\n")
        XCTAssertNil(Request.subtitles([], duration: 2))
    }
}
