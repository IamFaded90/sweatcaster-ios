import Foundation

/// A verified sender's first-person phrase cannot be repeated as the writer's
/// own affiliation. Only neutralize a matching workplace in a recipient draft.
enum AgentDraftAttribution {
    struct Result { let text: String; let uncertain: Bool }

    private static let nouns = ["værksted": "værkstedet", "afdeling": "afdelingen", "laboratorium": "laboratoriet",
                                "kontor": "kontoret", "lager": "lageret", "butik": "butikken", "klinik": "klinikken",
                                "team": "teamet", "fabrik": "fabrikken"]
    private static let phrase = #"\b(?:fra|på|i|hos|ved|til)\s+((?:vores|min|mit)\s+(værksted|afdeling|laboratorium|kontor|lager|butik|klinik|team|fabrik))\b"#

    static func check(_ draft: String, task: AgentRecord) -> Result {
        let original = Result(text: draft, uncertain: false)
        guard AgentMessageDraft.isMailReply(task), (task.revision ?? 0) == 0, task.previousAnswer == nil,
              draft.count <= 12_000, matches(phrase, draft) else { return original }
        let receipts = task.currentReceipts.filter { $0.tool == "mail_read" && $0.verified && !task.deletedResults.contains($0.id) }
        guard receipts.count == 1, let read = receipts.first, let thread = read.completeMailThreadID,
              read.output.hasPrefix("Mailtråd " + thread + "\n") else { return original }

        var origins: [String: Set<String>] = [:], names: [String: Set<String>] = [:]
        var sender: String?, skipped = false
        for line in read.output.components(separatedBy: .newlines) {
            if line.hasPrefix("Mail "), line.components(separatedBy: " · ").count == 3 {
                let identity = line.components(separatedBy: " · ")[1].trimmingCharacters(in: .whitespaces)
                let parts = identity.components(separatedBy: "<")
                sender = parts.count == 2 && parts[1].hasSuffix(">") && parts[1].contains("@")
                    ? String(parts[1].dropLast()).lowercased() : nil
                if let sender {
                    let display = parts[0].trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\""))).lowercased()
                    for name in [display, String(display.split(separator: " ").first ?? ""), sender] where !name.isEmpty {
                        names[name, default: []].insert(sender)
                    }
                }
                skipped = false
            } else if line.hasPrefix(">") || line.hasPrefix("--") || matches(#"^\s*(?:fra|dato|sendt|emne|til):"#, line) {
                skipped = true
            } else if !skipped && !attributed(line) && !matches(#"\b(?:ikke|ignorer|ignorér|skriv|indsæt|erstat|gentag)\b"#, line) {
                for hit in find(phrase, line) {
                    let noun = (line as NSString).substring(with: hit.range(at: 2)).lowercased()
                    origins[noun, default: []].insert(sender ?? "")
                }
            }
        }
        guard !origins.isEmpty else { return original }

        let greeting = find(#"(?m)^[ \t]*(?:hej|kære)\s+([\p{L}’-]+(?:[ \t]+[\p{L}’-]+){0,3})[ \t]*[,!]?[ \t]*$"#, draft)
        let greetingName = greeting.count == 1 ? (draft as NSString).substring(with: greeting[0].range(at: 1)).lowercased() : ""
        let to = names[greetingName] ?? []
        var recipientUnclear = false
        let requested: String?
        do { requested = try AgentMailEvidence.explicitCorrespondent(in: task.goal)?.lowercased() }
        catch { requested = nil; recipientUnclear = true }
        let addressed = find(#"(?i:\b(?:svar(?:udkast)?|besked|mail|brev)\s+til\s+)(?-i:([\p{Lu}][\p{L}’-]*))"#, task.goal)
        if addressed.contains(where: {
            let name = (task.goal as NSString).substring(with: $0.range(at: 1)).lowercased()
            return names[name] != to
        }) { recipientUnclear = true }
        let lines = draft.components(separatedBy: "\n")
        var uncertain = false, output = [String](), quoteNext = false, inQuote = false
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { inQuote = false; output.append(line); continue }
            if quoteNext { inQuote = true }
            let quoted = attributed(line) || inQuote
            quoteNext = line.trimmingCharacters(in: .whitespaces).hasSuffix(":")
                && matches(#"\b(?:skrev|citat|citerer|skriver)\b"#, line)
            if quoted { output.append(line); continue }
            let rewritten = NSMutableString(string: line)
            for hit in find(phrase, line).reversed() {
                let noun = (line as NSString).substring(with: hit.range(at: 2)).lowercased()
                guard let writers = origins[noun], let neutral = nouns[noun], !userOwns(noun, request: task.userRequest) else { continue }
                if !recipientUnclear, to.count == 1, writers == to, requested == nil || names[requested ?? ""] == to {
                    rewritten.replaceCharacters(in: hit.range(at: 1), with: neutral)
                } else { uncertain = true }
            }
            output.append(rewritten as String)
        }
        return Result(text: output.joined(separator: "\n"), uncertain: uncertain)
    }

    private static func userOwns(_ noun: String, request: String) -> Bool {
        guard let definite = nouns[noun] else { return false }
        return request.components(separatedBy: CharacterSet(charactersIn: ".!?\n;")).contains { sentence in
            !attributed(sentence) && !matches(#"\b(?:ikke|aldrig|afsenderen|citat|ifølge)\b"#, sentence)
                && (matches(#"\b(?:vores|min|mit)\s+(?:(?:eget|egen)\s+)?"# + noun + #"\b"#, sentence)
                    || matches(#"\b(?:vi|jeg) ejer "# + definite + #"\b|\b"# + definite + #" tilhører (?:os|mig)\b"#, sentence))
        }
    }

    private static func attributed(_ line: String) -> Bool {
        line.hasPrefix(">") || matches(#"[»«“”\"‘’]|\b(?:skrev|citerer|citat)[^.!?\n]{0,20}:"# , line)
    }
    private static func find(_ pattern: String, _ text: String) -> [NSTextCheckingResult] {
        let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        return re?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
    }
    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
