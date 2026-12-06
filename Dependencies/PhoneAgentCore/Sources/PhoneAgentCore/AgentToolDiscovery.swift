import Foundation

/// On-demand descriptions of the SAME approved MCP tools. No registry, install or new permission.
public enum AgentToolDiscovery {
    public static let spec = AgentToolSpec("tool_help", "Læs argumenter til op til seks tilgængelige værktøjer. input: navne adskilt af komma, fx calculator,document_create.")
    public static func names(_ input: String, allowed: [AgentToolSpec]) throws -> [String] {
        let names = (try? JSONDecoder().decode([String].self, from: Data(input.utf8))) ?? input.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard (1...6).contains(names.count), names.allSatisfy({ name in name != spec.name && allowed.contains(where: { $0.name == name }) }) else {
            throw PhoneAgentError.invalid("Vælg højst seks navne fra de tilgængelige værktøjer. Det giver ingen ny adgang.")
        }
        return names
    }
    public static func describe(_ input: String, allowed: [AgentToolSpec]) throws -> String {
        try names(input, allowed: allowed).compactMap { name in allowed.first(where: { $0.name == name }).map { name + ": " + $0.summary } }.joined(separator:"\n")
    }
}
