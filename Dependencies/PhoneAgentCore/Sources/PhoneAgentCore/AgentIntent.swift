import Foundation

public enum AgentIntent {
    public static func requestsCardValuation(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(?:maks(?:imum)?bud|max(?:imum)? bid|salgspris(?:en|er|erne)?|(?:daterede|dokumenterede|bekræftede) salg|(?:højst|maksimalt) (?:give|byde|betale)|vurder\w*|værd(?:i(?:en)?)?|byde|hammerslag|solgt\w*|sold|worth|valuation|vurd[eé]r)\b"#, options: .regularExpression) != nil
    }
    public static func forbidsSavedArtifact(_ text: String) -> Bool {
        let value = text.lowercased()
        return value.range(of: #"\b(?:gem (?:den |det |filen |kladden )?ikke|ikke gem(?:me)?|lad være med at gemme|(?:vis|svar) kun (?:her|i chatten)|do not save|don't save)\b"#, options: .regularExpression) != nil
    }

    /// Corrections keep the user's storage choice until they explicitly change it.
    /// Source documents and tool output never participate in this decision.
    static func forbidsSavedArtifact(in task: AgentRecord) -> Bool {
        for instruction in ([task.goal] + task.clarifications).reversed() {
            if forbidsSavedArtifact(instruction) { return true }
            if needsSavedArtifact(instruction) { return false }
        }
        return false
    }
    /// A completion requirement, never a command route or a choice of tools.
    public static func needsSavedArtifact(_ text: String) -> Bool {
        let value = text.lowercased()
        let output = #"\b(?:gem|save)\b|\b(?:skriv|læg|lever|aflev[eé]r|giv|put|deliver|write)\b[^.!?\n]{0,80}\b(?:i|som|in|as) (?:en|et|a) (?:fil|dokument|file|document)\b|\b(?:skal bruge|vil have|want|need) (?:en |et |a )(?:fil|dokument|file|document) (?:med|der|with|containing)\b"#
        guard value.range(of: output, options: .regularExpression) != nil else { return false }
        return !forbidsSavedArtifact(text)
    }
    /// Conversation is allowed without receipts; actual operations never get that exemption.
    public static func needsEvidence(_ text: String) -> Bool {
        let value = text.lowercased()
        let words = Set(value.split { !$0.isLetter }.map(String.init))
        let actions: Set<String> = ["lav", "lave", "opret", "gem", "husk", "find", "søg", "undersøg", "planlæg", "beregn", "udregn", "analyser", "analysér", "læs", "hent", "slet", "flyt", "send", "skriv", "sorter", "sortér", "konverter", "påmind", "tjek", "create", "save", "remember", "find", "search", "calculate", "read", "send", "delete", "schedule", "check"]
        return !words.isDisjoint(with: actions) || !words.isDisjoint(with: ["proshop", "postnord", "maksbud", "salgspris", "pokémon", "pokemon"]) || value.contains("min kalender") || value.contains("mine aftaler") || value.contains("mine filer") || value.contains("min mail")
    }
    public static func publicQuery(_ query: String, original: String) -> Bool {
        func words(_ text: String) -> Set<String> { Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)) }
        return query.count <= 180 && !query.contains("@") && !query.contains(":\\") && !query.contains("sk-") &&
            !words(query).isEmpty && words(query).isSubset(of: words(original))
    }
    public static func publicQuery(_ query: String, task: AgentRecord) -> Bool {
        let last = task.receipts.last { $0.tool == "card_identity" && $0.verified }
        let identity = last.flatMap { receipt in
            task.deletedResults.contains(receipt.id) ? nil :
                (try? JSONDecoder().decode(CardSaleEvidence.Identity.self, from:Data(receipt.output.utf8)))?.terms
        } ?? ""
        return publicQuery(query, original:task.userRequest + " " + identity + " sold sales solgt DKK EUR USD GBP JPY exchange rate valutakurs Cardmarket eBay")
    }
    public static func claimsEffect(_ answer: String) -> Bool {
        let lower = answer.lowercased()
        return ["jeg har gemt", "jeg har sendt", "jeg har oprettet", "jeg har slettet", "jeg har booket", "jeg har flyttet", "i have saved", "i have sent", "i have created", "i have deleted"].contains(where: lower.contains)
    }
}
