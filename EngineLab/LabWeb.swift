import Foundation
import PhoneAgentCore
#if canImport(SwiftSoup)
import SwiftSoup
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

/// LabSession only offers these after the user opts in for the current text
/// task. Exa receives only an allowed query or a verified public URL.
enum LabWeb {
    static let searchKey = "lab.tools.webSearch"
    static let readerKey = "lab.tools.urlReader"
    static let exaKey = "lab.tools.exa"
    static let calculatorKey = "lab.tools.calculator"

    struct Settings {
        var search = UserDefaults.standard.object(forKey: LabWeb.searchKey) as? Bool ?? true
        var reader = UserDefaults.standard.object(forKey: LabWeb.readerKey) as? Bool ?? true
        var exa = UserDefaults.standard.bool(forKey: LabWeb.exaKey)
        var calculator = UserDefaults.standard.object(forKey: LabWeb.calculatorKey) as? Bool ?? true

        func enabledSpecs(brave: Bool) -> [AgentToolSpec] {
            LabWeb.specs.filter { $0.name == "web_search" ? search && (exa || brave) : reader && exa }
        }
    }

    static let specs: [AgentToolSpec] = [
        .init("web_search", "Find offentlige kilder. Brug kun søgeord fra brugerens opgave.", textFields:["query","search"]),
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
        case publicURLRequired, noSources, unavailable, disabled, keyStorage, quota

        var errorDescription: String? {
            switch self {
            case .publicURLRequired: "Indsæt et link til en offentlig hjemmeside. Linket skal begynde med https:// og må ikke indeholde en adgangskode."
            case .noSources: "Søgningen gav ingen læsbare kilder. Prøv et andet søgeord eller link."
            case .unavailable: "Jeg kunne ikke søge på nettet. Tjek din internetforbindelse, og prøv igen."
            case .disabled: "Værktøjet er slået fra eller mangler en forbindelse under Værktøjer."
            case .quota: "Du har brugt de opslag, du har adgang til lige nu. Prøv igen senere, eller skift søgetjeneste i Indstillinger → Værktøjer."
            case .keyStorage: "Din iPhone kunne ikke gemme eller læse adgangsnøglen til søgning."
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
        else { throw PhoneAgentError.invalid("Skriv det, du vil søge efter, i en ny besked uden filer eller private oplysninger.") }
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

    // Only the explicit, single-query chat review enables the multi-provider route.
    // No disk cache, cookies, redirect following or challenge retries.
    struct Recent {
        private var entry: (UUID,UUID,String,Bool,TimeInterval,[Page],Bool)?
        mutating func remember(_ pages:[Page], owner:UUID, thread:UUID, query:String, exa:Bool,reader:Bool) {
            guard !pages.isEmpty else { return }
            entry = (owner,thread,query,exa,ProcessInfo.processInfo.systemUptime,pages,reader)
        }
        mutating func lookup(owner:UUID, thread:UUID, query:String, exa:Bool,reader:Bool) -> [Page]? {
            guard let e = entry else { return nil }
            guard ProcessInfo.processInfo.systemUptime - e.4 < 120, e.0 == owner, e.1 == thread else {
                entry = nil
                return nil
            }
            return e.2 == query && e.3 == exa && e.6 == reader ? e.5 : nil
        }
    }

    static func diverse(_ pages:[Page]) -> [Page] {
        var seen = Set<String>(), links = Set<URL>()
        var first = [Page](), rest = [Page]()
        for page in pages where links.insert(page.url).inserted {
            let host = (page.url.host ?? "").lowercased().replacingOccurrences(of:"^www\\.",with:"",options:.regularExpression)
            if seen.insert(host).inserted { first.append(page) } else { rest.append(page) }
        }
        return Array((first + rest).prefix(5))
    }

    #if canImport(SwiftSoup)
    static func duckPages(_ data:Data) throws -> [Page] {
        guard data.count <= 512_000, let html = String(data:data,encoding:.utf8),
              !html.contains("anomaly.js") else { throw WebFailure.unavailable }
        let doc = try SwiftSoup.parse(html)
        var pages = [Page]()
        for row in try doc.select("div.result").prefix(14) {
            guard !row.hasClass("result--ad"),
                  let anchor = try row.select("a.result__a").first(),
                  let snippet = try row.select(".result__snippet").first() else { continue }
            let href = try anchor.attr("href")
            var target = href
            if let parts = URLComponents(string:href), parts.path == "/l/",
               ["duckduckgo.com","html.duckduckgo.com"].contains(parts.host ?? ""),
               let raw = parts.queryItems?.first(where: { $0.name == "uddg" })?.value { target = raw }
            guard let link = exaURL(target), let host = link.host?.lowercased(),
                  host != "duckduckgo.com", !host.hasSuffix(".duckduckgo.com") else { continue }
            let title = String(try anchor.text().prefix(160))
            let excerpt = String(try snippet.text().prefix(500))
            guard !title.isEmpty, !excerpt.isEmpty else { continue }
            pages.append(Page(title:title,url:link,text:excerpt,readPage:false))
        }
        guard !pages.isEmpty else { throw WebFailure.noSources }
        return diverse(pages)
    }

    private static func duckSearch(_ query:String) async throws -> [Page] {
        var endpoint = URLComponents(string:"https://html.duckduckgo.com/html/")
        endpoint?.queryItems = [URLQueryItem(name:"q",value:query),URLQueryItem(name:"kl",value:"dk-da")]
        guard let link = endpoint?.url else { throw WebFailure.unavailable }
        let client = session()
        defer { client.invalidateAndCancel() }
        var message = URLRequest(url:link,timeoutInterval:7)
        message.setValue("FadedAI/1.0",forHTTPHeaderField:"User-Agent")
        return try duckPages(await response(message,session:client))
    }
    #endif

    static func firstAvailable(_ primary: () async throws -> [Page],
                               backup: () async throws -> [Page]) async throws -> [Page] {
        try Task.checkCancellation()
        do {
            let pages = try await primary()
            try Task.checkCancellation()
            if !pages.isEmpty { return pages }
        } catch is CancellationError { throw CancellationError() }
        catch let e as URLError where e.code == .cancelled { throw e }
        catch is URLError {}
        catch WebFailure.noSources {}
        catch WebFailure.unavailable {}
        catch WebFailure.quota {}
        try Task.checkCancellation()
        return try await backup()
    }

    static func phoneSearch(_ query:String, exa:Bool, key:String?) async throws -> [Page] {
        try await firstAvailable({
            #if canImport(SwiftSoup)
            return try await duckSearch(query)
            #else
            return []
            #endif
        }, backup: {
            guard Settings().search else { throw WebFailure.disabled }
            if !exa {
                guard let key else { throw WebFailure.disabled }
                return try await braveSearch(query,key:key)
            }
            let response = try await request(tool:"web_search_exa",arguments:["query":query,"numResults":5])
            return try exaPages(response,readURL:nil)
        })
    }

    static func enrich(_ hits:[Page], enabled:Bool) async throws -> [Page] {
        var pages = diverse(hits)
        guard enabled else { return pages }
        var sites = Set<String>()
        for i in pages.indices {
            try Task.checkCancellation()
            let hit = pages[i]
            guard sites.count < 2, let target = exaURL(hit.url.absoluteString),
                  let host = target.host?.lowercased(), sites.insert(host).inserted else { continue }
            guard Settings().search, Settings().reader else { break }
            do {
                let blocks = try await request(tool:"web_fetch_exa",arguments:["urls":[target.absoluteString],"maxCharacters":2500])
                guard let page = try exaPages(blocks,readURL:target).first else { continue }
                let excerpt = page.text.split(whereSeparator:\.isWhitespace).joined(separator:" ")
                // Still an excerpt. Never issue a separate full-page receipt.
                pages[i] = Page(title:hit.title,url:target,text:"Uddrag fra siden · " + String(excerpt.prefix(850)),readPage:false)
            } catch is CancellationError { throw CancellationError() }
            catch let e as URLError where e.code == .cancelled { throw e }
            catch WebFailure.quota { break }
            catch { continue }
        }
        try Task.checkCancellation()
        return pages
    }

    static func perform(_ call: AgentCall, record: AgentRecord, settings: Settings = Settings(),
                        braveKey: String? = nil) async throws -> AgentReceipt {
        try Task.checkCancellation()
        let link = try validated(call, record:record)
        guard settings.enabledSpecs(brave: braveKey != nil).contains(where: { $0.name == call.tool }) else {
            throw WebFailure.disabled
        }
        if !settings.exa, let braveKey {
            return try receipt(call, pages: await braveSearch(call.input, key: braveKey))
        }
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

    private static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 25
        return URLSession(configuration:configuration, delegate:NoRedirect(), delegateQueue:nil)
    }

    private static func request(tool:String, arguments:[String:Any]) async throws -> [String] {
        let session = session()
        defer { session.invalidateAndCancel() }
        var message = URLRequest(url:URL(string:"https://mcp.exa.ai/mcp?tools=web_search_exa,web_fetch_exa")!)
        message.httpMethod = "POST"
        if tool == "web_fetch_exa" { message.timeoutInterval = 7 }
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

    private static func braveSearch(_ query: String, key: String) async throws -> [Page] {
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "api.search.brave.com"
        endpoint.path = "/res/v1/web/search"
        endpoint.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "count", value: "5")]
        guard let url = endpoint.url else { throw WebFailure.unavailable }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(key, forHTTPHeaderField: "X-Subscription-Token")
        let session = session()
        defer { session.invalidateAndCancel() }
        let data = try await response(request, session: session)
        struct SearchResult: Decodable {
            struct Web: Decodable {
                struct Result: Decodable { var title: String; var url: String; var description: String? }
                var results: [Result]
            }
            var web: Web?
        }
        let result = try JSONDecoder().decode(SearchResult.self, from: data)
        var seen = Set<URL>()
        let pages: [Page] = (result.web?.results ?? []).prefix(5).compactMap { row in
            guard let url = exaURL(row.url), let content = row.description, !content.isEmpty,
                  seen.insert(url).inserted else { return nil }
            return Page(title: String(row.title.prefix(300)), url: url, text: String(content.prefix(1_400)), readPage: false)
        }
        guard !pages.isEmpty else { throw WebFailure.noSources }
        return pages
    }

    #if canImport(Security)
    private static let braveInstallation: String = {
        let key = "lab.tools.braveInstallation"
        if let value = UserDefaults.standard.string(forKey: key) { return value }
        let value = UUID().uuidString
        UserDefaults.standard.set(value, forKey: key)
        return value
    }()
    private static var braveItem: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "FadedAI.Test.Brave",
         kSecAttrAccount as String: braveInstallation]
    }
    #endif

