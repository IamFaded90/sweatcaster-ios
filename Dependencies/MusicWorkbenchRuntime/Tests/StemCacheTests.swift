import Foundation
import XCTest
@testable import MusicWorkbenchRuntime

final class StemCacheTests: XCTestCase {
    func fixture() throws -> (URL, [String: URL]) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var files: [String: URL] = [:]
        for name in ["vocals", "drums", "bass", "other"] {
            let file = directory.appendingPathComponent(name + ".wav")
            var bytes = Data("RIFF".utf8); bytes.append(Data(repeating: 0, count: 4)); bytes.append(Data("WAVE".utf8))
            bytes.append(Data(repeating: 0, count: 100))
            try bytes.write(to: file); files[name] = file
        }
        return (directory, files)
    }
    func testCacheSurvivesReopeningAndSeparatesSourceRangeAndQuality() throws {
        let (directory, files) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("cache"), source = UUID()
        let key = try StemCacheKey(source: source, start: 5, seconds: 30, quality: .high)
        let result = try StemCache(root: root).commit(files, for: key)
        XCTAssertEqual(StemCache(root: root).files(for: key), result)
        for wrong in [try StemCacheKey(source: UUID(), start: 5, seconds: 30, quality: .high),
                      try StemCacheKey(source: source, start: 6, seconds: 30, quality: .high),
                      try StemCacheKey(source: source, start: 5, seconds: 30, quality: .standard)] {
            XCTAssertNil(StemCache(root: root).files(for: wrong))
        }
        XCTAssertNotEqual(result["vocals"], files["vocals"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: files["vocals"]!.path))
    }
    func testIncompleteAndDamagedStemsAreNeverReused() throws {
        let (directory, files) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = StemCache(root: directory.appendingPathComponent("cache"))
        let key = try StemCacheKey(source: UUID(), start: 0, seconds: 30, quality: .high)
        XCTAssertThrowsError(try cache.commit(["vocals": files["vocals"]!], for: key))
        XCTAssertNil(cache.files(for: key))
        let result = try cache.commit(files, for: key)
        try Data(repeating: 0, count: 112).write(to: result["bass"]!)
        XCTAssertNil(cache.files(for: key), "A same-size corrupt WAV cannot pass the receipt")
        try FileManager.default.removeItem(at: result["drums"]!)
        XCTAssertNil(cache.files(for: key))
        let repaired = try cache.commit(files, for: key)
        XCTAssertEqual(cache.files(for: key), repaired, "A damaged cache can be repaired without deleting the model")
    }
    func testCancelledCommitCannotPublishCompletion() async throws {
        let (directory, files) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = StemCache(root: directory.appendingPathComponent("cache"))
        let key = try StemCacheKey(source: UUID(), start: 0, seconds: 30, quality: .high)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try cache.commit(files, for: key)
        }
        do { _ = try await task.value; XCTFail("Cancelled work must not publish files") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertNil(cache.files(for: key))
    }
    func testInvalidRangesRejectedBeforeConversionToFrames() {
        for start in [Double.nan, .infinity, -1, 901] {
            XCTAssertThrowsError(try StemCacheKey(source: UUID(), start: start, seconds: 30, quality: .high))
        }
        for length in [Double.nan, .infinity, 0, 181] {
            XCTAssertThrowsError(try StemCacheKey(source: UUID(), start: 0, seconds: length, quality: .high))
        }
    }
}
