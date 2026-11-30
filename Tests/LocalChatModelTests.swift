import XCTest
@testable import SweatCaster

final class LocalChatModelTests: XCTestCase {
    func testQwenClosesOnlyTheTrailingAssistantReasoningOpening() {
        let user = "<|im_start|>user\nKeep <think>this</think> exactly.<|im_end|>\n"
        XCTAssertEqual(Qwen35HauhauCS.nonThinkingPrompt(user), user)
        let opening = user + "<|im_start|>assistant\n<think>\n"
        XCTAssertEqual(Qwen35HauhauCS.nonThinkingPrompt(opening), opening + "\n</think>\n\n")
    }

    func testQwenHandlesTemplateWithoutThinkingOpening() {
        let opening = "<|im_start|>assistant\n"
        XCTAssertEqual(Qwen35HauhauCS.nonThinkingPrompt(opening), opening + "<think>\n\n</think>\n\n")
        XCTAssertEqual(Qwen35HauhauCS.nonThinkingPrompt("Reply already started"), "Reply already started")
    }

    func testCatalogIDsStayDistinctAndUseValidFolders() {
        XCTAssertNotEqual(Dolphin8B.phoneID, Qwen35HauhauCS.phoneID)
        XCTAssertNotEqual(Dolphin8B.pcID, Qwen35HauhauCS.pcID)
        XCTAssertTrue(Dolphin8B.phoneID.hasPrefix("gguf:"))
        XCTAssertEqual(UUID(uuidString: String(Dolphin8B.phoneID.dropFirst(5))), Dolphin8B.folder)
        XCTAssertEqual(UUID(uuidString: String(Qwen35HauhauCS.phoneID.dropFirst(5))), Qwen35HauhauCS.folder)
    }

    func testDifferentModelAndQuantizationAreNotRecognizedAsPinnedRelease() {
        XCTAssertFalse(Dolphin8B.matches(filename: Dolphin8B.filename, bytes: 4_920_749_472))
        XCTAssertFalse(Qwen35HauhauCS.matches(filename: "Qwen3.5-9B-Q4_K_M.gguf", bytes: Qwen35HauhauCS.bytes))
        XCTAssertFalse(Dolphin8B.matches(filename: Qwen35HauhauCS.filename, bytes: Qwen35HauhauCS.bytes))
    }
}