    static func braveCredential() throws -> String? {
        #if canImport(Security)
        var request = braveItem
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        let code = SecItemCopyMatching(request as CFDictionary, &value)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess, let data = value as? Data, let key = String(data: data, encoding: .utf8) else {
            throw WebFailure.keyStorage
        }
        return key
        #else
        return nil
        #endif
    }

    static func setBraveCredential(_ key: String?) throws {
        #if canImport(Security)
        let item = braveItem
        if let key {
            let values: [String: Any] = [kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                         kSecValueData as String: Data(key.utf8)]
            let code = SecItemUpdate(item as CFDictionary, values as CFDictionary)
            if code == errSecItemNotFound {
                guard SecItemAdd(item.merging(values) { _, value in value } as CFDictionary, nil) == errSecSuccess else {
                    throw WebFailure.keyStorage
                }
            } else if code != errSecSuccess { throw WebFailure.keyStorage }
        } else {
            let code = SecItemDelete(item as CFDictionary)
            guard code == errSecSuccess || code == errSecItemNotFound else { throw WebFailure.keyStorage }
        }
        #else
        throw WebFailure.keyStorage
        #endif
    }

    private static func response(_ message: URLRequest, session:URLSession) async throws -> Data {
        #if canImport(FoundationNetworking)
        // The local Linux harness only exercises fixtures.
        throw WebFailure.unavailable
        #else
        let (bytes, headers) = try await session.bytes(for:message)
        if (headers as? HTTPURLResponse)?.statusCode == 429 { throw WebFailure.quota }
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
                do { _ = try decode(data); break }
                catch WebFailure.quota { throw WebFailure.quota }
                catch {}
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
                  object["error"] == nil, let result = object["result"] as? [String:Any] else { continue }
            if (result["_meta"] as? [String:Any])?["ai.exa/rateLimited"] as? Bool == true { throw WebFailure.quota }
            guard
                  result["isError"] as? Bool != true, let content = result["content"] as? [[String:Any]] else { continue }
            let values = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            if !values.isEmpty { return values }
        }
        throw WebFailure.unavailable
    }
}


