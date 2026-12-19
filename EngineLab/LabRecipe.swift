import Foundation

struct LabRecipe {
    let template: String
    private let slots: [(Range<String.Index>, String)]

    init(_ template: String) {
        self.template = template
        let matches = template.matches(of: #/\{\{([\p{L}][\p{L}\p{N} _-]{0,47})\}\}/#)
        slots = matches.map { ($0.range, String($0.output.1)) }
    }

    var fields: [String] {
        var seen = Set<String>()
        return slots.compactMap { seen.insert($0.1).inserted ? $0.1 : nil }
    }

    func fill(_ values: [String: String]) -> String? {
        var position = template.startIndex
        var result = ""
        for (range, name) in slots {
            guard let value = values[name], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            result += template[position..<range.lowerBound] + value
            position = range.upperBound
        }
        return result + template[position...]
    }
}
