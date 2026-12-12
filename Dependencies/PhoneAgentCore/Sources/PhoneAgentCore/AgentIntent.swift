import Foundation

/// A routing hint. Ambiguous messages keep the model's normal tool selection.
public enum AgentChatIntent: String {
    case conversation, clarifyWeather, publicLookup, automatic

    public static let weatherQuestion = "Hvilken by vil du have vejrudsigten for?"
    public static let lookupInstruction = "Brug en aktuel offentlig kilde til brugerens spørgsmål, og angiv kilden. Hvis kilden ikke kan læses, så sig det uden at gætte. Brug kun et sted, brugeren selv har angivet. Ved indbytning er den vare, brugeren allerede har, ikke en vare, der skal købes. Udelad byttevaren fra den første søgning efter varer til salg. Undersøg indbytningsvilkårene særskilt, og skeln mellem generel indbytning og en bekræftet aftale om brugerens vare."

    public static func classify(_ text: String, hasSharedMaterial: Bool) -> Self {
        guard !hasSharedMaterial, text.utf8.count <= 4_000 else { return .automatic }
        if AgentContinuation.isIndependentGreeting(text, hasSharedMaterial: false) { return .conversation }
        let value = text.lowercased()
        let tokens = value.split { !$0.isLetter && !$0.isNumber }
        let words = Set(tokens.map(String.init))
        let normalized = tokens.joined(separator: " ")
        if !words.isDisjoint(with: ["gem", "send", "slet", "køb", "book", "opret", "bestil", "publicér", "save", "delete"]) {
            return .automatic
        }
        let weather = !words.isDisjoint(with: ["vejret", "vejr", "vejrudsigt", "regner", "regne", "weather", "forecast"])
        let fresh = !words.isDisjoint(with: ["aktuel", "aktuelle", "seneste", "nu", "today", "tomorrow", "latest"])
            || normalized.contains("i dag") || normalized.contains("i morgen") ||
            normalized.contains("i eftermiddag") || normalized.contains("i aften")
        let explanatory = ["hvad betyder ", "hvad vil det sige ", "hvorfor ", "forklar ", "what does "]
            .contains { normalized.hasPrefix($0) }
        if explanatory {
            if fresh || tokens.contains("og") || tokens.contains("and") ||
                !words.isDisjoint(with: ["find", "søg", "tjek", "læs", "search", "check", "read"]) { return .automatic }
            if normalized.hasPrefix("hvad betyder ") || normalized.hasPrefix("hvad vil det sige ") ||
                normalized == "hvorfor regner det" { return .conversation }
            return .automatic
        }
        let currentWeather = normalized.hasPrefix("hvordan er vejret") || normalized.hasPrefix("hvordan bliver vejret")
        if weather && (fresh || currentWeather) {
            let missingPlace = [
                "hvordan er vejret", "hvordan bliver vejret",
                "hvordan er vejret i dag", "hvordan bliver vejret i dag", "hvordan bliver vejret i morgen",
                "regner det i dag", "regner det i eftermiddag", "hvad siger vejrudsigten i dag",
                "what is the weather today", "whats the weather today"
            ].contains(normalized)
            return missingPlace ? .clarifyWeather : .publicLookup
        }
        let publicTopic = !words.isDisjoint(with: ["togtider", "valutakurs", "biler", "bilannoncer",
            "nyheder", "åbningstider", "resultater", "exchange", "news"])
        let asksForListings = !words.isDisjoint(with: ["biler", "bilannoncer", "forhandlere"])
            && !words.isDisjoint(with: ["find", "søg", "vis", "hvilke"])
            && !words.isDisjoint(with: ["brugt", "brugte", "indbytning", "bytte"])
        return (fresh && publicTopic) || asksForListings ? .publicLookup : .automatic
    }

