import Foundation

/// A provider that stopped at its output limit must discard the entire fragment,
/// even if a syntactically valid object happened to end on that token.
public enum PhoneAgentGenerationError: Error, Sendable {
    case truncated
}

/// Reject ambiguous model control data before Foundation collapses duplicate
/// dictionary keys. Domain validation and authorization still run separately.
enum AgentActionValidation {
    static func object(_ raw: String) -> [String: Any]? {
        guard raw.utf8.count <= 32_000 else { return nil }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            guard let first = text.firstIndex(where: \.isNewline),
                  ["```", "```json"].contains(text[..<first].lowercased()), text.hasSuffix("```") else { return nil }
            text = String(text[text.index(after: first)...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard text.first == "{", text.last == "}" else { return nil }
        return container(text) as? [String: Any]
    }

    /// Check nested objects as well as arrays, including stringified tool
    /// arguments. Only keys are decoded here. Foundation validates JSON syntax.
    static func container(_ text: String) -> Any? {
        guard text.utf8.count <= 32_000 else { return nil }
        let bytes = Array(text.utf8)
        var keys: [Set<String>] = []
        var index = 0
        var last: UInt8?
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            switch byte {
            case 32, 9, 10, 13: continue
            case 123, 91: // { [
                guard keys.count < 32 else { return nil }
                keys.append([])
            case 125, 93: // } ]
                guard last != 44, !keys.isEmpty else { return nil } // reject trailing commas
                keys.removeLast()
            case 34: // string
                let start = index - 1
                while index < bytes.count && bytes[index] != 34 {
                    if bytes[index] == 92 { index += 1 }
                    index += 1
                }
                guard index < bytes.count else { return nil }
                index += 1
                let end = index
                while index < bytes.count, [32, 9, 10, 13].contains(bytes[index]) { index += 1 }
                if index < bytes.count, bytes[index] == 58 {
                    guard !keys.isEmpty,
                          let key = try? JSONDecoder().decode(String.self, from: Data(bytes[start..<end])),
                          keys[keys.count - 1].insert(key).inserted else { return nil }
                }
            default: break
            }
            last = byte
        }
        guard keys.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(bytes))
    }
}
