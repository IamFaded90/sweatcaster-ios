import XCTest
@testable import SweatCaster

final class LocalDeletionTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("deletion-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    private func write(_ relative: String) throws -> URL {
        let file = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: file)
        return file
    }
    private func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    func testWorkbenchCleanupLeavesModelsUnrelatedFilesAndSavedMusic() throws {
        let mix = try write(UUID().uuidString + "/mix.wav")
        let source = try write(UUID().uuidString + "/source.mp3")
        let stems = try write("stems-v1/stems/vocals.wav")
        let metadata = try write("source.json")
        let model = try write("Models/demucs.onnx")
        let saved = try write("Music/my-saved-song.wav")
        let unknown = try write("personal-note.txt")
        try MusicWorkbenchFiles.clear(root: root)
        for file in [mix, source, stems, metadata] { XCTAssertFalse(exists(file)) }
        for file in [model, saved, unknown] { XCTAssertTrue(exists(file)) }
        XCTAssertNoThrow(try MusicWorkbenchFiles.clear(root: root))
    }

    func testDeleteMixRemovesOnlyItsRenderFolder() throws {
        let mix = try write(UUID().uuidString + "/mix.wav")
        let original = try write(UUID().uuidString + "/source.wav")
        try MusicWorkbenchFiles.removeMix(mix, root: root)
        XCTAssertFalse(exists(mix))
        XCTAssertTrue(exists(original))
        XCTAssertThrowsError(try MusicWorkbenchFiles.removeMix(original, root: root))
        XCTAssertTrue(exists(original))
    }

    func testWorkbenchRejectsOutsideAndSymlinkTargetsBeforeDeleting() throws {
        let actual = try write("Keep/source.wav")
        let safe = try write(UUID().uuidString + "/mix.wav")
        let linked = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: actual.deletingLastPathComponent())
        XCTAssertThrowsError(try MusicWorkbenchFiles.clear(root: root))
        XCTAssertTrue(exists(safe)); XCTAssertTrue(exists(actual))
        XCTAssertThrowsError(try MusicWorkbenchFiles.removeMix(safe, root: root.appendingPathComponent("Other")))
    }

    func testLibraryDeletionCommitsOnlySelectedItemAndItsSaves() throws {
        let id = UUID(), otherID = UUID()
        let file = try write(id.uuidString + "/original.mov")
        let previous = try write(id.uuidString + "/previous.mov")
        let other = try write(otherID.uuidString + "/original.mov")
        var index = [id, otherID]
        try LibraryItemDeletion.remove(id, root: root, commit: { index = [otherID] }, rollback: { index = [id, otherID] })
        XCTAssertEqual(index, [otherID])
        XCTAssertFalse(exists(file)); XCTAssertFalse(exists(previous)); XCTAssertTrue(exists(other))
    }

    func testLibraryRestoresFilesIfIndexCannotBeSaved() throws {
        let id = UUID()
        let file = try write(id.uuidString + "/original.mov")
        var rolledBack = false
        XCTAssertThrowsError(try LibraryItemDeletion.remove(id, root: root, commit: {
            throw CocoaError(.fileWriteOutOfSpace)
        }, rollback: { rolledBack = true }))
        XCTAssertTrue(rolledBack); XCTAssertTrue(exists(file))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("delete-") })
    }

    func testLibraryRejectsSymbolicLinksWithoutChangingIndex() throws {
        let id = UUID(), file = try write("Keep/original.mov")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(id.uuidString), withDestinationURL: file.deletingLastPathComponent())
        var changed = false
        XCTAssertThrowsError(try LibraryItemDeletion.remove(id, root: root, commit: { changed = true }, rollback: {}))
        XCTAssertFalse(changed); XCTAssertTrue(exists(file))
    }
}
