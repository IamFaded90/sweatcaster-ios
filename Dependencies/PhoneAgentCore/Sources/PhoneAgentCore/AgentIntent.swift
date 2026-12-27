import Foundation

/// A routing hint. Ambiguous messages keep the model's normal tool selection.
public enum AgentChatIntent: String {
    case conversation, clarifyWeather, publicLookup, automatic

    public static let weatherQuestion = "Hvilken by vil du have vejrudsigten for?"
    public static let lookupInstruction = "Brug en aktuel offentlig kilde til brugerens spørgsmål, og angiv kilden. Hvis kilden ikke kan læses, så sig det uden at gætte. Brug kun et sted, brugeren selv har angivet. Ved indbytning er den vare, brugeren allerede har, ikke en vare, der skal købes. Udelad byttevaren fra den første søgning efter varer til salg. Undersøg indbytningsvilkårene særskilt, og skeln mellem generel indbytning og en bekræftet aftale om brugerens vare."

    // A quoted command inside a writing request is text, never permission.
    // Match a single passage and inspect only the surrounding request. Other
    // actions, multiple quotations and references to files keep normal routing.
    static func writingFrame(_ text: String) -> String? {
        guard text.utf8.count <= 4_000,
              let span = text.range(of: #"(?:»[^«»]+«|«[^«»]+»|“[^“”]+”|”[^“”]+”|„[^„“”]+[“”]|‘[^‘’]+’|"[^"]+"|'[^']+')"#, options:.regularExpression) else { return nil }
        let frame = text.replacingCharacters(in:span, with:" ").lowercased()
        guard frame.rangeOfCharacter(from: CharacterSet(charactersIn:"»«„“”‘’\"'")) == nil else { return nil }
        return frame
    }

    /// Treat the payload of a self-contained language operation as data, even
    /// without quotation marks. Match the outer instruction only. A source
    /// reference or a second verb before the separator stays on the task path.
    static func transformsPassage(_ text: String) -> Bool {
        guard text.utf8.count <= 16_384, let split = text.firstIndex(where: { $0 == ":" || $0.isNewline }),
              text[split...].dropFirst().contains(where: { !$0.isWhitespace }) else { return false }
        // A quoted payload can be followed by a real, independent action.
        // Leave those cases to the existing outer-frame parser.
        let body = text[split...].dropFirst().drop(while: { $0.isWhitespace })
        if let first = body.first, "»«„“”‘’\"'".contains(first), writingFrame(text) != nil { return false }
        let frame = text[..<split].lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !frame.isEmpty, frame.utf8.count <= 180 else { return false }
        // A language transformation can look like a request to execute the
        // text after a colon. Restrict "write" to an explicit language target
        // and a deictic passage, never a referenced document or addressee.
        if frame.range(of: #"^(?:(?:kan|vil) du |(?:can|could) you |please )?(?:(?:lige|kun|bare|venligst|just|only) )*(?:skriv(?:e)?|write) (?:det(?:te)?|denne|følgende|nedenstående|this|the following)(?: (?:tekst|sætning|besked|text|sentence|message))? (?:på|in) [\p{L}-]+$"#, options: .regularExpression) != nil { return true }
        let verb = #"^(?:(?:(?:kan|vil) du|(?:can|could) you|please) )?(?:(?:lige|kun|bare|venligst|just|only) )*(?:oversæt(?:te)?|gengiv(?:e)?|omskriv(?:e)?|forkort(?:e)?|gentag(?:e)?|parafras[eé]r(?:e)?|formul[eé]r(?:e)?|korrekturlæs(?:e)?|translate|rewrite|rephrase|repeat|render|paraphrase|shorten|proofread)"#
        let target = #"(?: (?:kun|bare|den|det|denne|dette|følgende|nedenstående|tekst(?:en)?|sætning(?:en)?|citat(?:et)?|besked(?:en)?|ordret|kort|høfligt|venligt|the|this|following|sentence|passage|text|verbatim|only|(?:til|på|to|into|in|from|fra) [\p{L}-]+)){0,9}$"#
        return frame.range(of: verb + target, options: .regularExpression) != nil
    }

    /// One quoted passage has already been removed. Keep the entire outer
    /// question anchored so a second request never inherits this exemption.
    static func asksHowToSay(_ frame: String) -> Bool {
        let question = #"(?:hvordan (?:(?:vil(?:le)?|kan|kunne|skal) (?:du|man|jeg) (?:sige|skrive|formulere)|(?:siger|skriver|formulerer) (?:du|man|jeg))|how (?:would|do|can|could) (?:you|i|one) (?:say|write|phrase))"#
        let target = #"(?: (?:denne |den |the )?(?:sætning(?:en)?|tekst(?:en)?|besked(?:en)?|citat(?:et)?|sentence|text|message))? (?:på|in) [\p{L}-]+[.!?]?$"#
        let normalized = frame.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return normalized.range(of: "^" + question + target, options: .regularExpression) != nil
    }

    static func quotedWriting(_ text: String) -> Bool {
        if transformsPassage(text) || AgentLanguage.spellingPassage(in:text) != nil { return true }
        // Multi-span text edits are inert only when the entire outer instruction
        // is an edit. An extra action, reference to a file or target stays out.
        if text.utf8.count <= 4000 {
            let outer = text.lowercased().replacingOccurrences(
                of: #"(?:»[^«»\n]+«|«[^«»\n]+»|“[^“”\n]+”|"[^"\n]+"|'[^'\n]+')"#, with: "§", options: .regularExpression)
            if !text.contains("§"), outer.range(of: #"^\s*§\s*(?:(?:er et citat|is a quote)\s*)?[.:,–-]?\s*(?:skift|ret|erstat|udskift|ændr|replace|change)\s+(?:(?:kun|only)\s+)?§\s+(?:med|til|with|to)\s+§(?:\s+(?:og |and )?(?:giv|vis|return|show)(?: mig| me)? (?:kun |only )?(?:den |the )?(?:nye |new |ændrede )?(?:tekst\w*|sætning\w*|sentence|text))?[.!]?\s*$"#, options:.regularExpression) != nil { return true }
        }
        guard let frame = writingFrame(text),
              frame.range(of:#"\b(?:gem|gemme|send|sende|læs|læse|slet|slette|del|udgiv|opret|tilføj|tilføje|husk|køb|bestil|søg|find|tjek|beregn|hent|kalender|indbakke|mail|fil|dokument|bilag|vedhæft\w*|source|delete|post|publish|save|share|add|read|search|open|create)\b|://"#, options:.regularExpression) == nil else { return false }
        if asksHowToSay(frame) { return true }
        let language = #"^\s*(?:(?:kan|vil) du |(?:can|could) you )?(?:skriv|gengiv|sig|gentag|write|say|render)\s+(?:(?:denne |den |the )?(?:sætning(?:en)?|tekst(?:en)?|besked(?:en)?|citat(?:et)?|sentence|text|message)\s+)?(?:på|til|in|into) [\p{L}-]+[.!?]?\s*$"#
        if frame.split(whereSeparator: \.isWhitespace).joined(separator: " ").range(of: language, options: .regularExpression) != nil { return true }
        let simple = #"^\s*(?:(?:kan|vil) du |(?:can|could) you )?(?:oversæt|oversætte|omskriv|omskrive|forkort|forkorte|translate|rewrite|shorten|rephrase|sig)\s*:?\s*(?:(?:til|på|to|into|in)\s+[\p{L}-]+)?[.?!]?(?:\s*(?:svar kun med|kun|return only|only return)\s+(?:oversættelsen|teksten|the translation|the text)[.?!]?)?\s*$"#
        if frame.range(of:simple,options:.regularExpression) != nil { return true }
        // A self-contained, single-span rewrite can go to the conversational
        // specialist. Leave compound requests, targets and documents to the agent.
        let rewrite = #"^\s*(?:(?:kan|vil) du\s+)?(?:skriv|gengiv|vis|gentag|ret)(?:e)?\s+(?:kun\s+)?(?:den\s+)?(?:sætning(?:en)?|tekst(?:en)?|linje(?:n)?|citat(?:et)?|besked(?:en)?)\s*:?\s*(?:med\s+(?:[\p{L}\d'-]+\s+){1,4}(?:ændret|rettet|skiftet|erstattet)\s+(?:til|med)\s+[\p{L}\d.:'-]+)?[.?!]?\s*$"#
        if frame.range(of:rewrite,options:.regularExpression) != nil,
           frame.range(of:#"\b(?:og|derefter|herefter|bagefter|så|samt)\b"#,options:.regularExpression) == nil { return true }
        if frame.range(of:#"\b(?:erstat\w*|udskift\w*|replace|substitute)\b"#,options:.regularExpression) != nil,
           frame.range(of:#"\b(?:citat\w*|gengiv\w*|anførselstegn|citationstegn|quoted|quotation)\b"#,options:.regularExpression) != nil,
           frame.range(of:#"\b(?:derefter|herefter|bagefter|then)\b"#,options:.regularExpression) == nil { return true }
        let transform = #"\b(?:ordret|oversæt\w*|omskriv\w*|forkort\w*|formul[eé]r\w*|høflig\w*|datid|nutid|ental|flertal|singular|plural|bagfra|stave?\b|uden citationstegn|kortere|(?:kort|egnet) (?:nok )?til|reverse|verbatim|paraphrase|translate|rephrase|rewrite|lav\s+om til|sig\b[^.!?\n]*\bpå\s+[\p{L}-]+)\b"#
        return frame.range(of:transform,options:.regularExpression) != nil &&
            frame.range(of:#"\b(?:og så|derefter|bagefter|herefter|and then|then)\b"#,options:.regularExpression) == nil
    }

    // Language-only requests must not mask a lookup, a write or a second step.
    // Match the request, never imperative verbs in the passage to translate.
    static func isAlphabetQuestion(_ text: String) -> Bool {
        guard text.utf8.count <= 650,
              text.range(of: #"(?i)\b(?:alfabet\w*|alphabet\w*|ordbog\w*|dictionary order)\b"#,options:.regularExpression) != nil,
              text.range(of: #"(?i)\b(?:hvilke?t?|hvad|hvor|hvordan|what|which|how|sortér|sorter|sort|rækkefølge|sæt|bogstav\w*|letter\w*)\b"#, options:.regularExpression) != nil else { return false }
        return text.range(of: #"(?i)\b(?:gem\w*|skriv til|husk|send\w*|slet\w*|køb\w*|opret\w*|del|post|udgiv|find|research|undersøg|søg|slå|brug|tjek|læs|hent|not[eé]r|kalender|indbakke|mail|fil\w*|dokument\w*|bilag|vedhæft\w*|kilde\w*|aktuel\w*|derefter|bagefter|save|delete|share|open|create|add|publish|read|look up|search|then|file|document|source\w*)\b|://"#, options:.regularExpression) == nil
    }

    /// Only self-contained writing and interpretation. New materials, referenced
    /// accounts, action verbs and compound jobs stay on the normal task route.
    static func proseOnly(_ text: String) -> Bool {
        guard text.utf8.count <= 1600 else { return false }
        let frame = (writingFrame(text) ?? text.lowercased())
            .replacingOccurrences(of: #"\b(?:do not|don['’]t) send (?:it|this)\s*[.!]?\s*$"#, with:"",options:.regularExpression)
        guard frame.range(of: #"\b(?:mail\w*|kontakt\w*|konto\w*|send\w*|kalender\w*|fil\w*|dokument\w*|vedhæft\w*|bilag\w*|indbakke\w*|kild\w*|læs|beregn|undersøg|søg|find|tjek|gem\w*|slet\w*|del|udgiv|opret|bestil|hent|book|køb|husk|ændr|derefter|bagefter|efterfølgende|påmind|aktuel\w*|vejret|seneste|today|latest|search|check|save|publish|share|open|delete|read|file|account|post|create|remind|then|email|call|buy|schedule|source\w*)\b|://"#, options: .regularExpression) == nil else { return false }
        if frame.range(of: #"\b(?:what does .{0,80}mean|explain\b|hvad mener .{0,50}med|forklar (?:udtrykket|vendingen|ordet)|hvad (?:gjorde|betyder|mente) .{0,40}egentlig)\b"#, options: .regularExpression) != nil { return true }
        return frame.range(of: #"^(?:(?:kan|vil) du |(?:can|could) you )?(?:skriv\w*|formul[eé]r\w*|write|compose|draft)\b"#, options:.regularExpression) != nil &&
            frame.range(of: #"\b(?:\w*hilsen|lykønskning|takketale|digt|rim|slogan|fødselsdagskort|poem|thank-you|greeting|slogan|invitation|limerick)\b"#, options:.regularExpression) != nil
    }

    static func selfServiceGuide(_ text: String) -> Bool {
        if text.range(of: #"(?i)(?:\bog\b|\band\b|[.?!,])\s*(?:(?:vil|kan|could|can|will)\s+(?:du|you)\s+)?(?:send\w*|gem\w*|del|udgiv|opret\w*|slet\w*|køb|bestil|book|husk|ændr\w*|save|share|publish|create|delete|buy|schedule)\b"#, options: .regularExpression) != nil { return false }
        guard text.utf8.count <= 1000, text.range(of: #"(?i)^\s*(?:hvordan (?:kan|skal) jeg selv|hvordan gør jeg selv|how (?:can|do) i .{0,80}\bmyself)\b"#, options: .regularExpression) != nil else { return false }
        return text.range(of: #"(?i)\b(?:derefter|bagefter|og så|nu|aktuel\w*|tjek|undersøg|søg|find|vis mig|gør det for mig|brug min|then|also|search|check|please do|latest)\b|://"#, options: .regularExpression) == nil
    }

    // Definitions with an explicit privacy boundary need no private lookup,
    // even when the thing being explained is itself a connected service.
    static let privateDefinition = #"(?i)^\s*forklar,?\s+hvad (?:en|et) [\p{L}-]+(?: [\p{L}-]+){0,3} er,? uden at (?:åbne|læse|bruge|tilgå) (?:min|mit|mine) [\p{L}-]+(?: [\p{L}-]+)?[.?!]?\s*$"#

    public static func classify(_ text: String, hasSharedMaterial: Bool) -> Self {
        guard !hasSharedMaterial, text.utf8.count <= 4_000 else { return .automatic }
        if text.range(of: privateDefinition, options: .regularExpression) != nil { return .conversation }
        if quotedWriting(text) || isAlphabetQuestion(text) || proseOnly(text) || selfServiceGuide(text) { return .conversation }
        if AgentContinuation.isIndependentGreeting(text, hasSharedMaterial: false) { return .conversation }
        let value = text.lowercased()
        let tokens = value.split { !$0.isLetter && !$0.isNumber }
        let words = Set(tokens.map(String.init))
        let normalized = tokens.joined(separator: " ")
        if !words.isDisjoint(with: ["gem", "send", "slet", "køb", "book", "opret", "bestil", "publicér", "save", "delete"]) {
            return .automatic
        }
        let precipitation = value.range(of: #"\b(?:regner\s+det|det\s+(?:(?:vil|skal|kan)\s+)?(?:til\s+at\s+)?regne(?:r)?|regnvejr|nedbør)\b"#, options: .regularExpression) != nil
        let weather = precipitation || !words.isDisjoint(with: ["vejret", "vejr", "vejrudsigt", "vejrudsigten", "weather", "forecast"])
        let fresh = !words.isDisjoint(with: ["aktuel", "aktuelle", "seneste", "nu", "today", "tomorrow", "latest"])
            || normalized.contains("i dag") || normalized.contains("i morgen") ||
            normalized.contains("i eftermiddag") || normalized.contains("i aften")
        let explanatory = ["hvad betyder ", "hvad vil det sige ", "hvorfor ", "forklar ", "what does "]
            .contains { normalized.hasPrefix($0) }
        if explanatory {
            if fresh || tokens.contains("og") || tokens.contains("and") ||
                !words.isDisjoint(with: ["find", "søg", "tjek", "læs", "search", "check", "read"]) { return .automatic }
            if AgentResultReview.definitionGuidance(for:text) != nil && AgentLanguage.meaning(in:text) != nil { return .conversation }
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
            && (!words.isDisjoint(with: ["find", "søg", "vis", "hvilke"])
                || normalized.contains("kigge efter") || normalized.contains("kig efter"))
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
        if value.range(of: #"\b(?:saml (?:det |dem |det hele )?(?:ikke|aldrig)|(?:ikke|aldrig|uden at|undlad at|lad være med at) saml\w*)\b"#, options:.regularExpression) != nil { return true }
        if value.range(of:#"\b(?:(?:ikke|aldrig|undlad at|uden at|lad være med at|do not|don't|never)\s+(?:at )?(?:læg\w*|opret\w*|skriv\w*|levere?|aflev\w*|eksport\w*|put|store|create|deliver)|(?:læg|opret|skriv|lev[eé]r|aflev[eé]r|eksport[eé]r)\s+(?:det |den )?(?:ikke|aldrig)|ikke (?:i|som))\b[^.!?\n]{0,80}\b(?:tekstfil|fil|dokument|note|kopi|file|document)\b"#,options:.regularExpression) != nil { return true }
        return value.range(of: #"\b(?:gem (?:den |det |filen |kladden |noget |noget som helst )?(?:ikke|intet|aldrig)|ingen (?:ny |nyt )?(?:fil|dokument|note)|kun (?:et )?svar (?:her|i chatten)|ikke gem(?:me)?|uden at gemme|lad være med at gemme|(?:vis|svar) kun (?:her|i chatten)|(?:do not|never) (?:write|save|create a file)|don't save)\b"#, options: .regularExpression) != nil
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
    public static func requestsCollectionPage(_ text: String) -> Bool {
        guard !AgentChatIntent.quotedWriting(text), !AgentChatIntent.selfServiceGuide(text) else { return false }
        let frame = text.lowercased()
        return frame.range(of: #"\b(?:lav|opret|redig[eé]r|ret|ændr|opdat[eé]r|vis|åbn)\b[^.!?]{0,150}\b(?:collectr|kortbibliotek\w*|samlingsside\w*|kortgitter\w*)\b"#, options: .regularExpression) != nil
    }

    public static func requestsPage(_ text: String) -> Bool {
        if requestsCollectionPage(text) { return true }
        // Expose local Page descriptions only for the user's own request.
        // A web link, "for en uge siden" or a quoted instruction is not a Page.
        guard !AgentChatIntent.quotedWriting(text), !AgentChatIntent.selfServiceGuide(text) else { return false }
        let frame = (AgentChatIntent.writingFrame(text) ?? text.lowercased())
            .replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if frame.range(of: #"\b(?:mine bilfund|dashboard(?:et|s)?|pages|page|nøgletalsside(?:n)?|oversigtsside(?:n)?)\b"#,
                       options: .regularExpression) != nil { return true }
        guard frame.range(of: #"\b(?:webside\w*|hjemmeside\w*|browser\w*|internet\w*|nettet|websted\w*|html|pdf|bog(?:en)?|dokument(?:et)?|rapport(?:en)?|side \d+)\b"#,
                          options: .regularExpression) == nil else { return false }
        // Danish nouns often combine a topic with "side". Require an action
        // and either a section name, a personal subject or an overview.
        let action = #"\b(?:vis|find|åbn|hent|læs|lav|opret|redig[eé]r|ret|opdat[eé]r|tilføj|ændr|slå|aktiv[eé]r|deaktiv[eé]r)(?:e)?\b"#
        let page = #"\b(?:(?:budget|økonomi|projekt|indkøb|plan|udgift|regnskab)s?side(?:n)?|(?:min|mine|vores) (?:[\p{L}-]+ )?side(?:r)?|side(?:n)? (?:med|for|over) (?:(?:et )?overblik|(?:en )?oversigt|min|mit|mine|vores))\b"#
        return frame.range(of: action + #"[^.!?]{0,100}"# + page, options: .regularExpression) != nil
    }
    /// A completion requirement, never a command route or a choice of tools.
    public static func needsSavedArtifact(_ text: String) -> Bool {
        if requestsCollectionPage(text), text.lowercased().range(of: #"^\s*(lav|opret)\b"#, options: .regularExpression) != nil { return true }
        if let last = AgentTaskList.steps(text).last, !forbidsSavedArtifact(text),
           AgentTaskList.isDelivery(last), needsSavedArtifact(last) { return true }
        // Imperatives inside the single passage being translated or paraphrased
        // describe the text, not an instruction to create an artifact.
        if AgentTaskShape.quotedWriting(text) || AgentChatIntent.selfServiceGuide(text) { return false }
        let value = (AgentChatIntent.writingFrame(text) ?? text.lowercased())
            .replacingOccurrences(of: #"(?i)(?:»[^«»\n]+«|«[^«»\n]+»|“[^“”\n]+”|"[^"\n]+"|'[^'\n]+')"#, with: " ", options:.regularExpression)
        let create = #"\b(?:opret|lav|udarbejd|skriv|eksport[eé]r|udskriv|create|make|write)\s+(?:(?:mig|gerne|et|en|nyt|ny|lille|kort|a|an|new)\s+){0,4}(?:dokument|note|fil|rapport|file|document)\b|\b(?:læg|skriv|lev[eé]r|aflev[eé]r|giv|ønsker|vil have|skal bruge|kopi[eé]r|saml|put|write|deliver|copy)\b[^.!?\n]{0,100}\b(?:i|som|til|into|as)\s+(?:en|et|a)\s+(?:ny|nyt|new)\s+(?:fil|note|dokument|file|document)\b"#
        let output = #"\b(?:gem|save)\b|\b(?:skriv|læg|lever|aflev[eé]r|giv|saml|put|deliver|write)\b[^.!?\n]{0,80}\b(?:i|som|in|as) (?:en|et|a) (?:fil|dokument|file|document)\b|\b(?:skal bruge|vil have|want|need) (?:en |et |a )(?:fil|dokument|file|document) (?:med|der|with|containing)\b"#
        let fileDestination = #"\b(?:(?:skal du|kan du|vil du)\b[^.!?\n]{0,115}\bgemme|skal jeg have|vil jeg have)\b[^.!?\n]{0,65}\b(?:i|som) (?:en|et) (?:ny |nyt )?(?:fil|dokument|note)\b"#
        // A first-person passive delivery request is different from asking
        // whether a file has already been saved. Only the user's frame counts.
        let passive = #"^\s*jeg (?:vil|skal|ønsker at) (?:gerne )?have (?![^\n.!?]*\b(?:ikke|aldrig|intet|ingen|uden|allerede|hvis|medmindre|er|har|havde|var|blev|bliver|tidligere)\b)[^\n.!?]{1,130}\bgemt (?:som|i) (?:en |et )?(?:(?:ny|nyt|separat|selvstændig|ordret|uændret|lokal|lokalt) ){0,3}(?:tekstfil|fil|dokument|note|kopi)\b[^?\n]*$"#
        let delegated = #"^\s*(?:brug|benyt|anvend)\s+(?![^.!?\n]*\b(?:ikke|uden|aldrig|hvis|undlad|ingen|intet|medmindre|hvordan)\b)[^.!?\n]{1,100}\btil at (?:gemme|oprette|skrive) (?:et |en )?(?:ny |nyt )?(?:dokument|fil|note|rapport)\b[^?\n]*$"#
        guard value.range(of: delegated, options: .regularExpression) != nil ||
              value.range(of: output, options: .regularExpression) != nil ||
              value.range(of: passive, options: .regularExpression) != nil ||
              value.range(of: fileDestination, options:.regularExpression) != nil ||
              value.range(of: create, options:.regularExpression) != nil else { return false }
        return !forbidsSavedArtifact(text)
    }

    /// Writing an owned document requires a user instruction. Neither a plan
    /// nor instructions inside the source can turn a lookup into a write.
    public static func permitsDocument(_ task: AgentRecord) -> Bool {
        guard task.contextOnlyTurn != true, task.readOnlyTurn != true, task.isSharedExcerpt != true,
              !forbidsSavedArtifact(in:task) else { return false }
        if task.editKind != nil, let id = task.deliveredDocumentID, !task.deletedResults.contains(id),
           task.receipts.contains(where: { $0.id == id && $0.tool == "document_create" && $0.verified && $0.changesData }) {
            return true
        }
        // A trusted client may explicitly request file delivery through the
        // UI even when the typed question alone is a comparison. The model
        // cannot set requiresArtifact. Explicit refusal still wins above.
        if let requested = task.requiresArtifact { return requested }
        return ([task.goal] + task.clarifications).contains(where: needsSavedArtifact)
    }

    public static func permitsWorkspaceLookup(_ task: AgentRecord) -> Bool {
        let request = task.userRequest
        if AgentDelivery.needsAttachment(task,required:[]) { return false }
        if request.range(of: #"(?i)\b(?:uden (?:at )?(?:bruge |læse )?|(?:brug|læs|åbn|søg|kig) ikke (?:i )?)(?:mit |mine )?(?:arbejdsrum\w*|filer\w*|workspace)\b"#, options:.regularExpression) != nil { return false }
        if request.range(of: #"(?i)\b(?:arbejdsrum\w*|workspace|mine filer|mine noter|gemte filer|gemte noter|my files|my notes)\b"#, options:.regularExpression) != nil { return true }
        if task.hasSharedFile == true || task.filePassageIndex?.isEmpty == false || task.photoInput != nil ||
           AgentMailEvidence.requested(in:request) || AgentMailEvidence.referencesThread(request) ||
           AgentChatIntent.classify(request,hasSharedMaterial:false) == .publicLookup { return false }
        // Writing a new file does not grant permission to enumerate old ones.
        // Require an identifiable source, a lookup, or a continued file task.
        if task.receipts.contains(where: { $0.tool == "workspace_read" && $0.verified && !task.deletedResults.contains($0.id) }) { return true }
        return request.range(of: #"(?i)\b(?:filen|filer(?:ne)?|dokument(?:et|erne|er)|noterne|notatet|teksterne|tilbuddene|begge tilbud|de to tilbud|files|documents|the file|my document)\b|\.(?:txt|csv|json|pdf|docx|md|log)\b|\b(?:fra|ifølge|læs|åbn|gennemgå|find|read|open|from)\b[^.!?\n]{0,60}\b(?:fil|dokument|note|rapport|notat|file|document)\b"#,options:.regularExpression) != nil
    }

    static func permitsFileCalculation(_ task: AgentRecord) -> Bool {
        let query = task.userRequest
        guard query.range(of: #"(?i)\b(?:arbejdsrum\w*|workspace|mine filer|mine noter)\b"#,options:.regularExpression) != nil,
              task.requiresArtifact != true, task.clarifications.isEmpty else { return true }
        // Keep calculations for quantities, comparisons and actual arithmetic.
        // A request to quote a fact from a private file needs only read access.
        return query.range(of: #"(?i)\b(?:beregn\w*|regn\w*|udregn\w*|omregn\w*|sum\w*|samle[td]\w*|total\w*|gennemsnit\w*|forskel\w*|hvor (?:meget|mange|længe|lang\w*|stor\w*)|i alt|tilsammen|[a-zæøå]*pris\w*|billig\w*|dyr\w*|sammenlign\w*|sammenhold\w*|tæl\w*|antal\w*|procent\w*|calculate|convert|compare|average|how much|how many|cost\w*)\b|[+*/%=]|\d\s*-\s*\d"#,options:.regularExpression) != nil
    }
    /// The small local writer gets just the copy brief. A *complete*
    /// negative instruction about accounts or sending may be left out of
    /// that brief. The original task still governs tools, evidence and review.
    static func unsentBrief(_ text: String) -> String? {
        guard text.utf8.count <= 4_000,
              text.rangeOfCharacter(from: CharacterSet(charactersIn:"“”«»\"")) == nil,
              text.range(of: #"(?i)\b(?:skriv|skrive|formul[eé]r|udform|lav|forfat)\s+(?:(?:en|et|gerne|mig|kort|venlig|høflig|lille|nyt|ny|professionel|uformel)\s+){0,5}(?:besked|brev|sms|svarudkast|udkast|kladde|svar)\b"#, options:.regularExpression) != nil else { return nil }
        let negative = #"(?i)(?:^|(?<=[.!?\n])\s*)(?:send (?:intet|(?:den |det |noget )?ikke)|(?:du )?(?:må|skal) ikke (?:(?:åbne|læse|bruge) (?:min )?(?:mail|indbakke|kalender) (?:eller|og) )?sende)(?: (?:den|det|noget|endnu))?(?:[.!]|$)|\s+uden at sende(?: (?:den|det|noget))?(?=[.!?]|$)"#
        let brief = text.replacingOccurrences(of:negative, with:" ", options:.regularExpression)
            .trimmingCharacters(in:.whitespacesAndNewlines)
        guard brief != text.trimmingCharacters(in:.whitespacesAndNewlines),
              !needsSavedArtifact(text), !calculation(brief),
              brief.range(of: #"(?i)\b(?:kontakt\w*|vedhæft\w*|bilag\w*|oplysning\w*|kild\w*|aktuel\w*|mail\w*|kalender\w*|indbakke\w*|søg\w*|find\w*|tjek\w*|læs\w*|hent\w*|send\w*|del|beregn\w*|regn|gem\w*|slet\w*|køb\w*|bestil\w*|web\w*|nyhed\w*|husk|book\w*|fil\w*|dokument\w*|arbejdsrum\w*|notat\w*|seneste|mine|min|fra|ifølge|åbn\w*|opret\w*|planlæg\w*|offentliggør\w*|udgiv\w*|slå op|hvad er|https?)\b|://"#, options:.regularExpression) == nil else { return nil }
        return brief
    }

    /// Conversation is allowed without receipts; actual operations never get that exemption.
    /// Text written directly for the chat does not prove that an external
    /// action took place. Keep evidence mandatory for requests about real data.
    static func inlineWriting(_ text: String) -> Bool {
        let inline = text.range(of: #"(?i)\b(?:bare|kun) (?:selve )?(?:teksten|svaret|udkastet|beskeden) (?:her|i chatten)\b"#, options: .regularExpression) != nil
        if unsentBrief(text) != nil { return true }
        guard (inline || forbidsSavedArtifact(text)), !needsSavedArtifact(text) else { return false }
        let lower = text.lowercased()
        return lower.range(of: #"\b(?:skriv|formuler|formulér|write|draft)\b"#, options:.regularExpression) != nil &&
            lower.range(of: #"\b(?:kontakt\w*|vedhæft\w*|bilag\w*|oplysning\w*|kild\w*|aktuel\w*|mail\w*|aftal\w*|kalender\w*|søg\w*|find|tjek|læs|hent|send|del|beregn|regn|gemt|slet|køb|bestil|web\w*|nyhed\w*|husk|book|search|read|delete|buy|current|latest|https?)\b"#, options:.regularExpression) == nil
    }

    static func calculation(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(?:beregn|regn|udregn|udregne|calculate|regne|omregn|(?:brug|lav|via|med) (?:en )?(?:ud)?beregning)\b"#, options:.regularExpression) != nil &&
            text.rangeOfCharacter(from:.decimalDigits) != nil
    }

    public static func needsEvidence(_ text: String) -> Bool {
        if AgentTaskShape.quotedWriting(text) || inlineWriting(text) { return false }
        let intent = AgentChatIntent.classify(text, hasSharedMaterial: false)
        if intent == .conversation { return false }
        if calculation(text) { return true }
        if intent == .publicLookup { return true }
        if AgentMailEvidence.requestsLookup(text) { return true }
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
        !effectClaimsAreSupported(answer, by: [])
    }

    /// Validate only claims in the assistant's own account of what it did.
    /// A source lookup cannot prove a write. Saving a draft cannot prove a send.
    static func effectClaimsAreSupported(_ answer: String, by receipts: [AgentReceipt]) -> Bool {
        let tools = Set(receipts.filter { $0.verified && $0.changesData }.map(\.tool))
        let lower = answer.lowercased()
        func claims(_ verbs: String) -> Bool {
            let prefix = #"\b(?:jeg\s+har|nu\s+har\s+jeg|i\s+have|i['’]ve)\s+(?:(?:nu|allerede|just|already)\s+)?"#
            return lower.range(of: prefix + "(?:" + verbs + #")\b"#, options: .regularExpression) != nil
        }
        if claims("sendt|sent|afsendt") || lower.range(
            of: #"\b(?:mailen|beskeden|kladden|udkastet)\s+(?:er|blev)\s+(?:nu\s+)?(?:af)?sendt\b"#,
            options: .regularExpression) != nil {
            if tools.isDisjoint(with: ["send", "mail_send"]) { return false }
        }
        if claims("slettet|deleted"), !tools.contains("delete") { return false }
        if claims("flyttet|moved"), !tools.contains("move") { return false }
        if claims("booket|booked"), !tools.contains("calendar_create") { return false }
        // A missing save receipt says nothing about files that already exist.
        if lower.range(of:#"\b(?:filen|dokumentet|teksten|notatet)\s+(?:er|var|blev|findes)\s+(?:heller )?ikke\s+(?:(?:tidligere|allerede) )?(?:gemt|oprettet|i (?:dit )?arbejdsrum)\b"#,options:.regularExpression) != nil,
           !receipts.contains(where: { $0.verified && $0.tool == "workspace_list" }) { return false }
        if lower.range(of:#"\b(?:filen|dokumentet|teksten|notatet)\s+(?:er|blev)\s+(?:nu )?(?:gemt|oprettet)\b"#,options:.regularExpression) != nil,
           tools.isDisjoint(with:["document_create","workspace_write","document_update"]) { return false }
        return !tools.isEmpty || !claims("gemt|saved|oprettet|created")
    }
}


// Recognize a whole checklist only. Never strip quotations from embedded source text.
public enum AgentPublicPrice {
    public static func query(_ text:String, previous:String?) -> String? {
        func safe(_ value:String) -> Bool {
            value.count <= 150 && value.range(of:#"^[\p{L}\d .?+-]+$"#,options:.regularExpression) != nil &&
            value.range(of:#"(?i)\b(min|mit|mine|vores|my|konto|privat|egen|mail|gmail|adresse|password|token|key|kode|cpr|ikke|uden|offline|never|without|hemmelig|telefonnummer)\b|\d{7}|[\p{L}\d-]{32}|\.\p{L}"#,options:.regularExpression) == nil
        }
        let price = #"(?i)^(?:hvad koster |hvad er prisen på |pris på |how much is |how much does |price of )\p{L}"#
        guard safe(text) else { return nil }
        if text.range(of:price,options:.regularExpression) != nil { return text }
        guard let previous, safe(previous), previous.range(of:price,options:.regularExpression) != nil else { return nil }
        let detail = text.replacingOccurrences(of:#"(?i)^(?:(?:kan du |vil du )?(?:finde?|vise?) (?:en|et|den|det) |hvad med |(?:can you )?find one |what about )"#,with:"",options:.regularExpression)
        guard detail.range(of:#"(?i)^(med|under|til højst|with|below) .+"#,options:.regularExpression) != nil else { return nil }
        let combined = previous.trimmingCharacters(in:CharacterSet(charactersIn:"?.")) + " " + detail
        return safe(combined) ? combined : nil
    }
}

public enum AgentTaskList {
    static func steps(_ text: String) -> [String] {
        guard text.utf8.count <= 8000 else { return [] }
        let source = text.trimmingCharacters(in:.whitespacesAndNewlines)
        var lines = source.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.count == 1, let marker = source.range(of:#"^1[.)]\s+"#,options:.regularExpression) {
            let suffix = source[marker].dropFirst().prefix(1)
            let separator = suffix == "." ? #"(?i)\s+(?=\d{1,2}\.\s+(?!(?:jan(?:uar|uary)?|feb(?:ruar|ruary)?|mar(?:ts|ch)?|apr(?:il)?|maj|may|jun[ie]?|jul[iy]?|aug(?:ust)?|sep(?:t(?:ember)?)?|okt(?:ober)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?|kvartal|sal|plads|gang)\b))"# : #"\s+(?=\d{1,2}\)\s+)"#
            lines = source.replacingOccurrences(of:separator,with:"\n",options:.regularExpression).components(separatedBy:"\n")
            guard lines.enumerated().allSatisfy({ $0.element.hasPrefix("\($0.offset+1)\(suffix)") }) else { return [] }
        }
        // Reject ambiguous numbered lists before creating a document.
        if lines.first?.range(of:#"^\d{1,2}[.)]\s+"#,options:.regularExpression) != nil {
            guard lines.enumerated().allSatisfy({ $0.element.hasPrefix("\($0.offset+1).") || $0.element.hasPrefix("\($0.offset+1))") }) else { return [] }
        }
        guard (2...16).contains(lines.count) else { return [] }
        var result: [String] = []
        for line in lines {
            guard let marker = line.range(of: #"^(?:[-*•]|\d{1,2}[.)])\s+"#, options: .regularExpression) else { return [] }
            var part = String(line[marker.upperBound...])
            if let first = part.first, let last = part.last, part.count >= 2,
               ["»«","«»","“”","\"\""].contains(String(first) + String(last)) {
                part = String(part.dropFirst().dropLast()).trimmingCharacters(in:.whitespaces)
            }
            guard !part.isEmpty, part.range(of: #"(?i)^(?:oversæt|omskriv|citer|gengiv|analysér|translate|rewrite|quote)\b.*:\s*$"#, options:.regularExpression) == nil else { return [] }
            result.append(part)
        }
        return result
    }

    static func isDelivery(_ step: String) -> Bool {
        step.range(of: #"(?i)^(?:saml|gem|lav|opret|skriv|save|create|make)\b[^!?]*\b(?:dokument|fil|rapport|note|document|file)\b[.!]?$"#, options:.regularExpression) != nil &&
        step.range(of: #"(?i)\b(?:ikke|hvis|aldrig|if|never|unless|not)\b"#, options:.regularExpression) == nil
    }

    private static func partsForPlanning(_ text: String, document: Bool) -> [String] {
        var parts = steps(text)
        if parts.isEmpty, !document, text.utf8.count <= 4000, text.trimmingCharacters(in:.whitespacesAndNewlines).hasSuffix("?") {
            let questions = text.split(separator:"?").map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if (2...8).contains(questions.count), questions.allSatisfy({
                $0.range(of:#"(?i)^(hvad|hvor\p{L}*|hvordan|hvem|hvilke\p{L}*|kan|er|skal|what|how|where|why|when|who|can|is|do)\s+"#,options:.regularExpression) != nil
            }) { parts = questions.map { $0 + "?" } }
        }
        // Planning hint only. Never infer permission to create a file or run a tool.
        if parts.isEmpty, !document, text.utf8.count <= 4000,
           text.range(of: #"[:"“”»«\n;]|(?i:\b(?:hvis|ikke|aldrig|medmindre)\b)"#, options: .regularExpression) == nil {
            let action = #"(?i)^(?:planlæg|find|sammenlign|beregn|forklar|beskriv|opsummér|opsummer|lav|gør|foreslå|vurder)\s+\S"#
            let clauses = text.replacingOccurrences(of: #"(?i)(?:[.!?]\s+|,\s*|\s+og\s+)(?:og\s+)?(?:derefter\s+|så\s+|til sidst\s+)?"#, with:"\n", options:.regularExpression)
                .components(separatedBy:"\n").map { $0.trimmingCharacters(in:.whitespaces) }
            if (2...8).contains(clauses.count), clauses.allSatisfy({ $0.range(of:action,options:.regularExpression) != nil }) {
                parts = clauses
            }
        }
        return parts
    }

    /// Keep the user's text in the user message, not in the chat's higher-priority rules.
    public static func conversationHint(_ text: String) -> String {
        let count = partsForPlanning(text, document: false).count
        guard count > 1 else { return "" }
        return "\nBeskeden har \(count) dele. Besvar dem i rækkefølge og brug tidligere delresultater. Hvis en del er blokeret, så forklar det kort og besvar resten. Påstå ikke, at du har udført handlinger."
    }

    static func guide(_ text: String, document: Bool) -> String {
        let parts = partsForPlanning(text, document: document)
        guard !parts.isEmpty else { return "" }
        let list = parts.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator:"\n")
        var hint = "\nUdfør punkterne i rækkefølge. Senere ændringer gælder det foregående resultat. Giv et konkret svar på hvert punkt. Hvis ét trin er blokeret, udfør de øvrige.\n" + list
        if document { hint += "\nBrug document_create med title og text. Skriv ét nummereret afsnit pr. indholdsopgave med en kort overskrift og højst 60 ord. Ingen gentagelser. Ingen kvittering i teksten. Ved planer: brug ugedage og konkrete aktiviteter uden opdigtede datoer. Ved besparelser i kroner: brug en tabel | Post | Før | Efter | med ét heltal pr. pris. Ingen sumrække. Appen summerer. Efter skal være billigere. Afslut med den sidste indholdsopgave." }
        return hint
    }

    static func wantsSavings(_ goal: String) -> Bool {
        !steps(goal).isEmpty && goal.range(of: #"(?i)\b(?:billigere|besparelse|spar penge|reduc[eé]r prisen|cheaper|reduce costs)\b"#, options:.regularExpression) != nil &&
        goal.range(of: #"(?i)\b(?:kr|kroner|DKK)\b"#, options:.regularExpression) != nil
    }

    struct BudgetDraft: Decodable {
        struct Item: Decodable { let name:String; let before:Int; let after:Int }
        let title:String
        let sections:[String:String]
        struct Prices:Decodable { let costs:[Item] }
    }

    static func budgetLimit(_ goal:String) -> Int? {
        let first = steps(goal).first ?? ""
        let prices = first.matches(of: #/(?i)\b[0-9]+(?:\.[0-9]{3})*\s*(?:kr|dkk|kroner)\b/#)
        guard prices.count == 1, let match = prices.first,
              !first.contains(","), let amount = Int(match.output.filter(\.isNumber)), amount > 0 else { return nil }
        return amount
    }

    static func duration(_ goal:String) -> Int? {
        let first = steps(goal).first?.lowercased() ?? ""
        if let n = first.firstMatch(of:#/\b([1-7])\s*(?:dage|days|dages)\b/#) { return Int(n.1) }
        return first.contains("weekend") ? 2 : nil
    }

    static func budgetRequest(_ goal:String) -> String? {
        let parts = steps(goal)
        guard wantsSavings(goal), let limit = budgetLimit(goal), parts.count >= 3,
              let last = parts.last, isDelivery(last),
              goal.range(of:#"(?i)\b(mail|gmail|send|søg|online|nettet|web|aktuelle|book|bestil|køb|kalender|hent|læs|filen|search|email|https?)\b"#,options:.regularExpression) == nil else { return nil }
        let keys = parts.dropLast().map { "\"\($0.replacingOccurrences(of:"\"",with:""))\":\"...\"" }.joined(separator:",")
        return """
        Udfyld denne JSON på dansk. Bevar nøglerne ordret. Erstat hver ... med det konkrete svar på den tilhørende opgave.
        {"title":"...","sections":{\(keys)}}
        \(duration(goal).map { count in "Første svar skal indeholde alle disse overskrifter med en aktivitet under hver: " + (1...count).map { "Dag \($0):" }.joined(separator:" ") } ?? "")
        For planer angiv aktiviteter dag for dag. For lister skriv mindst fem konkrete ting adskilt af komma. Beskriv ændringer uden tal. Beløb og besparelser beregnes separat. Ingen datoer eller priser i tekst. Antag aldrig at en tjeneste er gratis. Undgå påstande om priser og åbningstider. Budgetramme \(limit).
        """

    }

    static func costRequest(_ raw:String, goal:String) -> String? {
        guard let draft = try? JSONDecoder().decode(BudgetDraft.self,from:Data(raw.utf8)),
              let limit = budgetLimit(goal), raw.count < 4000 else { return nil }
        return """
        Estimér samtlige udgifter i kroner for oplægget nedenfor. Medtag alle aktiviteter og transport, mad og overnatning hvis relevant. Medtag mindst to poster. Oplys hele beløb før og efter besparelsen. Summen før må højst være \(limit). Efter skal være billigere. Ingen sumrække. Kun JSON som {"costs":[{"name":"post A","before":100,"after":80},{"name":"post B","before":50,"after":30}]}.
        \(draft.title)
        \(draft.sections.sorted(by: { $0.key < $1.key }).map(\.value).joined(separator:"\n"))
        """
    }

    static func budgetCall(_ raw:String, costs:String, goal:String) -> String? {
        guard let prices = try? JSONDecoder().decode(BudgetDraft.Prices.self,from:Data(costs.utf8)) else { return nil }
        guard let draft = try? JSONDecoder().decode(BudgetDraft.self,from:Data(raw.utf8)),
              let limit = budgetLimit(goal), draft.sections.count == steps(goal).count-1,
              (2...30).contains(prices.costs.count), (1...90).contains(draft.title.count) else { return nil }
        let tasks = steps(goal).dropLast()
        let parts = tasks.compactMap { draft.sections[$0.replacingOccurrences(of:"\"",with:"")]?.trimmingCharacters(in:.whitespacesAndNewlines) }
        guard parts.count == tasks.count else { return nil }
        if let days = duration(goal), let first = parts.first {
            guard (1...days).allSatisfy({ first.lowercased().contains("dag \($0):") }) else { return nil }
        }
        guard Set(parts.map { $0.lowercased() }).count == parts.count,
              parts.allSatisfy({ (10...800).contains($0.count) && !$0.contains("|") &&
                $0.range(of:#"(?i)\d\s*(kr|dkk|kroner)\b"#,options:.regularExpression) == nil }) else { return nil }
        var names = Set<String>()
        var text = parts.enumerated().map { "\($0.offset+1). \($0.element)" }.joined(separator:"\n\n")
        text += "\n\nBudgetoverslag i kr. (ikke livepriser)\n| Post | Før | Efter |\n| --- | --- | --- |"
        for row in prices.costs {
            let name = row.name.trimmingCharacters(in:.whitespacesAndNewlines)
            guard (1...65).contains(name.count), !name.contains("|"), !name.contains(where:\.isNewline),
                  names.insert(name.lowercased()).inserted, (0...999999999).contains(row.before),
                  (0...999999999).contains(row.after) else { return nil }
            text += "\n| \(name) | \(row.before) | \(row.after) |"
        }
        guard checkedTable(text,requireSavings:true,limit:limit) != nil,
              let data = try? JSONSerialization.data(withJSONObject:["tool":"document_create","input":["title":draft.title,"text":text]]) else { return nil }
        return String(data:data,encoding:.utf8)
    }

    static func checkedTable(_ text: String, requireSavings: Bool = false, limit:Int? = nil) -> String? {
        var lines = text.components(separatedBy: "\n")
        func cells(_ line: String) -> [String] {
            line.split(separator: "|").map { $0.replacingOccurrences(of:"*",with:"").trimmingCharacters(in:.whitespaces) }
        }
        guard let start = lines.firstIndex(where: { cells($0.lowercased()) == ["post","før","efter"] }) else { return nil }
        var i = start + 1
        var before = 0, after = 0, count = 0
        while i < lines.count, lines[i].contains("|") {
            let row = cells(lines[i])
            guard row.count == 3 else { return nil }
            if row.allSatisfy({ $0.allSatisfy { "-:".contains($0) } }) { i += 1; continue }
            if ["sum","total","i alt","samlet pris","samlet","totalt","totalpris","samlet beløb"].contains(row[0].lowercased()) { lines.remove(at:i); continue }
            func number(_ value: String) -> Int? {
                guard value.range(of:#"^\d{1,9}(?:\.\d{3}){0,2}(?: kr\.?)?$"#,options:.regularExpression) != nil,
                      let n = Int(value.filter(\.isNumber)), n <= 999999999 else { return nil }
                return n
            }
            guard count < 100, let x = number(row[1]), let y = number(row[2]) else { return nil }
            before += x; after += y; count += 1; i += 1
        }
        guard count > 0, before <= (limit ?? Int.max), !requireSavings || after < before else { return nil }
        lines.insert("| I alt | \(before) | \(after) |",at:i)
        if before > after { lines.insert("\nBesparelse: \(before - after) kr.",at:i+1) }
        return lines.joined(separator:"\n")
    }
}