    public static func lookupGoal(_ message: String, previousPrompt: String?, previousReply: String?) -> String {
        guard previousReply == weatherQuestion,
              let previousPrompt, classify(previousPrompt, hasSharedMaterial: false) == .clarifyWeather,
              !AgentContinuation.isIndependentGreeting(message, hasSharedMaterial: false),
              message.range(of: #"^[\p{Lu}][\p{L}-]*(?: [\p{Lu}][\p{L}-]*){0,2}[.!]?$"#, options: .regularExpression) != nil
        else { return message }
        let place = message.trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
        // Keep the requested period, for example "i morgen" or "i eftermiddag".
        return previousPrompt.trimmingCharacters(in: CharacterSet(charactersIn: "?!.")) + " i " + place
    }
}

public enum PublicLookupEvidence {
    public static func queryUsesOnlyRequestTerms(_ query: String, request: String) -> Bool {
        let groupedInteger = try? NSRegularExpression(
            pattern: #"(?<![\p{L}\p{N}.,])[1-9][0-9]{0,2}(?:\.[0-9]{3})+(?![\p{L}\p{N},]|\.[0-9])"#
        )
        func words(_ text: String) -> Set<String> {
            Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        }
        func normalized(_ text: String) -> String {
            guard let groupedInteger else { return text }
            var value = text
            let matches = groupedInteger.matches(in: text, range: NSRange(text.startIndex..., in: text))
            for match in matches.reversed() {
                guard let range = Range(match.range, in: value) else { continue }
                value.replaceSubrange(range, with: value[range].replacingOccurrences(of: ".", with: ""))
            }
            return value
        }
        func possibleYears(_ text: String) -> Set<String> {
            let withoutGroupedAmounts = groupedInteger?.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " "
            ) ?? text
            return words(withoutGroupedAmounts).filter { word in
                word.count == 4 && Int(word).map { (1900...2099).contains($0) } == true
            }
        }
        let terms = words(normalized(query))
        return !terms.isEmpty && terms.isSubset(of: words(normalized(request))) &&
            possibleYears(query).isSubset(of: possibleYears(request))
    }

