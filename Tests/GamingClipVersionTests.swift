import Foundation
import XCTest
@testable import SweatCaster

final class GamingClipVersionTests: XCTestCase {
    func testDeletingClipRemovesOnlyItsOwnedFilesAndPersistsAfterReopen() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = GamingClipStorage(root: root.appendingPathComponent("library"))
        let clip = GamingClip(id: UUID(), title: "Optagelse", original: "original.mp4", edited: "redigering.mp4",
                              duration: 50, updated: Date(), revisions: [.init(edited: "forrige.mp4", duration: 54)],
                              subtitles: "undertekster.srt")
        let copy = GamingClip(id: UUID(), title: clip.title, original: "original.mp4", duration: 20,
                              updated: Date(), parentID: clip.id)
        defer { try? manager.removeItem(at: root) }
        for item in [clip, copy] { try manager.createDirectory(at: store.folder(item), withIntermediateDirectories: true) }
        let bytes = Data("Fiktiv fil, kun til lagertest".utf8)
        let external = root.appendingPathComponent("fra-filer.mp4")
        try bytes.write(to: external)
        for name in ["original.mp4", "redigering.mp4", "forrige.mp4", "undertekster.srt"] {
            try bytes.write(to: store.folder(clip).appendingPathComponent(name))
        }
        try bytes.write(to: store.original(copy))
        try JSONEncoder().encode([clip, copy]).write(to: store.root.appendingPathComponent("library.json"))

        let remaining = try await store.remove(clip.id)
        XCTAssertEqual(remaining.map(\.id), [copy.id])
        let reopened = GamingClipStorage(root: store.root)
        let afterReopen = try await reopened.load()
        XCTAssertEqual(afterReopen.map(\.id), [copy.id])
        let afterRetry = try await reopened.remove(clip.id)
        XCTAssertEqual(afterRetry.map(\.id), [copy.id])
        XCTAssertFalse(manager.fileExists(atPath: store.folder(clip).path))
        XCTAssertEqual(try Data(contentsOf: store.original(copy)), bytes)
        XCTAssertEqual(try Data(contentsOf: external), bytes)
    }

    func testUndoPersistsAcrossReopeningAndNeverDeletesEitherVersion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GamingClipStorage(root: root)
        var clip = GamingClip(id: UUID(), title: "Klip", original: "original.mp4", edited: "new.mp4", duration: 5, updated: Date())
        clip.revisions = [.init(edited: "before.mp4", duration: 10)]
        let folder = store.folder(clip)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Storage selection contracts only; these fixtures deliberately do not claim to be playable videos.
        for name in ["original.mp4", "new.mp4", "before.mp4"] { try Data(name.utf8).write(to: folder.appendingPathComponent(name)) }
        try JSONEncoder().encode([clip]).write(to: root.appendingPathComponent("library.json"))
        let restored = try await store.restorePrevious(clip.id)
        XCTAssertEqual(restored.edited, "before.mp4")
        let reopened = try await GamingClipStorage(root: root).load()
        XCTAssertEqual(reopened.first?.edited, "before.mp4")
        let redone = try await store.restorePrevious(clip.id)
        XCTAssertEqual(redone.edited, "new.mp4")
        for name in ["original.mp4", "new.mp4", "before.mp4"] { XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)) }
    }
    func testNewClipVersionLinksBackToPreservedSourceClip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = GamingClip(id: UUID(), title: "Før", original: "original.mp4", duration: 10, updated: Date())
        let child = GamingClip(id: UUID(), title: "Efter", original: "original.mp4", duration: 5, updated: Date(), parentID: source.id)
        try JSONEncoder().encode([source, child]).write(to: root.appendingPathComponent("library.json"))
        let store = GamingClipStorage(root: root)
        try FileManager.default.createDirectory(at: store.folder(source), withIntermediateDirectories: true)
        try Data("Storage fixture".utf8).write(to: store.original(source))
        let previous = try await store.restorePrevious(child.id)
        XCTAssertEqual(previous.id, source.id)
        let clips = try await store.load()
        XCTAssertEqual(clips.count, 2)
        XCTAssertTrue(clips.contains { $0.id == child.id })
    }
}
