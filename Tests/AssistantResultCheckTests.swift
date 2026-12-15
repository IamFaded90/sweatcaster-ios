import XCTest
@testable import SweatCaster

final class AssistantResultCheckTests: XCTestCase {
    func testSceneBoundaryCannotRequestPastTheLastFrame() throws {
        XCTAssertNil(AssistantResultCheck.frameTime(.nan, duration: 8))
        XCTAssertNil(AssistantResultCheck.frameTime(3, duration: 0))
        XCTAssertEqual(AssistantResultCheck.frameTime(-2, duration: 3), 0)
        XCTAssertEqual(AssistantResultCheck.frameTime(1.7, duration: 3), 1.7)
        XCTAssertLessThan(try XCTUnwrap(AssistantResultCheck.frameTime(9, duration: 8)), 8)
    }
    func testGeneratedImageMustBeCompleteDecodableAndBounded() {
        XCTAssertTrue(AssistantResultCheck.image(width: 1536, height: 768, complete: true, preview: true).accepted)
        XCTAssertFalse(AssistantResultCheck.image(width: 1024, height: 0, complete: true, preview: true).accepted)
        XCTAssertFalse(AssistantResultCheck.image(width: .max, height: .max, complete: true, preview: true).accepted)
        XCTAssertFalse(AssistantResultCheck.image(width: 1, height: 1, complete: true, preview: true).accepted)
        XCTAssertFalse(AssistantResultCheck.image(width: 512, height: 512, complete: false, preview: true).accepted)
        XCTAssertFalse(AssistantResultCheck.image(width: 512, height: 512, complete: true, preview: false).accepted)
    }
    func testClaimsOfCompletionDoNotMakeMissingMediaPass() {
        XCTAssertFalse(AssistantResultCheck.media(bytes: 0, duration: 30, hasTrack: false).accepted)
        XCTAssertFalse(AssistantResultCheck.media(bytes: 2_000, duration: .nan, hasTrack: true).accepted)
        XCTAssertFalse(AssistantResultCheck.media(bytes: 2_000, duration: 2, expectedDuration: 30, hasTrack: true).accepted)
        XCTAssertTrue(AssistantResultCheck.media(bytes: 2_000, duration: 29.9, expectedDuration: 30, hasTrack: true).accepted)
    }
    func testActualLengthAndRawToolOutputAreChecked() {
        XCTAssertFalse(AssistantResultCheck.text("En lang tekst", source: "Kort", instruction: "Gør den kortere").accepted)
        XCTAssertFalse(AssistantResultCheck.text("a b c d", instruction: "Højst 3 ord").accepted)
        XCTAssertFalse(AssistantResultCheck.text("```json\n{\"tool\":\"mail\"}\n```").accepted)
        XCTAssertTrue(AssistantResultCheck.text("a b c", instruction: "Højst 3 ord").accepted)
    }
    func testOneRepairUsesTheMeasuredProblemAndReturnsCheckedOutput() async throws {
        var attempts = 0
        let output = try await AssistantResultCheck.checkedText(source: "Den oprindelige tekst", instruction: "Gør den kortere") { correction in
            attempts += 1
            if attempts == 1 { XCTAssertNil(correction); return "En meget længere tekst end den oprindelige tekst" }
            XCTAssertTrue(correction?.contains("Kortere tekst") == true)
            return "Kort tekst"
        }
        XCTAssertEqual(attempts, 2); XCTAssertTrue(output.repaired); XCTAssertTrue(output.report.accepted)
        XCTAssertEqual(output.text, "Kort tekst")
    }
    func testBadSecondOutputStopsAndTimeoutDoesNotTriggerBlindRetry() async {
        var attempts = 0
        do {
            _ = try await AssistantResultCheck.checkedText(instruction: "Max 1 ord") { _ in attempts += 1; return "To ord" }
            XCTFail("Invalid output should never be committed")
        } catch { XCTAssertEqual(attempts, 2) }
        attempts = 0
        do {
            _ = try await AssistantResultCheck.checkedText(instruction: "Skriv") { _ in attempts += 1; throw URLError(.timedOut) }
            XCTFail()
        } catch { XCTAssertEqual(attempts, 1) }
    }
    func testCancellationNeverStartsGeneration() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await AssistantResultCheck.checkedText(instruction: "Skriv") { _ in XCTFail(); return "tekst" }
        }
        do { try await task.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError) }
    }
    func testWorkspaceCompletionReopensTheFileAndSeparatesChecksFromUnknownFacts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentWorkspace(botID: UUID(), root: root)
        let job = try store.enqueue("Skriv højst 3 ord", kind: .document).id
        XCTAssertThrowsError(try store.complete(job, text: "Fire ord i alt", name: "test.md"))
        XCTAssertNotEqual(try store.load().jobs.first?.state, .completed)
        let file = try XCTUnwrap(store.complete(job, text: "Et resultat", name: "test.md"))
        let saved = try XCTUnwrap(store.load().jobs.first)
        let review = try XCTUnwrap(saved.review)
        XCTAssertTrue(AgentWorkReview.isCurrent(review, job: saved, file: file))
        XCTAssertEqual(review.checks.map(\.status), [.pass, .unknown])
    }
}
