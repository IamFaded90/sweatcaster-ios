import XCTest
@testable import SweatCaster

final class AssistantRevisionTests: XCTestCase {
    func testRefinementTargetsAnExplicitWorkingKindAndDoesNotTreatQuestionsAsEdits() {
        XCTAssertEqual(AssistantRevisionIntent.parse("Gør den kortere", kind: .document), .edit("Gør den kortere"))
        XCTAssertNil(AssistantRevisionIntent.parse("Hvad ville du ændre?", kind: .document))
        XCTAssertNil(AssistantRevisionIntent.parse("Gør den kortere", kind: .film))
        XCTAssertEqual(AssistantRevisionIntent.parse("Vis ændringerne", kind: .document), .compare)
    }
    func testChunkingNeverDropsSourceTextIncludingEscapesAndEmoji() throws {
        let input = String(repeating: "Æble 🥳 \"citat\"\n", count: 300)
        let parts = try AssistantTextRewrite.chunks(input)
        XCTAssertEqual(parts.joined(), input)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertTrue(parts.dropLast().allSatisfy { $0.last?.isWhitespace == true })
    }
    func testFailedRewriteDoesNotReturnAPartialDocumentAsFinished() async throws {
        var calls = 0
        do {
            _ = try await AssistantTextRewrite.rewrite(String(repeating: "tekst ", count: 400), instruction: "Forkort") { _ in
                calls += 1
                if calls == 2 { throw URLError(.timedOut) }
                return "Et afsnit"
            }
            XCTFail("Partial output must not be committed")
        } catch { XCTAssertEqual(calls, 2) }
    }
    func testNewDocumentVersionPreservesOriginalAndHasAStableParent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentWorkspace(botID: UUID(), root: root)
        let source = try store.addFile(name: "Dokument", text: "Den originale tekst")
        let id = UUID()
        let child = try store.addRevision(of: source.id, expected: source.text, text: "Ny tekst", id: id)
        XCTAssertEqual(child.parentID, source.id)
        XCTAssertEqual(try store.load().files.first { $0.id == source.id }?.text, "Den originale tekst")
        XCTAssertEqual(try store.addRevision(of: source.id, expected: source.text, text: "Ny tekst", id: id), child)
        XCTAssertEqual(try store.load().files.count, 2)
        XCTAssertThrowsError(try store.addRevision(of: source.id, expected: "Forældet input", text: "Forkert"))
    }
    func testComparisonUsesActualTextAndReportsNoChangeHonestly() {
        XCTAssertEqual(AssistantRevisionIntent.comparison(original: "a", current: "a"), "Teksten er uændret.")
        let result = AssistantRevisionIntent.comparison(original: "Før\nGammel", current: "Før\nNy")
        XCTAssertTrue(result.contains("Gammel")); XCTAssertTrue(result.contains("Ny"))
    }
}
