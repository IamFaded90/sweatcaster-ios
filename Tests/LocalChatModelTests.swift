import XCTest
@testable import SweatCaster

final class LocalChatModelTests: XCTestCase {
    func testDownloadedQwenDoesNotBypassThePhonesMemoryAllowance() {
        let needed = PhoneMemoryBudget.ggufRequiredMiB(bytes: Qwen35HauhauCS.bytes)
        let available: UInt64 = 6_057 * 1_048_576
        XCTAssertGreaterThan(needed, 6_057)
        XCTAssertEqual(PhoneMemoryBudget.assess(required: needed * 1_048_576, physical: 12 * 1_073_741_824,
                                              available: available).fit, .unavailable)
        let message = PhoneMemoryBudget.insufficientMemoryMessage(model: Qwen35HauhauCS.name,
                                                                  requiredMiB: needed, availableBytes: available)
        XCTAssertTrue(message.contains(Qwen35HauhauCS.name))
        XCTAssertTrue(message.contains("\(needed) MiB"))
        XCTAssertTrue(message.contains("6057 MiB"))
        XCTAssertTrue(message.contains("estimat"))
        XCTAssertTrue(message.contains("stadig hentet"))
    }

    func testMemoryCanRecoverWithoutRedownloadingOrChangingModel() {
        let needed = PhoneMemoryBudget.ggufRequiredMiB(bytes: Qwen35HauhauCS.bytes) * 1_048_576
        XCTAssertEqual(PhoneMemoryBudget.assess(required: needed, physical: 12 * 1_073_741_824,
                                              available: needed - 1).fit, .unavailable)
        XCTAssertNotEqual(PhoneMemoryBudget.assess(required: needed, physical: 12 * 1_073_741_824,
                                                 available: needed).fit, .unavailable)
    }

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
