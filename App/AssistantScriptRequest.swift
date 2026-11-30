import Foundation

struct AssistantScriptRequest: Codable, Equatable {
    let name: String
    let code: String
    let fileID: UUID?
    let input: String?
    static func decode(_ text: String) throws -> Self {
        guard text.utf8.count <= 12_000, let data = text.data(using: .utf8) else { throw LocalCode.Failure.invalid }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard !value.name.isEmpty, value.name.count <= 100, !value.name.contains("/"), !value.name.contains("\\"),
              !value.code.isEmpty, value.code.utf8.count <= 8_000,
              (value.input?.utf8.count ?? 0) <= 2_000, value.fileID == nil || value.input == nil else { throw LocalCode.Failure.invalid }
        return value
    }
    static func authorized(_ question: String) -> Bool {
        let words = Set(question.lowercased().split { !$0.isLetter }.map(String.init))
        return !words.isDisjoint(with: ["beregn", "udregn", "sortér", "sorter", "tæl", "konverter", "omdan", "analysér", "analyser", "csv", "json", "javascript", "calculate", "sort", "count", "convert"])
    }
}
