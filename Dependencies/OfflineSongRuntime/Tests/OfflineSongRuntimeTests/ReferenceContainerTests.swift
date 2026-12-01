import Foundation
import XCTest
@testable import OfflineSongRuntime

final class ReferenceContainerTests: XCTestCase {
    private let mp4 = Data([0, 0, 0, 24]) + Data("ftypM4A ".utf8) + Data(repeating: 0, count: 100)

    func testSupportedAudioContainersAreDetectedFromBytes() {
        let fixtures: [(String, Data)] = [
            ("m4a", mp4), ("wav", Data("RIFF0000WAVE".utf8)),
            ("aiff", Data("FORM0000AIFF".utf8)), ("aiff", Data("FORM0000AIFC".utf8)),
            ("caf", Data("caff00000000".utf8)), ("flac", Data("fLaC00000000".utf8)),
            ("mp3", Data("ID3000000000".utf8)),
            ("mp3", Data([0xff, 0xfb, 0x90, 0]) + Data(repeating: 0, count: 8)),
            ("aac", Data([0xff, 0xf1, 0x50, 0]) + Data(repeating: 0, count: 8))
        ]
        for (suffix, header) in fixtures { XCTAssertEqual(ACEReferenceContainer.preferredExtension(header: header), suffix) }
        XCTAssertNil(ACEReferenceContainer.preferredExtension(header: Data(repeating: 0xff, count: 12)))
        XCTAssertNil(ACEReferenceContainer.preferredExtension(header: Data("OggS00000000".utf8)))
    }

    func testMisnamedMP4UsesByteIdenticalM4ACopyAndCleansUp() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("download.mp3")
        try mp4.write(to: source)
        var temporary: URL?
        let returned = try ACEReferenceContainer.withReadableURL(source, in: directory) { normalized in
            temporary = normalized
            XCTAssertNotEqual(normalized, source)
            XCTAssertEqual(normalized.pathExtension, "m4a")
            XCTAssertEqual(try Data(contentsOf: normalized), mp4)
            return 42
        }
        XCTAssertEqual(returned, 42)
        XCTAssertEqual(try Data(contentsOf: source), mp4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(temporary).path))
    }

    func testDecoderFailureCleansCopyAndPreservesOriginal() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("download.mp3")
        try mp4.write(to: source)
        XCTAssertThrowsError(try ACEReferenceContainer.withReadableURL(source, in: directory) { _ -> Void in
            throw CocoaError(.fileReadCorruptFile)
        })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["download.mp3"])
        XCTAssertEqual(try Data(contentsOf: source), mp4)
        XCTAssertThrowsError(try ACEReferenceContainer.withReadableURL(source, in: directory, maximumBytes: 16) { _ in
            XCTFail("Oversize audio must not reach the decoder")
        })
    }

    func testCorrectExtensionAndUnknownContentRemainUnchanged() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (name, bytes) in [("correct.m4a", mp4), ("real.mp3", Data("ID3 real mp3 header".utf8)), ("short.wav", Data([0]))] {
            let source = directory.appendingPathComponent(name)
            try bytes.write(to: source)
            try ACEReferenceContainer.withReadableURL(source, in: directory) { normalized in
                XCTAssertEqual(normalized, source)
                XCTAssertEqual(try Data(contentsOf: normalized), bytes)
            }
        }
        XCTAssertNil(ACEReferenceContainer.preferredExtension(header: Data("garbage ftyp data".utf8)))
        XCTAssertEqual(ACEReferenceContainer.preferredExtension(header: Data("RIFF0000WAVE".utf8)), "wav")
    }

    func testScratchCleanupRecognizesOnlyOurCorrectedContainers() {
        let id = UUID().uuidString
        XCTAssertTrue(ACEReferenceScratch.isOwnedName("ace-container-\(id).m4a"))
        XCTAssertTrue(ACEReferenceScratch.isOwnedName("ace-container-\(id).wav"))
        XCTAssertTrue(ACEReferenceScratch.isOwnedName("ace-reference-\(id).wav"))
        XCTAssertFalse(ACEReferenceScratch.isOwnedName("ace-container-user-song.m4a"))
        XCTAssertFalse(ACEReferenceScratch.isOwnedName("ace-reference-\(id).m4a"))
        for suffix in ACEReferenceContainer.correctedExtensions {
            XCTAssertTrue(ACEReferenceScratch.isOwnedName("ace-container-\(id).\(suffix)"))
        }
        XCTAssertFalse(ACEReferenceScratch.isOwnedName("ace-container-\(id).json"))
    }
}
