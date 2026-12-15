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

    // Kilde/Agent.swift Stream separates commentary from answers. GGUF instead
    // provides cumulative snapshots, so never publish the start of a hidden span.
    private static let thoughts = [("<think>", "</think>"), ("<thinking>", "</thinking>"),
                                   ("<reasoning>", "</reasoning>"), ("<analysis>", "</analysis>")]
    private static let controls = [("<tool_call>", "</tool_call>"), ("<tool_response>", "</tool_response>"),
                                   ("<|tool_call|>", "<|/tool_call|>"), ("<|tool_response|>", "<|/tool_response|>")]
    private static let stops = ["<|im_end|>", "<|endoftext|>", "<|im_start|>"]
    private static let markers = (thoughts + controls).flatMap { [$0.0, $0.1] } + stops

    static func removingEmptyThinkingPrefix(_ reply: String, streaming: Bool, task: Bool = false) -> String {
        let first = reply.first(where: { !$0.isWhitespace })
        if first != "<", task || (first != "{" && first != "[" && !reply.contains("<")) {
            return reply
        }
        var rest = reply[...]
        var visible = ""
        var hidden: [String] = []
        let blocks = task ? thoughts : thoughts + controls

        while !rest.isEmpty {
            // Keep the task protocol byte-for-byte, including malformed mixed
            // proposals. Only the agent loop may validate or dispatch them.
            if hidden.isEmpty && visible.isEmpty {
                let body = rest.drop(while: \.isWhitespace)
                if task {
                    let head = body.prefix(16).lowercased()
                    if head.first == "<", thoughts.contains(where: { $0.0.hasPrefix(head) && head != $0.0 }) {
                        return ""
                    }
                    if !thoughts.contains(where: { head.hasPrefix($0.0) }) { return String(rest) }
                }
                if body.first == "{" || body.first == "[" {
                    if let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) {
                        return isControlCall(json) ? "" : String(rest)
                    }
                    // Delay an ambiguous partial JSON object, not Markdown links.
                    let head = body.drop(while: { $0.isWhitespace || $0 == "[" })
                    if streaming && (head.first == "{" || head.isEmpty) { return "" }
                    if body.range(of: #"^\[?\s*\{\s*"(?:tool|tool_calls|arguments)"\s*:"#,
                                  options: .regularExpression) != nil { return "" }
                }
                if body.hasPrefix("<|im_start|>assistant\n") {
                    rest = body.dropFirst("<|im_start|>assistant\n".count)
                    continue
                }
            }

            // Preserve literal examples in code spans and fenced code blocks.
            if hidden.isEmpty && (rest.first == "`" || rest.hasPrefix("~~~")) {
                let delimiter = rest.prefix(while: { $0 == rest.first })
                let code = rest.dropFirst(delimiter.count)
                guard let end = code.range(of: String(delimiter)) else { return visible + String(rest) }
                visible += rest[..<end.upperBound]
                rest = rest[end.upperBound...]
                continue
            }
            if rest.first == "<" {
                let token = rest.prefix(24).lowercased()
                if let close = hidden.last, token.hasPrefix(close) {
                    hidden.removeLast()
                    rest = rest.dropFirst(close.count)
                    if hidden.isEmpty && visible.isEmpty { rest = rest.drop(while: \.isWhitespace) }
                    continue
                }
                if let (open, close) = blocks.first(where: { token.hasPrefix($0.0) }) {
                    if hidden.isEmpty && visible.allSatisfy(\.isWhitespace) { visible = "" }
                    if !visible.isEmpty && hidden.isEmpty && token.hasPrefix(open + close) {
                        visible += rest.prefix(open.count + close.count)
                        rest = rest.dropFirst(open.count + close.count)
                    } else {
                        hidden.append(close)
                        rest = rest.dropFirst(open.count)
                    }
                    continue
                }
                if hidden.isEmpty {
                    if stops.contains(where: { token.hasPrefix($0) }) || markers.contains(where: { $0.hasPrefix(token) }) {
                        break
                    }
                    if let match = blocks.first(where: { token.hasPrefix($0.1) }) {
                        rest = rest.dropFirst(match.1.count)
                        if visible.isEmpty { rest = rest.drop(while: \.isWhitespace) }
                        continue
                    }
                }
            }
            let character = rest.removeFirst()
            if hidden.isEmpty { visible.append(character) }
        }
        return visible
    }

    private static func isControlCall(_ json: Any) -> Bool {
        if let batch = json as? [[String: Any]] {
            return !batch.isEmpty && batch.allSatisfy { isControlCall($0) }
        }
        guard let fields = json as? [String: Any] else { return false }
        if let calls = fields["tool_calls"] as? [Any], !calls.isEmpty { return true }
        return (fields["tool"] is String && fields["input"] != nil) ||
               (fields["name"] is String && fields["arguments"] != nil)
    }

    static func nonThinkingPrompt(_ text: String) -> String {
        // The C API has no enable_thinking option. Close only the model's own
        // trailing assistant opening; never rewrite the user's message.
        if text.hasSuffix("<|im_start|>assistant\n<think>\n") { return text + "\n</think>\n\n" }
        if text.hasSuffix("<|im_start|>assistant\n") { return text + "<think>\n\n</think>\n\n" }
        return text
    }
}
