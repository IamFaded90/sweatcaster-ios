import Foundation

/// Decodes the read-only phone tools without treating a failed/malformed lookup as an empty inbox.
enum AgentInternetPayload {
    enum Failure: Error { case malformed, missingMessage, noSources }
    struct Page {
        let title: String
        let url: URL
        let text: String
        let readPage: Bool
        var publishedAt: String? = nil
    }
    struct Mail {
        let id, sender, subject, timestamp: String
        let threadID: String?
    }
    struct Message {
        let id, text: String
        let threadID: String?
        let complete: Bool
    }

    static func identifier(_ value: Any?) -> String? {
        guard let value = value as? String,
              value.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    static func object(_ output: [String: Any]) -> [String: Any] {
        (output["response_data"] as? [String: Any]) ?? output
    }

    static func searchNeedsConsent(_ connection: [String: Any], slug: String) -> Bool {
        guard let instant = connection["instant_account"] as? [String: Any] else { return false }
        let prices = instant["prices"] as? [String: [String: Any]] ?? [:]
        return (prices[slug]?["discount"] as? String) != "100"
    }

    static func pages(_ output: [String: Any], extracted: Bool) throws -> [Page] {
        guard let rows = object(output)["results"] as? [[String: Any]] else { throw Failure.malformed }
        var seen = Set<URL>()
        let pages = rows.prefix(20).compactMap { row -> Page? in
            guard let raw = row["url"] as? String, let url = URL(string: raw),
                  ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
                  url.user == nil, url.password == nil, seen.insert(url).inserted else { return nil }
            let text = ((row[extracted ? "raw_content" : "content"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return Page(title: String(((row["title"] as? String) ?? url.host ?? "Kilde").prefix(300)),
                        url: url, text: String(text.prefix(extracted ? 8_000 : 1_400)), readPage: extracted,
                        publishedAt: (row["published_date"] ?? row["publishedAt"]) as? String)
        }
        guard !pages.isEmpty else { throw Failure.noSources }
        return Array(pages.prefix(5))
    }

    enum WebFailure: LocalizedError {
        case disabled, publicURLRequired, noSources, unavailable

        var errorDescription: String? {
            switch self {
            case .disabled: "Vælg en tilgængelig søgetjeneste under Internet uden PC."
            case .publicURLRequired: "Brug et offentligt HTTPS-link uden adgangsnøgle eller privat deling."
            case .noSources: "Søgningen gav ingen læsbare kilder. Prøv et andet søgeord eller link."
            case .unavailable: "Exas gratis søgning svarede ikke. Prøv igen senere."
            }
        }
    }

    static func exaURL(_ value: String) -> URL? {
        guard let url = AssistantWatchRequest.url(value),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.fragment == nil else { return nil }
        let privateParameters: Set<String> = ["token", "access_token", "auth", "authorization", "key", "api_key",
            "apikey", "signature", "sig", "password", "session", "sessionid", "code", "share_token"]
        guard !(parts.queryItems ?? []).contains(where: {
            let name = $0.name.lowercased()
            return privateParameters.contains(name) || name.hasPrefix("x-amz-") || name.hasPrefix("x-goog-")
        }) else { return nil }
        return url
    }

    /// The hosted search tool returns labelled highlights in MCP text blocks.
    /// Attribute each block to its own URL and keep search hits marked as excerpts.
    static func exaPages(_ content: [String], readURL: URL?) throws -> [Page] {
        var pages = [Page]()
        var seen = Set<URL>()
        for item in content.prefix(5) {
            let text = String(item.prefix(70_000)).replacingOccurrences(of: "\r\n", with: "\n")
            if let readURL {
                let header = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
                guard header.count == 3, header[0].hasPrefix("# "), header[1] == "URL: " + readURL.absoluteString else { continue }
                let body = header[2].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !body.isEmpty else { continue }
                return [.init(title: String(header[0].dropFirst(2).prefix(300)), url: readURL,
                              text: String(body.prefix(8_000)), readPage: true)]
            }
            guard text.hasPrefix("Title: ") else { continue }
            for block in String(text.dropFirst(7)).components(separatedBy: "\n---\n\nTitle: ").prefix(10) {
                let header = block.split(separator: "\n", maxSplits: 4, omittingEmptySubsequences: false)
                guard header.count == 5, header[1].hasPrefix("URL: "), header[2].hasPrefix("Published: "),
                      header[3].hasPrefix("Author: "), let url = exaURL(String(header[1].dropFirst(5))) else { continue }
                let body = String(header[4])
                guard body.hasPrefix("Highlights:\n") || body.hasPrefix("Text:\n"),
                      let newline = body.firstIndex(of: "\n") else { continue }
                let excerpt = body[body.index(after: newline)...].split(whereSeparator: \.isNewline).compactMap { line -> String? in
                    let clean = line.trimmingCharacters(in: .whitespaces)
                    return clean.isEmpty ? nil : clean
                }.joined(separator: " · ")
                guard !excerpt.isEmpty, seen.insert(url).inserted else { continue }
                pages.append(.init(title: String(header[0].prefix(300)), url: url, text: String(excerpt.prefix(1_400)), readPage: false,
                                   publishedAt: String(header[2].dropFirst(11).prefix(40))))
                if pages.count == 5 { return pages }
            }
        }
        guard !pages.isEmpty else { throw WebFailure.noSources }
        return pages
    }

    static func mails(_ output: [String: Any]) throws -> [Mail] {
        guard let rows = object(output)["messages"] as? [[String: Any]] else { throw Failure.malformed }
        var seen = Set<String>()
        let mails = rows.prefix(40).compactMap { row -> Mail? in
            guard let id = identifier(row["messageId"] ?? row["id"]), seen.insert(id).inserted else { return nil }
            let headers = headers(row["payload"] as? [String: Any] ?? [:])
            return Mail(id: id, sender: String(((row["sender"] as? String) ?? headers["from"] ?? "").prefix(300)),
                        subject: String(((row["subject"] as? String) ?? headers["subject"] ?? "").prefix(350)),
                        timestamp: timestamp(row), threadID: identifier(row["threadId"]))
        }
        if !rows.isEmpty && mails.isEmpty { throw Failure.malformed }
        return Array(mails.prefix(12))
    }

    static func message(_ output: [String: Any], expectedID: String, textLimit: Int = 12_000) throws -> Message {
        let row = object(output)
        guard identifier(row["messageId"] ?? row["id"]) == expectedID else { throw Failure.missingMessage }
        let payload = row["payload"] as? [String: Any] ?? [:]
        let plain = body(payload, mime: "text/plain")
        let supplied = (row["messageText"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let html = body(payload, mime: "text/html")
        let full = !plain.isEmpty ? plain : !supplied.isEmpty ? supplied : htmlText(html)
        let snippet = row["snippet"] as? String ?? ""
        let text = full.isEmpty && !snippet.isEmpty ? "Kort uddrag fra mailen:\n" + snippet : full
        let clipped = text.count > textLimit ? String(text.prefix(max(0, textLimit))) + "\n\nResten kan læses i Gmail." : text
        return Message(id: expectedID, text: clipped, threadID: identifier(row["threadId"]), complete: !full.isEmpty && clipped == full)
    }

    /// Only messages belonging to the selected thread can become evidence. Keep the
    /// boundary visible when Gmail paginates or the on-phone reading budget is reached.
    static func thread(_ output: [String: Any], expectedID: String) throws -> (text: String, complete: Bool) {
        let row = object(output)
        if let outer = row["id"] ?? row["threadId"], identifier(outer) != expectedID { throw Failure.missingMessage }
        guard let rows = row["messages"] as? [[String: Any]], !rows.isEmpty else { throw Failure.missingMessage }
        let hasOuterID = identifier(row["id"] ?? row["threadId"]) == expectedID
        var seen = Set<String>()
        var parts = [String]()
        var remaining = 10_000
        var incomplete = rows.count > 16 || !(row["nextPageToken"] as? String ?? "").isEmpty
        for item in rows.prefix(16) {
            guard let id = identifier(item["messageId"] ?? item["id"]),
                  item["threadId"] == nil ? hasOuterID : identifier(item["threadId"]) == expectedID else { throw Failure.missingMessage }
            guard seen.insert(id).inserted else { continue }
            let value = try message(item, expectedID: id)
            let sender = (item["sender"] as? String) ?? headers(item["payload"] as? [String: Any] ?? [:])["from"] ?? ""
            let heading = "Mail " + id + " · " + String(sender.prefix(200)) + " · " + timestamp(item) + "\n"
            let text = value.text.isEmpty ? "[Ingen læsbar brødtekst]" : value.text
            let part = heading + text
            if !value.complete || part.count > remaining { incomplete = true }
            parts.append(String(part.prefix(remaining)))
            remaining -= min(remaining, part.count)
            if remaining == 0 { incomplete = true; break }
        }
        let coverage = incomplete ? "Tråden er kun delvist læst. Oplys begrænsningen." : "Mailtråd " + expectedID
        return (coverage + "\n" + parts.joined(separator: "\n\n"), !incomplete)
    }

    /// Bounded extraction only; never opens links or fetches message attachments.
    static func parcelLinks(_ output: [String: Any], expectedID: String) -> [String] {
        let row = object(output)
        guard identifier(row["messageId"] ?? row["id"]) == expectedID,
              let payload = row["payload"] as? [String: Any] else { return [] }
        let html = String(body(payload, mime: "text/html").prefix(100_000))
        let pattern = #"(?i)(?:^|[\s<])href\s*=\s*["']https://[^"'\s]+["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: html, range: NSRange(html.startIndex..<html.endIndex, in: html)).prefix(24).compactMap { result in
            guard let range = Range(result.range, in: html) else { return nil }
            let match = html[range]
            guard let start = match.range(of: "https://", options: .caseInsensitive) else { return nil }
            return String(match[start.lowerBound..<match.index(before: match.endIndex)])
                .replacingOccurrences(of: "&amp;", with: "&", options: .caseInsensitive)
        }
    }

    private static func timestamp(_ row: [String: Any]) -> String {
        if let value = row["internalDate"] as? String { return String(value.prefix(64)) }
        if let value = row["internalDate"] as? NSNumber { return value.stringValue }
        if let value = row["messageTimestamp"] as? NSNumber { return value.stringValue }
        let value = String((row["messageTimestamp"] as? String ?? "").prefix(64))
        if let date = ISO8601DateFormatter().date(from: value) { return String(date.timeIntervalSince1970) }
        return value
    }

    private static func headers(_ payload: [String: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for row in (payload["headers"] as? [[String: Any]] ?? []).prefix(100) {
            if let name = row["name"] as? String, let value = row["value"] as? String { result[name.lowercased()] = value }
        }
        return result
    }

    private static func body(_ payload: [String: Any], mime: String, depth: Int = 0) -> String {
        guard depth < 8 else { return "" }
        if (payload["mimeType"] as? String) == mime, (payload["filename"] as? String ?? "").isEmpty,
           let body = payload["body"] as? [String: Any], let raw = body["data"] as? String, raw.count <= 200_000 {
            var base64 = raw.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
            if let data = Data(base64Encoded: base64), let text = String(data: data, encoding: .utf8) { return text }
        }
        return (payload["parts"] as? [[String: Any]] ?? []).prefix(30)
            .map { body($0, mime: mime, depth: depth + 1) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func htmlText(_ text: String) -> String {
        var value = text.replacingOccurrences(of: #"(?is)<(script|style)\b[^>]*>.*?</\1\s*>"#, with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: #"(?i)<(?:br\s*/?|/p|/div)>"#, with: "\n", options: .regularExpression)
        value = value.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, replacement) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            value = value.replacingOccurrences(of: entity, with: replacement)
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Only read operations may use this fallback; writes keep their existing review and verification flow.
@MainActor enum AgentInternetRead {
    static func run<T>(phoneAvailable: Bool, computer: (() async throws -> T)?,
                       mayFallback: (Error) -> Bool, phone: () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        if let computer {
            do { return try await computer() }
            catch {
                try Task.checkCancellation()
                guard !(error is CancellationError), (error as? URLError)?.code != .cancelled,
                      phoneAvailable, mayFallback(error) else { throw error }
            }
        }
        try Task.checkCancellation()
        return try await phone()
    }
}
