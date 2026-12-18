import Foundation
import PhoneAgentCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// LabSession only offers these after the user opts in for the current text
/// task. Exa receives only an allowed query or a verified public URL.
enum LabWeb {
    static let specs: [AgentToolSpec] = [
        .init("web_search", "Find offentlige kilder via Exa. Brug kun søgeord fra brugerens opgave.", textFields:["query","search"]),
        .init("web_read", "Læs én offentlig side via Exa. Præcis HTTPS-adresse fra opgaven eller web_search uden parametre.", inputSources:["web_search"], textFields:["url"])
    ]

    // Copied from App/AgentInternetPayload and AssistantWatchRequest with
    // narrower lab scope. Never forward parameterized/private links to Exa.
    struct Page {
        let title: String
        let url: URL
        let text: String
        let readPage: Bool
    }
    static func url(_ raw: String) -> URL? {
        guard raw.count <= 1500, let url = URL(string: raw), url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let rawHost = url.host?.lowercased(), !rawHost.hasSuffix("."),
              !raw.contains(where: { $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }),
              rawHost.split(separator:".").last?.allSatisfy(\.isLetter) == true, !rawHost.contains("%"), rawHost.contains("."), !rawHost.contains(":"),
              !rawHost.split(separator: ".").allSatisfy({ Int($0) != nil }),
              ![".local", ".internal", ".localhost", ".home.arpa", ".lan", ".onion", ".home", ".test", ".invalid", ".example"].contains(where: rawHost.hasSuffix),
              !raw.contains("\\"), !raw.contains(where: { $0.isWhitespace }) else { return nil }
        return url
    }
    enum WebFailure: LocalizedError {
        case publicURLRequired, noSources, unavailable

        var errorDescription: String? {
            switch self {
            case .publicURLRequired: "Brug et offentligt HTTPS-link uden adgangsnøgle eller privat deling."
            case .noSources: "Søgningen gav ingen læsbare kilder. Prøv et andet søgeord eller link."
            case .unavailable: "Exas gratis søgning svarede ikke. Prøv igen senere."
            }
        }
    }

