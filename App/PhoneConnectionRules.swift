import Foundation

enum PhoneConnectionRules {
    static func server(_ input: String) -> URL? {
        guard input.utf8.count <= 1024, let c = URLComponents(string: input),
              c.scheme == "https", c.port == nil || c.port == 443,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              let name = c.host?.lowercased(), name.utf8.count <= 253,
              name.range(of: #"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$"#, options: .regularExpression) != nil,
              !["localhost","local","internal","invalid","home","lan","arpa","test","onion"].contains(String(name.split(separator: ".").last ?? "")),
              !input.contains("\\"), let result = c.url, result.host?.lowercased() == name else { return nil }
        return result
    }

    static func callback(_ url: URL, redirect: URL, state: String) -> String? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme == redirect.scheme, c.host == redirect.host, c.path == redirect.path,
              c.port == nil, c.user == nil, c.password == nil, c.fragment == nil,
              let args = c.queryItems, !args.contains(where: { $0.name == "error" }),
              args.filter({$0.name == "state"}).count == 1, args.first(where: {$0.name == "state"})?.value == state,
              args.filter({$0.name == "code"}).count == 1,
              let code = args.first(where: {$0.name == "code"})?.value, !code.isEmpty, code.count <= 8192 else { return nil }
        return code
    }

    static func form(_ fields: [String:String]) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.keys.sorted().map { key in
            key + "=" + (fields[key]?.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
        }.joined(separator: "&")
    }

    // Never treat a service mention or a negated instruction as permission to fetch data.
    static func asksForLookup(_ request: String) -> Bool {
        guard request.utf8.count <= 12000,
              request.range(of: #"(?i)\b(uden|ikke|aldrig|undlad|drop|hverken|without|don['’]t|do not|never|avoid|except|skip)\b"#, options: .regularExpression) == nil,
              request.range(of: #"(?i)\b(hvordan|tutorial|hjælp til|hvordan kan|how to|how do|guide til)\b"#, options: .regularExpression) == nil else { return false }
        return request.range(of: #"(?i)\b((vis|søg|find|åbn|hent|tjek|læs|undersøg|sammenlign)e?|list|se|gennemgå|hvilke|hvad er mine|hvad har jeg|show|check|read|fetch|search|what are my)\b"#, options: .regularExpression) != nil
    }

    static func outlookOnly(_ text: String) -> Bool {
        mentioned("Outlook", in: text) && !mentioned("Gmail", in: text)
    }

    static func inboxQuery(_ raw: String, request: String) -> String {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // A small model can echo the question instead of supplying Gmail search syntax.
        // Only normalise generic inbox requests. Never discard an address, date or subject.
        let aliases: Set<String> = ["new", "latest", "inbox", "indbakke", "nyeste", "seneste", "nye", "unread", "ulæste"]
        func words(_ text: String) -> [String] {
            text.lowercased().split { $0.isWhitespace || "?!.,-‑".contains($0) }.map(String.init)
        }
        let generic = Set("kan du vil gerne har jeg fået er der noget nye nyt ny nyeste seneste sidste ulæst ulæste i min indbakke indbakken gmail mail mails e som skal tage stilling til se tjek tjekke læs læse vis vise mine mig nogen nogle beskeder kræver svar handling reagere på vigtigt vigtige find hente hent gennemgå do i have any new latest unread emails email my inbox check show me messages that need attention".split(separator:" ").map(String.init))
        let echo = words(query) == words(request) && !query.isEmpty && words(request).allSatisfy(generic.contains)
        guard aliases.contains(query.lowercased()) || echo,
              request.range(of: #"(?i)\b(fra|om|emne|afsender|from|subject|about|sender)\b"#, options: .regularExpression) == nil,
              request.range(of: #"(?i)\b(indbakke\w*|inbox|ny[et]?|nyeste|seneste|ulæste?|new|latest|unread|gmail|mails?|emails?)\b"#, options: .regularExpression) != nil else { return query }
        return request.range(of: #"(?i)\b(ulæste?|unread)\b"#, options:.regularExpression) == nil ? "in:inbox" : "in:inbox is:unread"
    }

    static func mentioned(_ service: String, in request: String) -> Bool {
        let words = service.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else { return false }
        let pattern = #"(?<![\p{L}\d])"# + words.joined(separator: #"[\s._-]*"#) + #"(?![\p{L}\d])"#
        return request.lowercased().range(of: pattern, options: .regularExpression) != nil
    }
}
