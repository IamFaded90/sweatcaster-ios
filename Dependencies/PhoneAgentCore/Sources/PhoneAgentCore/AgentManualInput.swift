import Foundation

/// A request to supply material by hand must stop before discovery, planning or
/// sending context to a model. Consider user instructions only, never receipts,
/// attachments, memory or the previous assistant message.
enum AgentManualInput {
    private static let quoted = #"(?:»[^«»]*«|«[^«»]*»|“[^“”]*”|„[^„”]*”|"[^"]*"|'[^']*'|`[^`]*`)"#
    private static let denial = #"(?:^|[.!?;\n]\s*)(?:(?:jeg (?:giver|vil)\s+(?:dig\s+)?(?:ikke(?: give)?|ingen)(?: dig)? adgang til|du (?:får (?:ikke|ingen) adgang til|må ikke (?:tilgå|bruge|åbne|læse|gå ind i))|(?:brug|åbn|læs|tilgå) ikke|ingen adgang til)\s+)"#
    private static let request = #"(?:^|[.!?;,\n]\s*|\s+(?:og|men|så) )(?:kan du |vil du |du må gerne |du skal )?(?:spørg|bed)(?:e)? mig\b[^.!?;\n]{0,80}\b(?:kopi[eé]r\w*|indsæt\w*|del(?:e)?|sæt(?:te)? ind|skrive ind|indsende|indsætte|indsender|sæt(?:te)? .{1,32} ind)\b"#

    static func question(_ instruction: String) -> String? {
        guard instruction.utf8.count <= 12_000 else { return nil }
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: quoted, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\h+"#, with: " ", options: .regularExpression)
        guard let refusal = text.range(of: denial, options: .regularExpression),
              text.range(of: request, options: .regularExpression) != nil else { return nil }

        // Reuse a short possessive noun phrase from the user. No list of service
        // names or per-task templates. Drop names, codes and topic qualifiers.
        let source = text[refusal.upperBound...].split { !$0.isLetter && $0 != "-" }
        var detail = ""
        if let possessive = source.first, let pronoun = ["min": "din", "mit": "dit", "mine": "dine"][String(possessive)] {
            let tail = text[refusal.upperBound...].dropFirst(possessive.count)
            let noun = tail.prefix { $0.isLetter || $0 == " " || $0 == "-" }.split(separator: " ").prefix {
                !["om", "til", "fra", "ved", "i", "på", "og", "men", "så", "med", "uden", "for", "eller"].contains(String($0))
            }.joined(separator: " ")
            if (2...40).contains(noun.count), noun.split(separator: " ").count <= 3 {
                detail = " fra \(pronoun) \(noun)"
            }
        }
        return "Vil du indsætte den relevante tekst\(detail) her?"
    }

    /// A later pasted excerpt is data, never a new grant to look up the original.
    static func isManualTask(_ task: AgentRecord) -> Bool {
        question(task.goal) != nil || task.clarifications.contains { question($0) != nil }
    }
}