    static func exaURL(_ value: String) -> URL? {
        guard let url = url(value),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.fragment == nil, parts.query == nil, parts.path.range(of: #"(?i)(?:^|/)(?:share|private|invite|reset|login|oauth|auth|token|password|session|secret|account|api-key)(?:/|$)|@|\b[A-Za-z0-9_-]{48,}\b"#, options: .regularExpression) == nil else { return nil }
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
                pages.append(.init(title: String(header[0].prefix(300)), url: url, text: String(excerpt.prefix(1_400)), readPage: false))
                if pages.count == 5 { return pages }
            }
        }
        guard !pages.isEmpty else { throw WebFailure.noSources }
        return pages
    }


    /// Web104 (Kilde 0.0.104): bounded walk, unique links and a hard stop.
    /// PhoneAgentLoop owns retries. A result link must come from this task.
    static func validated(_ call: AgentCall, record: AgentRecord) throws -> URL? {
        let input = call.input
        let history = record.currentReceipts.filter { $0.tool == "web_search" || $0.tool == "web_read" }
        guard history.count < 6, record.hasSharedFile != true, !record.hasIndexedFilePassages,
              record.photoInput == nil, record.context.isEmpty, record.isSharedExcerpt != true,
              record.memoryInputs?.isEmpty != false, record.cloudProvider == nil,
              (record.revision ?? 0) == 0, record.clarifications.isEmpty,
              record.currentReceipts.allSatisfy({ ["web_search","web_read","receipt_read","calculator","tool_help"].contains($0.tool) && !$0.changesData })
        else { throw PhoneAgentError.invalid("Web er kun til en ny, offentlig tekstforespørgsel uden bilag eller privat kontekst.") }
        switch call.tool {
        case "web_search":
            guard AgentIntent.publicQuery(input, original:record.goal),
                  input.range(of: #"(?i)https?:|@|[\\/:=]|sk-|\b(?:api[-_ ]?key|adgangskode|password|token|bearer|cpr|secret)\b|\b\d{8,}\b|[\p{L}\d_-]{40,}"#, options:.regularExpression) == nil,
                  !input.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { throw PhoneAgentError.invalid("Brug kun offentlige søgeord fra beskeden.") }
            return nil
        case "web_read":
            guard record.permitsSourceURL(input), let link = exaURL(input), link.absoluteString == input
            else { throw WebFailure.publicURLRequired }
            return link
        default: throw PhoneAgentError.missing
        }
    }

    static func perform(_ call: AgentCall, record: AgentRecord) async throws -> AgentReceipt {
        try Task.checkCancellation()
        let link = try validated(call, record:record)
        let arguments: [String:Any]
        if let link { arguments = ["urls":[link.absoluteString], "maxCharacters":8000] }
        else { arguments = ["query":call.input, "numResults":5] }
        let content = try await request(tool:link == nil ? "web_search_exa" : "web_fetch_exa", arguments:arguments)
        try Task.checkCancellation()
        return try receipt(call, pages:exaPages(content, readURL:link))
    }

    // Same typed receipts as App/PhoneAgentTools. Never turn a search
    // excerpt into a read-page claim, and keep the JSON envelope complete.
    static func receipt(_ call:AgentCall, pages:[Page]) throws -> AgentReceipt {
        guard let first = pages.first else { throw WebFailure.noSources }
        let output: String
        if call.tool == "web_read" {
            guard first.readPage, pages.count == 1, first.url.absoluteString == call.input else { throw WebFailure.noSources }
            var text = first.title + "\n" + first.text
            while true {
                let json = String(decoding: try JSONEncoder().encode(["url":call.input, "text":text]), as:UTF8.self)
                if json.count <= 12_000 { output = json; break }
                guard text.count > 1 else { throw PhoneAgentError.tooLarge }
                text = String(text.prefix(text.count * 3 / 4))
            }
        } else {
            guard call.tool == "web_search", pages.allSatisfy({ !$0.readPage }) else { throw WebFailure.noSources }
            output = "Søgning: \(call.input)\n" + pages.map {
                $0.title + "\n" + $0.url.absoluteString + "\n" + $0.text
            }.joined(separator:"\n\n")
        }
        var result = AgentReceipt(call:call, output:output, verified:true)
        result.sourceURLs = pages.map { $0.url.absoluteString }
        return result
    }

    /// The same Exa endpoint as App/AgentInternetTools. Only the two fixed
    /// read operations are exposed. Avoid linking the PC/account clients.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private static func request(tool:String, arguments:[String:Any]) async throws -> [String] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 25
        let session = URLSession(configuration:configuration, delegate:NoRedirect(), delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        var message = URLRequest(url:URL(string:"https://mcp.exa.ai/mcp?tools=web_search_exa,web_fetch_exa")!)
        message.httpMethod = "POST"
        message.setValue("application/json",forHTTPHeaderField:"Content-Type")
        message.setValue("application/json, text/event-stream",forHTTPHeaderField:"Accept")
        message.setValue("2025-03-26",forHTTPHeaderField:"MCP-Protocol-Version")
        message.httpBody = try JSONSerialization.data(withJSONObject:[
            "jsonrpc":"2.0", "id":1, "method":"tools/call",
            "params":["name":tool, "arguments":arguments] as [String:Any]
        ] as [String:Any])
        let data = try await response(message, session:session)
        return try decode(data)
    }

    private static func response(_ message: URLRequest, session:URLSession) async throws -> Data {
        #if canImport(FoundationNetworking)
        // The local Linux harness only exercises fixtures.
        throw WebFailure.unavailable
        #else
        let (bytes, headers) = try await session.bytes(for:message)
        guard let http = headers as? HTTPURLResponse, http.statusCode == 200,
              headers.expectedContentLength <= 512_000 else { throw WebFailure.unavailable }
        let sse = headers.mimeType == "text/event-stream"
        var data = Data()
        var events = 0
        var total = 0
        for try await byte in bytes {
            total += 1
            guard total <= 512_000 else { throw PhoneAgentError.tooLarge }
            data.append(byte)
            if sse && byte == 10 && (data.suffix(2).elementsEqual([10,10]) || data.suffix(4).elementsEqual([13,10,13,10])) {
                if (try? decode(data)) != nil { break }
                events += 1
                guard events < 32 else { throw WebFailure.unavailable }
                data.removeAll(keepingCapacity:true)
            }
        }
        return data
        #endif
    }

    static func decode(_ data:Data) throws -> [String] {
        guard data.count <= 512_000, let text = String(data:data, encoding:.utf8)?.replacingOccurrences(of:"\r\n", with:"\n") else { throw WebFailure.unavailable }
        let responses = text.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("{")
            ? [text] : text.split(separator:"\n").compactMap { $0.hasPrefix("data:") ? String($0.dropFirst(5)) : nil }
        for item in responses.prefix(32) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(item.utf8)) as? [String:Any],
                  object["jsonrpc"] as? String == "2.0", object["id"] as? Int == 1,
                  object["error"] == nil, let result = object["result"] as? [String:Any],
                  result["isError"] as? Bool != true, let content = result["content"] as? [[String:Any]] else { continue }
            let values = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            if !values.isEmpty { return values }
        }
        throw WebFailure.unavailable
    }
}
