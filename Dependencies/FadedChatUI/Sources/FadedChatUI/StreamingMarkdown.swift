import Foundation

/// Per-reply state. Retain the original bytes so a correction, deletion or a
/// split Unicode character can never be mistaken for an append. No disk cache.
struct StreamingMarkdown {
    struct Block: Identifiable, Equatable {
        let id: Int
        let text: String
    }

    private(set) var source = ""
    private(set) var settled: [Block] = []
    private var start = 0
    private var lineStart = 0
    private var fence: (marker: Character, width: Int)?
    private var keepTogether = false
    private var hasContent = false

    var blocks: [Block] {
        guard start < source.utf8.count else { return settled }
        return settled + [Block(id: start, text: String(decoding: source.utf8.dropFirst(start), as: UTF8.self))]
    }

    mutating func update(_ text: String) {
        let bytes = text.utf8
        if !bytes.starts(with: source.utf8) { self = Self() }
        let offset = source.utf8.count
        guard bytes.count != offset else { return }
        source = text
        // Inspect only newly completed lines. CRLF and unfinished fence lines
        // may arrive across separate updates. Offsets are measured in UTF-8.
        for (index, byte) in bytes.dropFirst(offset).enumerated() where byte == 10 {
            let end = offset + index + 1
            let line = String(decoding: bytes.dropFirst(lineStart).prefix(end - lineStart - 1), as: UTF8.self)
                .trimmingCharacters(in: .newlines)
            lineStart = end
            if boundary(after: line) {
                let part = String(decoding: bytes.dropFirst(start).prefix(end - start), as: UTF8.self)
                settled.append(Block(id: start, text: part))
                start = end
                hasContent = false
            }
        }
    }

    /// Only split at a blank line outside a fence. Keep compound Markdown
    /// such as loose lists and reference definitions intact through the rest
    /// of the stream. The completed reply always uses one full document.
    private mutating func boundary(after line: String) -> Bool {
        guard !keepTogether else { return false }
        let indent = line.prefix { $0 == " " }.count
        let content = line.dropFirst(indent)
        let run = content.prefix { $0 == content.first }
        let after = content.dropFirst(run.count)
        if let open = fence {
            if indent <= 3, run.first == open.marker, run.count >= open.width, after.allSatisfy(\.isWhitespace) {
                fence = nil
            }
            return false
        }
        if content.allSatisfy(\.isWhitespace) { return hasContent }
        hasContent = true
        if indent <= 3, run.count >= 3, let marker = run.first,
           marker == "~" || (marker == "\u{60}" && !after.contains("\u{60}")) {
            fence = (marker, run.count)
            return false
        }
        let token = content.prefix { !$0.isWhitespace }
        let bullet = token == "-" || token == "+" || token == "*"
        let numbered = (2...10).contains(token.count) && (token.last == "." || token.last == ")") &&
            token.dropLast().allSatisfy { $0.isASCII && $0.isNumber }
        keepTogether = indent >= 4 || content.first == "\t" || content.first == ">" ||
            content.first == "<" || bullet || numbered || content.contains("][") ||
            (content.first == "[" && content.contains("]:"))
        return false
    }
}
