import Foundation

/// A pending detail does not reverse a separately confirmed booking. Remove
/// only the contradictory clause; retain the open question and its qualifiers.
enum AgentDraftAgreement {
    private static let subjects = #"(aftalen|leveringsaftalen|mødet|reservationen|bookingen|leveringen|afhentningen|besøget)"#
    private static let denial = #"(?:(?:vi|jeg)\s+kan|kan\s+(?:vi|jeg))\s+(?:(?:desværre|endnu|stadig|derfor|heller)\s+){0,3}ikke\s+(?:bekræfte|fastlægge)\s+"# + subjects
    private static let relation = denial + #",?\s+(?:da|fordi|eftersom|så længe)\s+((?:vi|jeg)\s+(?:(?:stadig|endnu)\s+)?(?:mangler|savner)\s+(?:(?:stadig|endnu)\s+)?([\p{L}]{4,}(?:et|en|erne|ene)))\b"#
    private static let established = #"\b(?:har (?:nu |allerede |endeligt )?(?:booket|aftalt|bekræftet|reserveret)|(?:er|blev) (?:nu |endeligt )?(?:booket|aftalt|bekræftet|reserveret)|vi mødes)\b"#
    private static let date = #"\b(?:mandag|tirsdag|onsdag|torsdag|fredag|lørdag|søndag|klokken|kl\.\s*\d)\b"#
    private static let reservation = #"\b(?:aftal(?:e[rn]?|en)|møde[t]?|reservation(?:en)?|booking(?:en)?|levering(?:en)?|afhentning(?:en)?|besøg(?:et)?)\b"#
    private static let caveat = #"\b(?:foreløbig\w*|aflys\w*|udskudt|annuller\w*|betinget af|forudsætning\w*|først når|kun (?:når|hvis)|afhænger af|ikke (?:endeligt )?(?:bekræft\w*|booket|aftalt)|uden (?:endelig )?bekræftelse|ikke før|afventer (?:din |jeres |endelig )?bekræftelse)\b"#

    static func separatingStatus(in draft: String, task: AgentRecord) -> String {
        guard AgentMessageDraft.isMailReply(task), (task.revision ?? 0) == 0, task.previousAnswer == nil, draft.count <= 12_000,
              test(denial, draft), let mail = AgentDraftEvidence.verifiedMailBody(in: task) else { return draft }
        let source = AgentDraftEvidence.sentences(mail).filter { !cited($0) }
        let all = ([task.userRequest] + source + task.readSharedFiles.map(\.text)).joined(separator: "\n")
        guard !test(caveat, all), !test(#"\b(?:hvis|medmindre|forudsætter|for at (?:kunne )?bekræft\w*|kræver)\b"#, all) else { return draft }
        let confirmed = source.filter { test(established, $0) && !test(#"\b(?:ikke|måske|aldrig|ingen|ønsker|foreslår|kunne|kan vi)\b|\?"#, $0) }
        guard !confirmed.isEmpty else { return draft }
        let types = Set(confirmed.flatMap { line in matches(reservation, line).map { (line as NSString).substring(with: $0.range).lowercased() } })
        guard types.count <= 1 else { return draft }
        let hasTime = confirmed.contains { test(date, $0) }
        let rest = draft as NSString
        let regex = #"(?:^|(?<=[.!?\n])[\t ]*)("# + relation + ")"
        let found = matches(regex, draft)
        let result = NSMutableString(string: draft)
        for hit in found.reversed() {
            let paragraph = rest.substring(with: rest.paragraphRange(for: hit.range(at: 1)))
            let before = rest.substring(to: hit.range(at: 1).location).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cited(paragraph), !test(#"\b(?:skrev|citerer|citat)[^.!?\n]{0,35}:\s*$"#, before) else { continue }
            let subject = rest.substring(with: hit.range(at: 2)).lowercased()
            let detail = rest.substring(with: hit.range(at: 4)).lowercased()
            let specific = subject == "leveringsaftalen" ? "levering" : String(subject.dropLast(subject.hasSuffix("et") ? 1 : 2))
            let sameEvent = subject == "aftalen" ? hasTime || !types.isEmpty
                : confirmed.contains { test(#"\b"# + NSRegularExpression.escapedPattern(for: specific) + #"\w*\b"#, $0) }
            let missing = #"\b(?:vi|jeg) (?:stadig |endnu )?(?:mangler|savner) (?:stadig |endnu )?"# + NSRegularExpression.escapedPattern(for: detail) + #"\b"#
            guard sameEvent, source.contains(where: {
                test(missing, $0) && !test(#"\b(?:ikke|aldrig|eller|allerede|hvis)\b|\?"#, $0)
            }), !source.contains(where: { test(#"\b"# + detail + #"\b"#, $0) && test(#"\b(?:modtaget|alligevel|fundet|ikke længere)\b"#, $0) })
            else { continue }
            let open = rest.substring(with: hit.range(at: 3)).replacingOccurrences(
                of: #"(?i)^(vi|jeg)\s+(stadig|endnu)\s+(mangler|savner)\b"#, with: "$1 $3 $2", options: .regularExpression)
            let priorConfirmation = test(established + #"|\bbekræftelsen af\b|\bsom aftalt\b"#, before)
            let prefix = !priorConfirmation && hasTime ? "Tidspunktet er aftalt. " : ""
            result.replaceCharacters(in: hit.range(at: 1), with: prefix + open.prefix(1).uppercased() + String(open.dropFirst()))
        }
        return result as String
    }

    private static func cited(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespaces).hasPrefix(">") || test(#"[»«“”\"]|\b(?:skrev|citat|citerer)[^.!?\n]{0,35}:"# , s)
    }
    private static func test(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
    private static func matches(_ pattern: String, _ text: String) -> [NSTextCheckingResult] {
        let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        return re?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
    }
}
