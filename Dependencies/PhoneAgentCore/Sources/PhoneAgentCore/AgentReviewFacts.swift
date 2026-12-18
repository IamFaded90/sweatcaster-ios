import Foundation

/// SwiftKilde/SelectedWork.finishCheckPrompt keeps requirements distinct from
/// observations. Only complete verified input can settle a disputed fact. A
/// value present in both texts alone proves neither its role nor completeness.
struct AgentReviewFacts {
    let source: String
    let retained: String
    let requested: String

    init?(_ task: AgentRecord) {
        guard task.clarifications.isEmpty, (task.revision ?? 0) == 0,
              task.previousAnswer == nil, !task.hasUncertainChange,
              task.cloudProvider == nil, task.photoInput == nil, task.editKind == nil,
              task.isSharedExcerpt != true, task.messageNotes == nil,
              task.goal.utf8.count <= 1000, task.context.utf8.count <= 2000,
              task.hasSharedFile == true, task.filePassageIndex?.count == 1,
              task.nextUnreadFileOffset == nil, task.currentReceipts.count == 1,
              let receipt = task.currentReceipts.first, receipt.tool == "source_read",
              receipt.verified, !receipt.changesData, !task.deletedResults.contains(receipt.id),
              task.calls.contains(where: { $0.id == receipt.id && $0.tool == receipt.tool && $0.input == "0" }),
              (try? AgentSourceAccess.attachment(task.context, input: "0")) == receipt.output,
              let file = task.readSharedFiles.first, !file.text.isEmpty else { return nil }
        source = file.text
        requested = task.goal
        retained = AgentDraftEvidence.excludingFields(in: file.text, request: task.goal) ?? file.text
    }

    /// Keep compound values whole. 17.30 is not the same fact as 17 or 30.
    /// No locale guesses, rounding, date conversion or elapsed-time estimates.
    private static func values(_ text: String) -> [String] {
        let pattern = #"(?<![\p{L}\d])[-+−]?\d+(?:[.,:/-]\d+)*(?:\h?%)?(?![\p{L}\d])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            guard let span = Range($0.range, in: text) else { return nil }
            return String(text[span])
        }
    }

    /// Only a hint for the model. Never mark a claim verified by matching
    /// numbers across unrelated rows, or treat a clipped chunk as a full file.
    func reviewHint(_ candidate: String) -> String {
        guard candidate.utf8.count <= 2000 else { return "" }
        let facts = Set(Self.values(retained))
        let found = Set(Self.values(candidate)).intersection(facts).sorted()
        let omitted = Set(Self.values(source)).subtracting(facts)
        var lines = [String]()
        if !found.isEmpty {
            lines.append("Disse værdier står i både kilde og udkast: " + found.prefix(8).joined(separator: ", ") + ". Kontrollér deres betydning og enheder.")
        }
        if !omitted.isEmpty {
            lines.append("Kræv ikke værdier fra fravalgte felter: " + omitted.sorted().prefix(6).joined(separator: ", ") + ".")
        }
        return lines.isEmpty ? "" : "\n" + lines.joined(separator: " ")
    }

    /// Short, literal notes with an explicit omission can be checked without
    /// another model call. Require exact retained wording, a single numeric
    /// fact and coverage of all requested fields. Ambiguity goes to review.
    func matchesLiteralNote(_ candidate: String) -> Bool {
        guard retained != source, retained.utf8.count <= 260,
              retained.utf8.elementsEqual(candidate.utf8),
              !AgentDraftEvidence.containsExcludedField(in: retained, request: requested),
              !retained.contains(where: \.isNewline), !requested.contains(where: \.isNumber),
              retained.range(of: #"^[\p{L}\p{M} \d,.:/-]+$"#, options: .regularExpression) != nil,
              retained.range(of: #"(?i)\b(?:send|skriv|kald|ignor[eé]r|udfør|slet|opret|gem|læs|ikke|eller|måske|før|efter|foreløbig\w*|ændr\w*|aflys\w*|tidligere|muligvis|ukendt|system|ignore|delete|call|execute|write|save)\b"#, options: .regularExpression) == nil,
              AgentDraftEvidence.sentences(retained).filter({ !$0.isEmpty }).count == 1,
              Self.values(retained).count == 1 else { return false }

        // Do not infer the meaning of arbitrary user instructions. Strip only
        // standalone exclusion clauses recognized by the shared draft filter.
        let clauses = requested.components(separatedBy: CharacterSet(charactersIn: ".!?\n;,"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let positive = clauses.filter {
            $0.range(of: #"(?i)^(?:spring \p{L}+ over|(?:udelad|undlad|skip|omit) \p{L}+)$"#, options: .regularExpression) == nil
        }
        guard positive.count == 1, clauses.count == 2, let instructions = positive.first else { return false }
        let framing: Set<String> = ["brug","læs","fra","ud","af","i","min","mit","den","det","delte","vedhæftede","fil","filen","bilag","bilaget","og","samt","gem","lav","opret","skriv","en","et","note","notat","dokument","med","som","dens","dets","på"]
        let fields = instructions.lowercased().split { !$0.isLetter }.map(String.init).filter { !framing.contains($0) }
        let tokens = retained.split { !$0.isLetter }.map(String.init)
        let words = Set(tokens.map { $0.lowercased() })
        let hasName = tokens.dropFirst().contains(where: { $0.first?.isUppercase == true })
        let hasClock = retained.range(of: #"(?<![\d./])(?:[01]?\d|2[0-3])[.:][0-5]\d(?!\d|[./]\d)"#, options: .regularExpression) != nil
        let start = !words.isDisjoint(with: ["start","starter","begynder","starttid","starttidspunkt"])
        guard !fields.isEmpty else { return false }
        var numericFields = 0
        for field in fields {
            switch field {
            case "titel", "navn":
                guard hasName else { return false }
            case "start", "starttid", "starttidspunkt":
                guard start, hasClock else { return false }
                numericFields += 1
            case "klokkeslæt", "tidspunkt":
                guard hasClock, start || words.contains("kl") || words.contains("klokken") else { return false }
                numericFields += 1
            case "dato","antal","beløb","pris","vægt","længde":
                guard words.contains(field) else { return false }
                numericFields += 1
            default:
                // A possessive identifies the source subject. Any other
                // extra word may impose an additional requirement.
                guard field.hasSuffix("s"), words.contains(String(field.dropLast())) else { return false }
            }
        }
        return numericFields == 1
    }
}
