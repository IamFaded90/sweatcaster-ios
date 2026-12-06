import Foundation

/// Repair one missing speech act without letting another generation rewrite facts,
/// names, numbers or qualifications in an otherwise usable recipient draft.
enum AgentDraftQuestion {
    static let missing = "Skriv et direkte spørgsmål eller en konkret anmodning til modtageren om den manglende information."
    static let relativeDeadline = #"\b(?:inden|før) (?:den )?(?:levering(?:en|sdagen)?|afsendelsen|afhentningen|mødet)\b"#
    private static let approval = #"\b(?:bliver|blive|skal) (?:endeligt )?godkend[te]\w*\b"#
    private static let missingFieldOpening = #"(?i)\b(?:vi|jeg) (?:mangler|savner) (?:stadig |endnu )?([\p{L}]{5,}(?:et|en|erne|ene))\b"#

    private static func sources(_ task: AgentRecord) -> String {
        ([task.userRequest] + task.receipts.filter {
            $0.verified && !task.deletedResults.contains($0.id) && ["mail_read", "source_read", "workspace_read"].contains($0.tool)
        }.map(\.output)).joined(separator: "\n")
    }

    static func unsupportedCondition(in paragraph: String, task: AgentRecord) -> Bool {
        let statements = sources(task).components(separatedBy: CharacterSet(charactersIn: ".!?;\n"))
        func confirms(_ pattern: String) -> Bool {
            let related = statements.filter { matches(pattern, $0) }
            return !related.isEmpty && !related.contains { matches(#"\b(?:ikke|ingen|uden|ukendt|undlad|afvist)\b"#, $0) }
        }
        return (matches(relativeDeadline, paragraph) && !confirms(relativeDeadline)) ||
            (matches(approval, paragraph) && !confirms(approval))
    }

    static func requested(_ request: String) -> Bool {
        guard matches(#"\b(?:mangl\w*|uafklaret\w*)\b"#, request) else { return false }
        return !matches(#"\b(?:bekræft kun|orient[eé]r kun|spørg ikke|(?:ingen|uden) spørgsmål|(?:skriv|nævn|medtag|bekræft) (?:gerne )?(?:kun|udelukkende)|kun (?:tidspunktet|datoen|prisen|antallet))\b"#, request)
    }

    private struct Field {
        let noun: String
        let reference: String
        let sourceSentences: [String]
    }

    private static func missingField(in task: AgentRecord) -> Field? {
        let reads = task.receipts.filter {
            $0.tool == "mail_read" && $0.verified && !task.deletedResults.contains($0.id)
        }.map(\.output)
        let mail = reads.isEmpty ? AgentMessageDraft.suppliedTranscript(in: task) : reads.joined(separator: "\n")
        guard let mail, !mail.isEmpty, mail.count <= 16_000 else { return nil }
        let sentences = mail.components(separatedBy: CharacterSet(charactersIn: ".!?;\n")).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        // Accept an explicit singular object already named in the draft. No need
        // to expose any other attachment content, quote a sender's private text,
        // or guess what an indefinite, qualified or composite request refers to.
        guard let regex = try? NSRegularExpression(pattern: missingFieldOpening) else { return nil }
        var subjects = Set<String>()
        var scopes = Set<String>()
        for line in sentences {
            let range = NSRange(line.startIndex..., in: line)
            for match in regex.matches(in: line, range: range) {
                guard let noun = Range(match.range(at: 1), in: line),
                      !matches(#"\b(?:ikke|aldrig|ingen|eller|og|bortset|undtagen)\b"#, line) else { return nil }
                subjects.insert(line[noun].lowercased())
                scopes.insert(line[noun.upperBound...].lowercased().trimmingCharacters(in: .whitespaces))
            }
        }
        guard scopes.count == 1, subjects.count == 1, let noun = subjects.first else { return nil }
        // Danish definite singular commonly drops -et/-en in a compound or a
        // possessive phrase. Keep the actual source spelling in the question.
        let stem = String(noun.dropLast(2))
        let referenced = #"\b"# + NSRegularExpression.escapedPattern(for: stem) + #"(?:et|en|ene|erne)?\b"#
        return Field(noun: noun, reference: referenced, sourceSentences: sentences)
    }

    // A request can end in a full stop. Resolve "send dette" only from an
    // immediately preceding statement about this open field. A remark about
    // a different topic or a quoted question must not stand in for the ask.
    private struct Ask {
        let range: NSRange
        let bare: Bool
        let object: String?
    }

    private static func requests(in text: String, field: Field) -> [Ask] {
        let infinitive = #"(?:sende|oplyse|dele|give|angive|finde|fremskaffe|videregive)"#
        let imperative = #"(?:send|oplys|del|giv|angiv)(?:\s+venligst|\s+gerne)?"#
        let modal = #"(?:kan|vil|kunne|ville)\s+(?:du|i)\s+(?:venligst\s+|gerne\s+|være sød at\s+)?"# + infinitive
        let ask = #"(?:(?:jeg|vi)\s+)?bed(?:e|er)?\s+(?:(?:dig|jer)\s+)?om,?\s+at\s+(?:(?:du|i)\s+(?:sender|oplyser|deler|giver|angiver)|"# + infinitive + ")"
        // A polite declarative can ask the recipient to do exactly the same
        // thing as "kan du ...?". Require both a recipient and an information
        // action, so the writer's own hopes or promises do not count.
        let courtesy = #"(?:(?:jeg|vi)\s+håber,?\s+(?:at\s+)?|(?:jeg|vi)\s+(?:ville|vil)\s+sætte\s+pris\s+på,?\s+hvis\s+|det\s+(?:vil|ville)\s+(?:hjælpe|være\s+en\s+hjælp),?\s+hvis\s+)"#
        let recipientAction = #"(?:du|i)\s+(?:kan|kunne|vil|ville|må\s+gerne)\s+"# + infinitive
        let question = #"(?:hvad er|hvilke[nt])"#
        let opening = "^(?:" + [imperative, modal, ask, courtesy + recipientAction, question].joined(separator: "|") + #")\s+"#
        let recipient = #"(?:(?:os|mig)\s+)?"#
        let bareTail = #"(?:\s+til\s+(?:mig|os))?[.!?]?$"#
        guard let splitter = try? NSRegularExpression(pattern: #"[^\s.!?;][^.!?;\r\n]*[.!?]?"#) else { return [] }
        let string = text as NSString
        var asks: [Ask] = [], precedingField = false
        for sentence in splitter.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            let line = string.substring(with: sentence.range).trimmingCharacters(in: .whitespaces)
            let eligible = !matches(#"[»«“”\"<>]|\b(?:ikke|aldrig|citat|citerer)\b"#, line)
            var askedForNamedField = false
            if eligible, let start = line.range(of: opening, options: [.regularExpression, .caseInsensitive]) {
                let object = String(line[start.upperBound...])
                let namesField = matches(field.reference, object)
                askedForNamedField = namesField && !matches(#"\b(?:og|eller)\b"#, object)
                let refersBack = precedingField && matches("^" + recipient + #"(?:det(?:te)?|den(?:ne)?(?: oplysning)?)\b"#, object)
                let shortNumber = precedingField && field.noun.hasSuffix("nummeret") && matches("^" + recipient + "nummeret" + bareTail, object)
                if namesField || refersBack || shortNumber {
                    let bare = shortNumber || matches("^" + recipient + NSRegularExpression.escapedPattern(for: field.noun) + bareTail, object)
                    // Keep all qualifiers (including whose number is needed).
                    // Only the request verb, politeness and final punctuation
                    // are interchangeable for a repeated, fully named object.
                    let key = object.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".?! "))
                    asks.append(Ask(range: sentence.range, bare: bare, object: namesField ? key : nil))
                }
            }
            precedingField = askedForNamedField || (eligible && matches(field.reference, line)
                && matches(#"\b(?:mangler|manglende|savner|brug for)\b"#, line)
                && !matches(#"\b(?:og|eller)\b"#, line))
        }
        return asks
    }

    static func alreadyRequested(in draft: String, task: AgentRecord) -> Bool {
        guard draft.count <= 12_000, let field = missingField(in: task) else { return false }
        return !requests(in: draft, field: field).isEmpty
    }

    // Remove only a standalone, unqualified restatement. Additional requests,
    // qualifications, and the user's previously delivered text remain intact.
    static func droppingRestatements(in draft: String, task: AgentRecord) -> String {
        guard (task.revision ?? 0) == 0, task.previousAnswer == nil, draft.count <= 12_000,
              AgentMessageDraft.isMailReply(task), requested(task.userRequest), let field = missingField(in: task) else { return draft }
        let asks = requests(in: draft, field: field)
        guard asks.count > 1, !matches(#"[»«“”\"<>]"#, draft),
              let keep = asks.first(where: { !$0.bare }) ?? asks.first else { return draft }
        var seen = Set<String>()
        let redundant = asks.filter { ask in
            let repeated = ask.object.map { !seen.insert($0).inserted } ?? false
            return repeated || (ask.bare && ask.range != keep.range)
        }
        let result = NSMutableString(string: draft)
        let space = CharacterSet.whitespacesAndNewlines
        for ask in redundant.reversed() {
            var removal = ask.range
            // Associate whitespace with the removed sentence. Other paragraphs
            // and the punctuation of any preceding statement retain their form.
            if removal.location == 0 {
                while NSMaxRange(removal) < result.length,
                      let scalar = UnicodeScalar(result.character(at: NSMaxRange(removal))), space.contains(scalar) { removal.length += 1 }
            } else {
                while removal.location > 0, let scalar = UnicodeScalar(result.character(at: removal.location - 1)), space.contains(scalar) {
                    removal.location -= 1
                    removal.length += 1
                }
            }
            result.deleteCharacters(in: removal)
        }
        return result as String
    }

    static func insert(in draft: String, task: AgentRecord) -> String? {
        guard requested(task.userRequest), draft.count <= 12_000, let field = missingField(in: task),
              matches(field.reference, draft) else { return nil }
        let noun = field.noun, referenced = field.reference, sentences = field.sourceSentences
        let conflicts = #"\b(?:alligevel|allerede (?:fået|oplyst|modtaget)|(?:har|er) (?:(?:vi|jeg|den|det) )?(?:(?:nu|siden) )?(?:fået|modtaget|kommet|fundet)|(?:behøver|mangler) (?:vi |jeg )?ikke|(?:behøves|mangler) ikke|ikke længere|ikke nødvendigt|nu oplyst|rettelse)\b"#
        let draftSentences = draft.components(separatedBy: CharacterSet(charactersIn: ".!?;\n")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !(sentences + draftSentences).contains(where: { line in
                  // Receiving a message about a missing item is different from receiving the item.
                  // Only strip a reporting clause, so a contradiction in the reported text survives.
                  let assertion = line.replacingOccurrences(
                    of: #"(?i)^(?:jeg|vi) har (?:netop )?(?:modtaget|fået) (?:din|jeres|en) (?:mail|besked|e-mail) om,?\s+at\s+"#,
                    with: "", options: .regularExpression)
                  return (matches(referenced, assertion) || matches(#"^(?:men |og )?(?:det|den|dette|rettelse)\b"#, assertion)) && matches(conflicts, assertion)
              }) else { return nil }
        if unsupportedCondition(in: draft, task: task) {
            var paragraphs = draft.components(separatedBy: "\n\n")
            let affected = paragraphs.indices.filter { unsupportedCondition(in: paragraphs[$0], task: task) }
            guard affected.count == 1, let index = affected.first else { return nil }
            let paragraph = paragraphs[index]
            // Replace only a single request paragraph whose remaining words are
            // entirely the unsupported rationale/deadline. Never delete a claim
            // from the file or a deadline the user or a source really supplied.
            guard paragraph.count <= 350, !matches(relativeDeadline, sources(task)),
                  !matches(#"\bgodkend\w*\b"#, sources(task)) else { return nil }
            // A qualifying deadline can be an optional suffix on the writer's
            // own request. Remove that suffix only when the rest stands on its
            // own. Preserve quotations, negatives, conditions and agreed dates.
            if task.previousAnswer == nil, !matches(#"\b(?:senest|frist\w*|inden|før|deadline\w*)\b"#, sources(task)),
               !matches(#"\b(?:ikke|aldrig|kun|hvis|medmindre|enten|eller|sagde|skrev|citat)\b|[»«“”\"<>]"#, paragraph) {
                let suffix = #",?\s+"# + relativeDeadline + #"(?=[.?](?:\s|$))"#
                let statement = #"(?i)(?:^|(?<=[.?])\s+)(?:vi|jeg) (?:vil gerne sikre (?:os|mig),? at (?:vi|jeg) har|har brug for|mangler) [\p{L} -]{3,100}"#
                if matches(statement + suffix, paragraph) {
                    let trimmed = paragraph.replacingOccurrences(of: "(" + statement + ")" + suffix,
                        with: "$1", options: [.regularExpression, .caseInsensitive])
                    paragraphs[index] = trimmed
                    let candidate = paragraphs.joined(separator: "\n\n")
                    if !unsupportedCondition(in: candidate, task: task) {
                        guard let issue = AgentMessageDraft.deliveryIssue(candidate, task: task) else { return candidate }
                        return issue == missing ? insert(in: candidate, task: task) : nil
                    }
                }
            }
            let template = #"(?i)^vi (?:har (?:stadig )?brug for (?:din oplysning om )?|mangler (?:stadig )?)([\p{L} -]{4,90}), (?:for at|så) vi kan sikre,? at [\p{L}]+ (?:bliver|kan blive) (?:godkendt(?: og modtaget)?|modtaget)(?: korrekt)?\. (?:vær venlig(?:st)? at )?(?:send|sende|oplys|oplyse) (?:det|dette|denne oplysning) (?:inden|før) [\p{L}]+\.[ \t]*$"#
            guard let capture = try? NSRegularExpression(pattern: template),
                  let match = capture.firstMatch(in: paragraph, range: NSRange(paragraph.startIndex..., in: paragraph)),
                  let field = Range(match.range(at: 1), in: paragraph) else { return nil }
            let phrase = String(paragraph[field])
            guard matches(referenced, phrase), !matches(#"\b(?:og|eller|ikke|kun|men|som|der|også|med)\b"#, phrase) else { return nil }
            // The object and its qualifiers must all occur together in the
            // original request for the field, allowing simple Danish inflections.
            func words(_ value: String) -> [String] {
                value.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }.map {
                    $0.replacingOccurrences(of: #"(?:ens|ets|en|et|s)$"#, with: "", options: .regularExpression)
                }
            }
            let objectWords = Set(words(phrase))
            guard sentences.contains(where: {
                matches(missingFieldOpening, $0) && matches(referenced, $0) && objectWords.isSubset(of: Set(words($0)))
            }) else { return nil }
            paragraphs[index] = "Kan du oplyse " + phrase + "?"
            return paragraphs.joined(separator: "\n\n")
        }
        if !requests(in: draft, field: field).isEmpty { return draft }
        let question = "Kan du oplyse " + noun + "?"
        let signoff = #"(?im)^[ \t]*(?:med venlig hilsen|venlig(?:e|st)? hils(?:en|ner)|bedste hils(?:en|ner)|mange hilsner|mvh\.?|hilsen|vh\.?)[, \t]*$"#
        if let closing = draft.range(of: signoff, options: .regularExpression) {
            return String(draft[..<closing.lowerBound]) + question + "\n\n" + draft[closing.lowerBound...]
        }
        return draft + "\n\n" + question
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
