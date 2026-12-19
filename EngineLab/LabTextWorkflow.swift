import Foundation

enum LabTextOperation: String, Codable, CaseIterable {
    case trim = "Fjern ydre mellemrum"
    case lines = "Fjern tomme linjer"
    case unique = "Fjern gentagne linjer"
    case sort = "Sortér linjer"

    func run(_ value: String) -> String {
        let rows = value.components(separatedBy: .newlines)
        switch self {
        case .trim: return value.trimmingCharacters(in: .whitespacesAndNewlines)
        case .lines: return rows.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n")
        case .unique:
            var seen = Set<String>()
            return rows.filter { seen.insert($0).inserted }.joined(separator: "\n")
        case .sort: return rows.sorted().joined(separator: "\n")
        }
    }
}

struct LabTextWorkflow: Codable, Identifiable {
    var id = UUID()
    var steps: [LabTextOperation]
    var purpose: String?
    var trigger: LabTextTrigger?

    func preview(event: LabTextTrigger, sample: String) -> [String]? {
        guard event == (trigger ?? .manual) else { return nil }
        return trace(sample)
    }

    func trace(_ input: String) -> [String] {
        var value = input
        return steps.map { value = $0.run(value); return value }
    }
    var isManual: Bool { (trigger ?? .manual) == .manual }
    func result(for input: String) -> String? {
        guard isManual, !steps.isEmpty else { return nil }
        return trace(input).last
    }
    func divergence(from other: Self, input: String) -> Int? {
        let a = trace(input), b = other.trace(input)
        return (0..<max(a.count,b.count)).first { i in
            i >= a.count || i >= b.count || a[i] != b[i]
        }
    }
}

enum LabTextTrigger: String, Codable, CaseIterable {
    case manual = "Manuel start"
    // Kept only so versions saved by older test builds remain readable.
    case text = "Ny tekst modtaget"

}