    /// A fallback only for explicit public currency pairs. No private text,
    /// source material or model-suggested terms are sent on this route.
    public static func currencyQuery(_ request: String) -> String? {
        guard request.utf8.count <= 120,
              request.range(of: #"^[\p{L}\s/?.!,]+$"#, options: .regularExpression) != nil else { return nil }
        let tokens = request.lowercased().split { !$0.isLetter }.map(String.init)
        let currencies: Set<String> = ["dkk", "sek", "nok", "eur", "usd", "gbp", "chf", "jpy"]
        let wording: Set<String> = ["find", "hvad", "er", "den", "valutakurs", "aktuelle", "aktuel", "fra", "til", "i", "dag", "slå", "op"]
        let pair = tokens.filter { currencies.contains($0) }
        guard pair.count == 2, pair[0] != pair[1], tokens.contains("valutakurs"),
              Set(tokens).isSubset(of: currencies.union(wording)) else { return nil }
        let period = request.lowercased().contains("i dag") ? " i dag" : ""
        return "valutakurs " + pair.joined(separator: " ") + period
    }

    /// Recover a single read-only search object following prose, never an action,
    /// tool batch, quoted example in the middle of prose or ambiguous payload.
    public static func trailingSearch(_ raw: String) -> String? {
        guard raw.utf8.count <= 8_000, let start = raw.firstIndex(of: "{"),
              raw[..<start].contains(where: \.isLetter),
              !raw[..<start].contains("["), !raw[..<start].contains("`") else { return nil }
        let payload = raw[start...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard let fields = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: String],
              Set(fields.keys) == ["tool", "input"], fields["tool"] == "web_search",
              let query = fields["input"], !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              query.count <= 180 else { return nil }
        return payload
    }

    /// Return user-supplied spelling for a small list of unambiguous inflections.
    /// The normal tool validator must still approve the resulting query.
    public static func alignQuery(_ query: String, to request: String) -> String {
        guard query.range(of: #"^[\p{L}\p{N}\s-]+$"#, options: .regularExpression) != nil else { return query }
        let allowed = Set(request.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let equivalents = [["vejr", "vejret"], ["aktuel", "aktuelle", "aktuell"]]
        return query.split(whereSeparator: \.isWhitespace).map { token -> String in
            let word = token.lowercased()
            guard !allowed.contains(word),
                  let variants = equivalents.first(where: { $0.contains(word) }),
                  let existing = variants.first(where: { allowed.contains($0) }) else { return String(token) }
            return existing
        }.joined(separator: " ")
    }

    /// Show attributed extracts. Their words, time coverage and uncertainty are
    /// preserved. The model cannot turn a point observation into a forecast.
    public static func render(question: String, context: String, urls: [String]) -> String {
        let request = question.lowercased()
        let isCurrency = request.contains("valutakurs") || request.contains("sek") && request.contains("dkk")
        let focus: String? = if ["vejret", "vejrudsigt", "regner", "regn ", "weather"].contains(where: request.contains) {
            "En måling lige nu siger kun noget om det tidspunkt. De viste uddrag bekræfter kun de timer, de dækker."
        } else { nil }
        let lines = String(context.prefix(12_000)).components(separatedBy: .newlines)
        var excerpts: [String] = []
        var checkedURLs: [String] = []
        let pair = currencyQuery(question)?.split(separator: " ").dropFirst().prefix(2).map(String.init) ?? []
        for rawURL in urls.prefix(5) {
            guard let url = URL(string: rawURL), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  let host = url.host, url.user == nil, url.password == nil,
                  let index = lines.firstIndex(of: rawURL), lines.indices.contains(index + 1) else { continue }
            let passage = lines[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !passage.isEmpty, !passage.hasPrefix("http") else { continue }
            if isCurrency {
                checkedURLs.append(rawURL)
                // A number from another pair, or without a dated source line, is
                // not an answer to a current conversion request.
                guard pair.count == 2,
                      let literal = [
                        #"(?i)\b\d+(?:[.,]\d+)?\s+"# + pair[0] + #"\s*[=→]\s*\d+(?:[.,]\d+)?\s+"# + pair[1] + #"\b"#,
                        #"(?i)\b\d+(?:[.,]\d+)?\s+"# + pair[1] + #"\s*[=→]\s*\d+(?:[.,]\d+)?\s+"# + pair[0] + #"\b"#
                      ].compactMap({ passage.range(of: $0, options: .regularExpression) }).first,
                      let date = passage.range(of: #"\b(?:20\d{2}-\d{2}-\d{2}|\d{1,2}[./]\d{1,2}[./]20\d{2})\b"#,
                                               options: .regularExpression)
                else { continue }
                let start = min(literal.lowerBound, date.lowerBound), end = max(literal.upperBound, date.upperBound)
                let quote = passage[start..<end]
                guard quote.count <= 160 else { continue }
                excerpts.append("\(host)\n\(rawURL)\n> \(quote)")
                if excerpts.count == 2 { break }
                continue
            }
            let excerpt = String(passage.prefix(420)) + (passage.count > 420 ? " …" : "")
            excerpts.append("\(host)\n\(rawURL)\n> \(excerpt)")
            if excerpts.count == 2 { break }
        }
        if isCurrency {
            if excerpts.isEmpty {
                return (["Jeg fandt ikke en verificerbar dagskurs med dato og enhed i de læste uddrag."] + checkedURLs.prefix(2))
                    .joined(separator: "\n\n")
            }
            return (["Her er de kursangivelser, hvor både valutapar, tal og en dato står i samme kildeuddrag."] + excerpts)
                .joined(separator: "\n\n")
        }
        guard !excerpts.isEmpty else { return "Jeg kunne ikke finde et læsbart kildeuddrag, der underbygger et aktuelt svar." }
        return ([focus ?? "Her er de læste kildeuddrag fra opslaget."] + excerpts).joined(separator: "\n\n")
    }
}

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
    public static func requestsPage(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(?:mine bilfund|dashboard(?:et|s)?|pages|page|nøgletalsside(?:n)?|oversigtsside(?:n)?)\b"#, options: .regularExpression) != nil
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
        if AgentChatIntent.classify(text, hasSharedMaterial: false) == .publicLookup { return true }
        let value = text.lowercased()
        let words = Set(value.split { !$0.isLetter }.map(String.init))
        let actions: Set<String> = ["lav", "lave", "opret", "gem", "husk", "find", "søg", "undersøg", "planlæg", "beregn", "udregn", "analyser", "analysér", "læs", "hent", "slet", "flyt", "send", "skriv", "sorter", "sortér", "konverter", "påmind", "tjek", "create", "save", "remember", "find", "search", "calculate", "read", "send", "delete", "schedule", "check"]
        return !words.isDisjoint(with: actions) || !words.isDisjoint(with: ["proshop", "postnord", "maksbud", "salgspris", "pokémon", "pokemon"]) || value.contains("min kalender") || value.contains("mine aftaler") || value.contains("mine filer") || value.contains("min mail")
    }
    public static func publicQuery(_ query: String, original: String) -> Bool {
        return query.count <= 180 && !query.contains("@") && !query.contains(":\\") && !query.contains("sk-") &&
            PublicLookupEvidence.queryUsesOnlyRequestTerms(query, request: original)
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
