import Foundation

/// The publisher's exact Q4_K_M release. Availability never implies a RAM fit.
enum Qwen35HauhauCS {
    static let name = "Qwen3.5 9B · HauhauCS Aggressive"
    static let repository = "HauhauCS/Qwen3.5-9B-Uncensored-HauhauCS-Aggressive"
    static let revision = "0a41c68809d375475f954be12ba7c40efa56c2a9"
    static let filename = "Qwen3.5-9B-Uncensored-HauhauCS-Aggressive-Q4_K_M.gguf"
    static let bytes: Int64 = 5_627_044_224
    static let sha256 = "2ca636d9e81d3d23ca9b60c234fe185d30ec082eeba69ce770fdb0c76559a4f5"
    static let folder = UUID(uuidString: "4370f404-49d8-4e1a-b6b4-efae5070f9f1")!
    static let phoneID = "gguf:" + folder.uuidString.lowercased()
    static let catalogID = "qwen35-hauhaucs-9b"
    static let pcID = "qwen35-9b-hauhaucs-aggressive"
    static let tag = "hf.co/" + repository + ":Q4_K_M"
    static let contextTokens: UInt32 = 2_048
    static let batchTokens: UInt32 = 128
    static let maximumReply: Int32 = 384

    static func matches(filename: String, bytes: Int64) -> Bool {
        filename == Self.filename && bytes == Self.bytes
    }

    static func nonThinkingPrompt(_ text: String) -> String {
        // The C API has no enable_thinking option. Close only the model's own
        // trailing assistant opening; never rewrite the user's message.
        if text.hasSuffix("<|im_start|>assistant\n<think>\n") { return text + "\n</think>\n\n" }
        if text.hasSuffix("<|im_start|>assistant\n") { return text + "<think>\n\n</think>\n\n" }
        return text
    }
}