// Detection alone never authorizes a network request.
enum LabSearchIntent {
    static func automaticKey(_ owner: UUID) -> String { "lab.publicSearch.v1." + owner.uuidString }
    // Only a standalone question. Never automatically include previous turns or generated text.
    static func publicQuestion(_ text:String) -> Bool {
        guard text.count <= 160, !text.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else { return false }
        let s = text.lowercased()
        func matches(_ pattern:String) -> Bool { s.range(of:pattern,options:.regularExpression) != nil }
        guard !matches(#"\b(min|mit|mine|vores|mig|jeg|din|hjem|hjemme|arbejde|adresse|konto|privat|personlig|password|kode|nøgle|token|cpr|mail|gmail|telefon|hemmelig|uden|aldrig|ikke|offline|my|me|secret|private|without|never|don't)\b|sk-|\d{5,}"#) else { return false }
        return matches(#"^(?:hvor langt er der|hvad er afstanden|hvor lang tid tager det at køre|afstand|køreafstand) fra [\p{L} -]{2,45} til [\p{L} -]{2,45}\??$"#)
            || matches(#"^(?:hvad koster|hvad er prisen på|pris på) [\p{L}\d -]{2,65}\??$"#)
            || matches(#"^(?:hvordan er vejret i|vejret i) [\p{L} -]{2,45}\??$"#)
    }
    static func query(_ text: String, previous: String?, currentTopic: Bool) -> String? {
        let lower = text.lowercased()
        func has(_ pattern: String) -> Bool { lower.range(of: pattern, options: .regularExpression) != nil }
        guard !has(#"\b(uden|ikke|aldrig|offline|privat|never|without|don't|do not)\b|[«»“”"]"#) else { return nil }
        if publicQuestion(text) { return text }
        if let query = AgentPublicPrice.query(text,previous:previous) { return query }
        let price = #"(?i)^(?:hvad koster |hvad er prisen på |pris på |how much (?:is|does) |price of |(?:(?:kan du |vil du )?(?:finde?|sammenlign|sammenligne|tjek|tjekke) (?:prisen på|priser på|priserne på|et tilbud på|den billigste|det billigste|billigste|tilbud på)|find the cheapest|compare prices for) )"#
        if !text.contains("\n"), !has(#"@|://|\b(min|mit|mine|vores|my|konto|privat|egen)\b"#) {
            if text.range(of: price, options:.regularExpression) != nil { return text }
            if has(#"^(?:kan du |vil du )?(?:sammenlign|sammenligne|find|finde|tjek|tjekke) .+ (?:pris|priser|tilbud|i butikkerne)\??$"#) { return text }
            if let previous, !previous.contains("\n"),
               !previous.lowercased().contains("@"),
               previous.range(of:#"(?i)\b(min|mit|mine|vores|my|konto|privat|egen|password|token|kode|cpr)\b"#,options:.regularExpression) == nil,
               has(#"^(?:(?:kan du |vil du )?(?:finde?|vise?|søge efter) (?:en|et|den|det) |(?:can you )?find one )?(?:med|uden|under|til højst|with|without|below) .+"#) {
                let prior = previous.replacingOccurrences(of: #"^Søg på nettet efter "#, with:"", options:.regularExpression)
                if prior.range(of: price, options:.regularExpression) != nil {
                    let detail = text.replacingOccurrences(of: #"(?i)^(?:(?:kan du |vil du )?(?:finde?|vise?|søge efter) (?:en|et|den|det) |(?:can you )?find one )"#, with:"", options:.regularExpression)
                    return prior.trimmingCharacters(in:CharacterSet(charactersIn:"?.!")) + " " + detail
                }
            }
        }
        if has(#"\b(slå (det|den|dette) op|søg efter det|tjek det (på nettet|online)|look (it|that) up|search for (it|that))\b"#)
            || has(#"^(?:kan du |vil du )?(?:søg|søge|tjek|tjekke|kig|kigge) (?:på nettet|på internettet|online)[?.! ]*$"#) {
            return previous ?? ""
        }
        guard currentTopic || has(#"\b(søg|søge|tjek|find|kig|undersøg|søgning|search|check|finde)\b.*\b(nettet|internettet|online|web|internet)\b|\bslå .+ op (på nettet|online)|^look up "#) else { return nil }
        return text
    }
}
