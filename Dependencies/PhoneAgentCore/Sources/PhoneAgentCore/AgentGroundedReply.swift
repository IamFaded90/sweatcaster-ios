import Foundation

/// A short reply about one agreement and one unresolved field. Its entire content
/// is selected from the verified thread and inspected attachment. Other briefs
/// stay with the ordinary authoring path.
enum AgentGroundedReply {
    // Keep at most two short qualifiers from the source. Lowercase definite
    // nouns admit ordinary new compounds without allowing names or actual values.
    private static let qualifier = #" (?:på|til|fra|for) (?:(?-i:\p{Ll}{2,38})(?:en|et|erne|ene)|vores (?:værksted|lager|afdeling|team|laboratorium))"#
    private static let missingField = #"^(?:vi|jeg) (?:mangler|savner) (?:(?:stadig|endnu) )?((?:(?:mobil|telefon|serie|model|vare|ordre|reference|booking)nummeret|kontaktpersonen|emballagetypen|størrelsen|farven|filformatet)(?:"# + qualifier + #"){0,2})$"#

    static func render(for task: AgentRecord) -> String? {
        guard task.clarifications.isEmpty, (task.revision ?? 0) == 0, task.previousAnswer == nil, task.messageNotes == nil,
              task.hasSharedFile == true, task.nextUnreadFileOffset == nil, task.rejectedCalls?.isEmpty != false,
              AgentMessageDraft.isMailReply(task), AgentMailEvidence.referencesThread(task.goal),
              AgentDraftQuestion.requested(task.goal), !task.goal.contains("\""),
              test(#"\b(?:aftal(?:e|en|te)|bekræft\w*)\b"#, task.goal),
              test(#"\b(?:bilag\w*|vedhæft\w*|følgesed\w*|filen)\b"#, task.goal),
              let body = AgentDraftEvidence.verifiedMailBody(in: task), body.count < 5_000,
              let name = recipient(task), let file = task.readSharedFiles.only, file.text.count < 2_500 else { return nil }

        let allowedTools: Set<String> = ["mail_find","mail_read","source_read","receipt_read","document_create","tool_help"]
        guard task.currentReceipts.allSatisfy({ $0.verified && allowedTools.contains($0.tool) && !task.deletedResults.contains($0.id) }) else { return nil }
        let source = AgentDraftEvidence.sentences(body).filter { !$0.isEmpty }
        let attached = AgentDraftEvidence.sentences(file.text).filter { !$0.isEmpty }
        let orders = Set(attached.filter(AgentDraftEvidence.isOrderLine))
        let isConfirmation = { (line: String) in test(#"\b(?:booket|aftalt|bekræftet|bekræfter|vi mødes)\b"#, line) }
        guard !source.contains(where: { $0.contains(">") || $0.contains("»") || $0.contains("\"") }),
              Set(source.filter(isConfirmation).map { $0.lowercased() }).count == 1,
              orders.count <= 1, attached.allSatisfy(AgentDraftEvidence.isLogisticsLine),
              let facts = AgentDraftEvidence.agreedFacts(mailLines: source, file: attached), let time = facts.time,
              facts.place != nil || facts.count != nil else { return nil }
        let fields = Set(source.compactMap { capture(missingField, $0) })
        guard let field = fields.only, !test(#"(?:kode|adgang|password|konto|bank|cpr|personnummer|patient|sygdom|journal|privat|fortrolig)"#, field) else { return nil }

        // A topic is taken only from the user's mail lookup and has to occur in
        // the confirmed source. It cannot authorize an extra unrelated action.
        let topic = lookupTopic(in: task.goal, body: body)
        let neutralField = AgentDraftAttribution.check("Hej " + name + ",\n\nKan du oplyse " + field + "?", task: task)
        let factsVocabulary = words([name, field, neutralField.text, time, facts.place ?? "", facts.count ?? "", topic ?? ""].joined(separator: " "))
        guard !neutralField.uncertain, coversBrief(task.goal, with: factsVocabulary),
              facts.count != nil || !test(#"\b(?:antal\w*|mængde\w*)\b"#, task.goal),
              facts.place != nil || !test(#"\b(?:sted(?:et)?|leveringssted\w*|mødested\w*)\b"#, task.goal),
              source.allSatisfy({ line in
            if capture(missingField, line) != nil { return true }
            if isConfirmation(line) {
                let allowed = words("vi jeg har er blev nu endeligt på til ved om den et en kl klokken tidspunktet levering leveringen møde mødet reservationen aftalen booket aftalt bekræftet bekræfter mødes")
                return words(line).isSubset(of: allowed.union(factsVocabulary))
            }
            if ["hej", "hej igen", "tak", "hilsen", "hilsen " + name.lowercased()].contains(line.lowercased()) { return true }
            return test(#"^(?:du (?:får|finder) (?:leveringsstedet|stedet|antallet|oplysningerne) (?:på|i) (?:følgesedlen|bilaget)|det (?:skal|vil) jeg (?:lige )?finde (?:til dig|til jer))$"#, line)
        }) else { return nil }

        let intro = topic.map { "Tak for aftalen om " + $0 + "." } ?? "Tak for aftalen."
        var details = ["Tidspunkt: " + time]
        if let place = facts.place { details.append("Sted: " + place) }
        if let count = facts.count { details.append("Antal: " + count) }
        if let order = orders.first { details.append(order) }
        let text = "Hej " + name + ",\n\n" + intro + "\n" + details.joined(separator: "\n") + "\n\nKan du oplyse " + field + "?"
        let checked = AgentDraftAttribution.check(text, task: task)
        return checked.uncertain ? nil : checked.text
    }

    private static func recipient(_ task: AgentRecord) -> String? {
        guard let receipt = task.currentReceipts.first(where: { $0.tool == "mail_read" }) else { return nil }
        let headers = receipt.output.components(separatedBy: .newlines).filter { $0.hasPrefix("Mail ") }
        guard !receipt.output.components(separatedBy: .newlines).contains(where: {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix(">") || test(#"^(?:fra|emne|sendt|dato):"#, $0)
        }) else { return nil }
        let senderRows = headers.compactMap { line -> String? in
            let parts = line.components(separatedBy: " · ")
            return parts.count == 3 ? parts[1] : nil
        }
        guard senderRows.count == headers.count, let identity = Set(senderRows).only,
              let display = capture(#"^\s*\"?([\p{L}][\p{L}’-]*(?: [\p{L}][\p{L}’-]*){0,3})\"?\s+<[^ <>\s]+@[^ <>\s]+>\s*$"#, identity) else { return nil }
        let names = [display, String(display.split(separator: " ").first ?? "")]
        let named: String?
        do { named = try AgentMailEvidence.explicitCorrespondent(in: task.goal) } catch { return nil }
        let direct = capture(#"(?i:\b(?:svar(?:udkast|kladde|mail)?|besked|mail|brev)\s+til\s+)(?-i:([\p{Lu}][\p{L}’-]*))"#, task.goal)
        let choices = [named, direct].compactMap { $0 }
        guard !choices.isEmpty, choices.allSatisfy({ candidate in names.contains { $0.caseInsensitiveCompare(candidate) == .orderedSame } }) else { return nil }
        return choices.first
    }

    private static func lookupTopic(in request: String, body: String) -> String? {
        guard let topic = capture(#"\b(?:mailtråden|tråden|korrespondancen?)(?: med [\p{L}’-]+)?\s+om\s+([\p{L} -]{2,55}?)(?=\s+sammen med|\s+og (?:det |den )?(?:vedhæftede )?(?:bilag\w*|følgesed\w*)\b|[.?!;]|$)"#, request),
              !test(#"\b(?:og|eller|ikke|kun|fordi|medmindre|hvis)\b"#, topic) else { return nil }
        let source = words(body)
        guard words(topic).allSatisfy({ token in source.contains(token) || source.contains(token + "en") || source.contains(token + "et") || source.contains(token + "n") }) else { return nil }
        return topic.lowercased()
    }

    private static func coversBrief(_ request: String, with facts: Set<String>) -> Bool {
        let cleaned = request.replacingOccurrences(of: #"(?i)\b(?:send\s+(?:ikke|ingenting|intet)|(?:uden at|ikke)\s+(?:sende|afsende)|jeg står selv for at (?:sende|afsende) (?:den|det|svaret|mailen))\b"#, with: "", options: .regularExpression)
        let vocabulary = words("""
            kan vil du at jeg selv mig mine min mit den det de en et hvad der vi stadig mangler som til for fra i på med om af og vores
            begynd læs læse læsning tjek se brug bruge overtag overtage sammen sammenfat gennemgå find vis lav lave skriv skrive formulér udform
            kort svar svaret svarudkast svarkladde svarmail udkast mail mailen mailtråd mailtråden tråd tråden korrespondance korrespondancen bed hende ham
            aftalen aftalte aftale detaljerne detaljer leveringsdetaljerne leveringsdetaljer mødested leveringssted tidspunktet tid antallet antal
            oplysning oplysninger oplysningerne uafklaret manglende bilag bilaget vedhæftede vedhæftet delte delt dokument fil filen følgeseddel følgesedlen
            gem gemme læg i til sender
            """)
        return words(cleaned).isSubset(of: vocabulary.union(facts))
    }
    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.map { word in Int(word).map { String($0) } ?? word })
    }
    private static func capture(_ pattern: String, _ text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
    private static func test(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

private extension Collection {
    var only: Element? { count == 1 ? first : nil }
}
