import Foundation

enum LocalAIWire {
    static func models(_ data: Data) throws -> [String] {
        struct Model: Decodable { let id: String }
        struct ListResponse: Decodable { let data: [Model] }
        let rows = try JSONDecoder().decode(ListResponse.self, from: data).data
        return Set(rows.map(\.id).filter { !$0.isEmpty }).sorted()
    }

    static func body(model: String, text: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "model": model, "messages": [["role": "user", "content": text]],
            "stream": true, "max_tokens": 1024
        ])
    }

    struct Stream {
        private struct Delta: Decodable { let content: String? }
        private struct Choice: Decodable { let delta: Delta?; let finish_reason: String? }
        private struct Chunk: Decodable { let choices: [Choice] }
        private(set) var text = ""
        private(set) var finished = false
        private(set) var truncated = false

        mutating func receive(_ line: String) throws {
            guard !finished, line.hasPrefix("data:") else { return }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
            if payload == "[DONE]" {
                finished = true
                return
            }
            let chunk = try JSONDecoder().decode(Chunk.self, from: Data(payload.utf8))
            if let choice = chunk.choices.first {
                if choice.finish_reason == "length" { truncated = true }
                text += choice.delta?.content ?? ""
            }
        }
    }
}
