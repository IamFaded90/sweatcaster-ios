import Foundation
import XCTest
@testable import SweatCaster

final class SongRevisionTests: XCTestCase {
    private func song() -> SongJob {
        .init(id: UUID(), title: "Min sang", prompt: "Warm hip-hop", lyrics: "[Chorus]\nOriginal words", favorite: "",
              mode: .new, seconds: 60, instrumental: false, state: "completed", notice: "Klar", created: 1)
    }
    func testRemixUsesNewIdentityAndPreservesLyricsAndDuration() throws {
        let original = song(), instruction = "Mere energi i verset"
        let draft = try SongRevisionPlan.draft(source: original, instruction: instruction)
        XCTAssertNotEqual(draft.id, original.id)
        XCTAssertEqual(draft.mode, .remix)
        XCTAssertEqual(draft.lyrics, original.lyrics)
        XCTAssertEqual(draft.seconds, original.seconds)
        XCTAssertTrue(draft.prompt.contains(instruction))
        XCTAssertFalse(draft.enhancePrompt)
        XCTAssertNotNil(draft.problem, "A title alone is not an audio reference")
        XCTAssertThrowsError(try SongRevisionPlan.draft(source: original, instruction: instruction, id: original.id))
        XCTAssertThrowsError(try SongRevisionPlan.draft(source: original, instruction: "   "))
        XCTAssertThrowsError(try SongRevisionPlan.draft(source: original, instruction: String(repeating: "x", count: 801)))
    }
    func testVersionsBranchWithoutOverwritingOriginalOrEachOther() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SongVersion.Store(root: root), parent = UUID()
        let a = SongVersion(id: UUID(), parent: parent, instruction: "Mere bas", created: .now)
        let b = SongVersion(id: UUID(), parent: parent, instruction: "Lysere klang", created: .now)
        try store.save(a); try store.save(b); try store.save(a)
        XCTAssertEqual(store.read(a.id), a); XCTAssertEqual(store.read(b.id), b)
        XCTAssertNil(store.read(parent))
        XCTAssertThrowsError(try store.save(.init(id: a.id, parent: b.id, instruction: "Overskriv", created: a.created)))
        XCTAssertEqual(store.read(a.id), a)
        try store.remove(a.id)
        try store.remove(a.id)
        XCTAssertNil(store.read(a.id))
        XCTAssertEqual(store.read(b.id), b)
        try store.save(a)
        XCTAssertEqual(store.read(a.id), a)
    }
    func testOnlyExplicitBassInstructionsUseRecordingAdjustment() {
        XCTAssertEqual(SongBassEdit.parse("Behold omkvædet og giv den mere bas!"), .more)
        XCTAssertEqual(SongBassEdit.parse("Less bass and keep the chorus"), .less)
        XCTAssertNil(SongBassEdit.parse("Ikke mere bas"))
        XCTAssertNil(SongBassEdit.parse("Mere bas og syng på engelsk"))
        XCTAssertNil(SongBassEdit.parse("Hvad betyder bas?"))
    }
    func testBassFilterChangesLowFrequenciesAndRemainsFinite() {
        func level(_ frequency: Double, edit: SongBassEdit) -> Double {
            var filter = SongBassEdit.Filter(sampleRate: 24_000, edit: edit)
            var energy = 0.0
            for i in 0..<24_000 {
                let input = Float(sin(2 * Double.pi * frequency * Double(i) / 24_000) * 0.25)
                let result = filter.sample(input)
                XCTAssertTrue(result.isFinite)
                if i > 1_000 { energy += Double(result * result) }
            }
            return energy
        }
        XCTAssertGreaterThan(level(50, edit: .more), level(5_000, edit: .more) * 1.7)
        XCTAssertLessThan(level(50, edit: .less), level(5_000, edit: .less) * 0.7)
        var silence = SongBassEdit.Filter(sampleRate: 48_000, edit: .more)
        for _ in 0..<200 { XCTAssertEqual(silence.sample(0), 0) }
    }
}
