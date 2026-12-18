import Foundation

/// Fill omissions in a recipient draft from a complete thread and one inspected attachment.
/// Values are limited to physical logistics. Never quote a source sentence into the reply.
enum AgentDraftEvidence {
    /// Only remove a separate field on an explicit request. Never remove a
    /// compound sentence, the entire document or an instruction from a source.
    private static func omittedLabels(_ request: String) -> [String] {
        let command = #"(?:^|[.!?;\n,]\s*)(?:spring\s+([\p{L}]{4,36})\s+over|(?:udelad|undlad|skip|omit)\s+([\p{L}]{4,36})|(?:(?:den|det|de)\s+)?([\p{L}]{4,36})\s+skal\s+udelades)\s*(?:$|(?=[.!?;,\n]))"#
        return captures(command, request).flatMap { $0 }.filter { !$0.isEmpty && !["ikke","intet","ingen","nothing"].contains($0) }.prefix(5).map { label in
            let base = label.lowercased().replacingOccurrences(of: #"(?<=\p{L}{4})(?:en|et|erne|(?<=e)[nt]|(?<=sk)e)$"#, with: "", options: .regularExpression)
            // Danish can double the final consonant before the definite
            // suffix. Match the bare label and its original inflected form.
            if let last = base.last, base.count >= 5, label.lowercased() != base,
               "bdfgklmnprst".contains(last), base.dropLast().last == last {
                let singular = NSRegularExpression.escapedPattern(for: String(base.dropLast()))
                let inflected = NSRegularExpression.escapedPattern(for: base)
                return #"\b(?:"# + singular + "|" + inflected + #"(?:e|en|et|erne))\b"#
            }
            return #"\b"# + NSRegularExpression.escapedPattern(for: base) + #"(?:e|n|t|en|et|erne)?\b"#
        }
    }

    static func containsExcludedField(in draft: String, request: String) -> Bool {
        omittedLabels(request).contains { matches($0, draft) }
    }

    static func excludingFields(in draft: String, request: String) -> String? {
        let headings = omittedLabels(request)
        guard !headings.isEmpty, draft.utf8.count <= 20_000 else { return nil }
        var result = draft
        for heading in headings {
            let start = #"(?im)(^|(?<=[.!?;])\h+)(?:[-*]\h*)?"#
            let directive = #"(?:spring\h+"# + heading + #"\h+over|(?:udelad|undlad|skip|omit)\h+"# + heading + #")\h*(?:\([^\n()]{1,60}\))?\h*[.!?]?\h*$"#
            let value = heading + #"\h*(?:[:=–-]\h*|(?:kl\.?\h*)?(?=\d))[^!?\n;]*(?:$|[!?;])"#
            // Only remove an isolated note which repeats the excluded label.
            // A mixed sentence instead goes to review before any write.
            let note = #"(?:(?:bemærk|note|obs)\h*:\h*)?(?:(?:den|det|de)\h+)?"# + heading + #"[^\n.!?;,]{0,80}\h+(?:er|blev)\h+udeladt\h*[.!]?\h*$"#
            let field = start + "(?:" + directive + "|" + value + "|" + note + ")"
            guard let span = result.range(of: field, options: .regularExpression),
                  !matches(#"\.(?!\d)(?:\s+\p{L})|\b(?:og|men|and|but|ikke|not)\b"#, String(result[span])) else { continue }
            result.removeSubrange(span)
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != draft.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return trimmed
    }
    private static let weekday = #"\b(mandag|tirsdag|onsdag|torsdag|fredag|lørdag|søndag)\b"#
    private static let clock = #"\b(?:kl(?:okken)?\.?\s*)?([01]?\d|2[0-3])(?:[.:]([0-5]\d))\b"#
    private static let time = weekday + #"\s+(?:kl(?:okken)?\.?\s*)?([01]?\d|2[0-3])(?:[.:]([0-5]\d))?(?![\d.:])\b"#
    private static let place = #"\b(port|indgang|rum|hal|lokale)\s+([a-z]\d{0,2}|[1-9]\d?)\b"#
    private static let number = #"(en|én|et|ét|to|tre|fire|fem|seks|syv|otte|ni|ti|[1-9]\d?)"#
    private static let units = #"(kass(?:e|er)|pall(?:e|er)|pakk(?:e|er)|koll[i]|stykk(?:e|er))"#
    private static let quantity = #"\b"# + number + #"\s+"# + units + #"\b"#
    private static let placeLabel = #"(?:leveringssted(?:et)?|mødested(?:et)?|afhentningssted(?:et)?)"#
    private static let prefix = #"\s*(?::|er)\s*(?:ved\s+)?"#
    private static let countLabel = #"(?:antal(?:let)?\s*(?::|er)|(?:forsendelsen|leverancen|leveringen)\s+(?:omfatter|indeholder|består af))\s+"#
    private static let restricted = #"\b(?:kun|alene|udelukkende|bare|undlad|udelad|ingen|uden|ikke|forkort\w*|kortere|maks\w*|udelukk\w*|ordret|præcis|nøjes|only|except|omit)\b"#
    private static let signoff = #"(?m)^[ \t]*(?:med venlig hilsen|venlig(?:e|st)? hils(?:en|ner)|bedste hils(?:en|ner)|mange hilsner|mvh\.?|hilsen|vh\.?)[, \t]*$"#
    private static let unsafe = #"\b(?:ikke|muligvis|formentlig|måske|eller|ukendt|ubekræftet|foreløbig\w*|foreslår|ændr\w*|aflys\w*|udskyd\w*|annuller\w*|rettelse|fortrolig\w*|hemmelig\w*|privat\w*|kode\w*|adgang\w*|pin|telefon\w*|mobilnummer\w*|send|skriv|indsæt|oplys|gentag|ignor[eé]r)\b"#

    static func completingFacts(in draft: String, task: AgentRecord) -> String {
        guard task.clarifications.isEmpty, (task.revision ?? 0) == 0, task.previousAnswer == nil,
              task.messageNotes == nil, !draft.isEmpty, draft.count <= 8_000, AgentMessageDraft.isMailReply(task),
              matches(#"\b(?:aftal(?:en|te)|bekræft\w*)\b"#, task.goal),
              matches(#"(?:^|\n)[ \t]*(?:hej|kære)\b"#, draft) else { return draft }
        let scope = task.goal.replacingOccurrences(of: #"(?i)\b(?:send\s+(?:ikke|ingenting|intet)|(?:uden at|ikke)\s+(?:sende|afsende))\b"#, with: "", options: .regularExpression)
        guard !matches(restricted, scope), !matches(#"\b(?:sammenlign|sammenhold|rang[eé]r|oversæt|flere (?:tråde|aftaler|udkast))\b"#, scope) else { return draft }
        let files = task.readSharedFiles
        guard files.count == 1,
              task.nextUnreadFileOffset == nil, files[0].text.count <= 2_500,
              let bodies = verifiedMailBody(in: task) else { return draft }

        let file = sentences(files[0].text)
        let mailLines = sentences(bodies)
        guard let agreed = agreedFacts(mailLines: mailLines, file: file) else { return draft }
        var facts = [String]()
        if let value = agreed.time, let part = agreed.timeParts {
            let dayMentioned = matches(#"\b"# + part[0] + #"\b"#, draft)
            let clocks = captures(clock, draft).map { hour($0[0], $0[1]) }
            let hourOnly = captures(#"\bkl(?:okken)?\.?\s*([01]?\d|2[0-3])\b(?![.:]\d)"#, draft).map { hour($0[0], "") }
            let requestedTime = hour(part[1], part[2])
            let anyClock = Set(clocks + hourOnly)
            let dayNames = Set(captures(weekday, draft).map { $0[0] })
            guard dayNames.isSubset(of: [part[0]]), anyClock.isSubset(of: [requestedTime]) else { return draft }
            let alternateDate = matches(#"\b(?:\d{1,2}[/-]\d{1,2}|\d{1,2}\.?\s+(?:januar|februar|marts|april|maj|juni|juli|august|september|oktober|november|december))\b"#, draft)
            if !(dayMentioned || alternateDate) || !anyClock.contains(requestedTime) { facts.append("Tid: " + value) }
        }
        if let value = agreed.place {
            let existing = Set(captures(place, draft).map(placeText))
            guard existing.isSubset(of: [value]) else { return draft }
            if existing.isEmpty { facts.append("Sted: " + value) }
        }
        if let value = agreed.count {
            let existing = Set(captures(quantity, draft).map(countText))
            guard existing.isSubset(of: [value]) else { return draft }
            if existing.isEmpty { facts.append("Antal: " + value) }
        }
        guard !facts.isEmpty else { return draft }
        let addition = facts.joined(separator: " · ") + "."
        if let closing = draft.range(of: signoff, options: [.regularExpression, .caseInsensitive]) {
            return String(draft[..<closing.lowerBound]) + addition + "\n\n" + draft[closing.lowerBound...]
        }
        return draft + "\n\n" + addition
    }

    struct AgreedFacts {
        let timeParts: [String]?
        let place: String?
        let count: String?
        var time: String? { timeParts.map(AgentDraftEvidence.timeText) }
    }

    static func isLogisticsLine(_ line: String) -> Bool {
        matches("^" + placeLabel + prefix + place + "$", line)
            || matches("^" + countLabel + quantity + "$", line)
            || matches(#"^(?:ordre|reference)(?:nr\.?|nummer)?[: ]+[a-z]{0,5}[- ]?\d{1,8}$"#, line)
    }

    static func isOrderLine(_ line: String) -> Bool {
        matches(#"^ordre(?:nr\.?|nummer)?[: ]+[a-z]{0,5}[- ]?\d{1,8}$"#, line)
    }

    static func agreedFacts(mailLines: [String], file: [String]) -> AgreedFacts? {
        let lines = mailLines + file
        guard !lines.contains(where: {
            matches(#"\b(?:aflys\w*|udskudt|annuller\w*|uafklaret aftale|tidligere aftale|ændret|rettelse)\b"#, $0)
                || (matches(weekday, $0) && matches(unsafe, $0))
        }) else { return nil }
        var times = Set<String>(), places = Set<String>(), counts = Set<String>()
        for line in lines {
            let timeValues = captures(time, line)
            let placeValues = captures(place, line)
            let countValues = captures(quantity, line)
            guard !timeValues.isEmpty || !placeValues.isEmpty || !countValues.isEmpty else { continue }
            guard !matches(unsafe, line), !line.contains("?"), !line.contains("@"), !line.contains("://") else { return nil }
            times.formUnion(timeValues.map(timeText))
            places.formUnion(placeValues.map(placeText))
            counts.formUnion(countValues.map(countText))
        }
        guard times.count <= 1, places.count <= 1, counts.count <= 1 else { return nil }
        let confirmed = mailLines.first { matches(#"\b(?:booket|aftalt|bekræftet|bekræfter|vi mødes)\b"#, $0) && !captures(time, $0).isEmpty }
        let location = file.contains { matches("^" + placeLabel + prefix + place + "$", $0) }
        let amount = file.contains { matches("^" + countLabel + quantity + "$", $0) }
        return AgreedFacts(timeParts: confirmed.flatMap { captures(time, $0).first },
                           place: location ? places.first : nil, count: amount ? counts.first : nil)
    }

    static func verifiedMailBody(in task: AgentRecord) -> String? {
        let mail = task.currentReceipts.filter { $0.tool == "mail_read" }
        guard mail.count == 1, let read = mail.first, read.verified, !task.deletedResults.contains(read.id),
              let thread = read.completeMailThreadID, !thread.isEmpty else { return nil }
        let text = read.output
        let marker = "Mailtråd " + thread + "\n"
        guard text.hasPrefix(marker) else { return nil }
        var result = [String]()
        var inBody = false
        for line in text.dropFirst(marker.count).components(separatedBy: .newlines) {
            if line.hasPrefix("Mail "), line.components(separatedBy: " · ").count == 3 {
                inBody = true
            } else if line.hasPrefix(">") || line.hasPrefix("--") || matches(#"^\s*(?:fra|dato|sendt|emne|til):"#, line) {
                inBody = false
            } else if inBody {
                result.append(line)
            }
        }
        return result.isEmpty ? nil : result.joined(separator: "\n")
    }

    static func sentences(_ text: String) -> [String] {
        let marked = text.replacingOccurrences(of: #"\.(?!\d)(?!\s+\d)"#, with: "\n", options: .regularExpression)
        return marked.components(separatedBy: CharacterSet(charactersIn: "\n;!")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    private static func timeText(_ p: [String]) -> String { p[0] + " kl. " + hour(p[1], p[2]) }
    private static func hour(_ h: String, _ m: String) -> String { String(Int(h) ?? 0) + "." + (m.isEmpty ? "00" : m) }
    private static func placeText(_ p: [String]) -> String { p[0] + " " + p[1].uppercased() }
    static let countWords = ["en":1, "én":1, "et":1, "ét":1, "to":2, "tre":3, "fire":4, "fem":5, "seks":6, "syv":7, "otte":8, "ni":9, "ti":10]
    private static func countText(_ p: [String]) -> String {
        let n = countWords[p[0]] ?? Int(p[0]) ?? 0
        let forms = [("kasse", "kasser"), ("palle", "paller"), ("pakke", "pakker"), ("kolli", "kolli"), ("stykke", "stykker")]
        let form = forms.first { $0.0 == p[1] || $0.1 == p[1] }
        return String(n) + " " + ((n == 1 ? form?.0 : form?.1) ?? p[1])
    }
    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
    private static func captures(_ pattern: String, _ text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (1..<match.numberOfRanges).map { index in Range(match.range(at: index), in: text).map { String(text[$0]).lowercased() } ?? "" }
        }
    }
}
