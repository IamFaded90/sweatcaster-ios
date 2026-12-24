import Foundation
import MCP

private enum ExaPublicSearch {
    private static let endpoint = URL(string: "https://mcp.exa.ai/mcp?tools=web_search_exa,web_fetch_exa")!

    static func search(_ query: String) async throws -> [AgentInternetPayload.Page] {
        let content = try await call("web_search_exa", [
            "query": .string(query), "numResults": .int(5),
            "objective": .string("Return relevant public sources and exact excerpts that support the query. Prefer current, original sources with dates, locations and units where relevant.")
        ])
        return try AgentInternetPayload.exaPages(content, readURL: nil)
    }

    static func fetch(_ url: URL) async throws -> [AgentInternetPayload.Page] {
        let content = try await call("web_fetch_exa", [
            "urls": .array([.string(url.absoluteString)]), "maxCharacters": .int(8_000)
        ])
        return try AgentInternetPayload.exaPages(content, readURL: url)
    }

    private static func call(_ tool: String, _ arguments: [String: MCP.Value]) async throws -> [String] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 35
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let transport = MCP.HTTPClientTransport(endpoint: endpoint, configuration: configuration,
            streaming: false, protocolVersion: "2025-03-26", requestModifier: { original in
                var request = original
                request.setValue("FadedAI/1.0", forHTTPHeaderField: "User-Agent")
                return request
            })
        let client = MCP.Client(name: "FadedAI", version: "1.0")
        return try await withTaskCancellationHandler {
            do {
                try await client.connect(transport: transport)
                let pending = try await client.send(MCP.CallTool.request(.init(name: tool, arguments: arguments)))
                let result = try await pending.value
                try Task.checkCancellation()
                guard result.isError != true else { throw AgentInternetPayload.WebFailure.unavailable }
                let content = result.content.compactMap { item -> String? in
                    if case let .text(text, _, _) = item { return text }
                    return nil
                }
                await client.disconnect()
                return content
            } catch {
                await client.disconnect()
                try Task.checkCancellation()
                if error is CancellationError { throw error }
                throw AgentInternetPayload.WebFailure.unavailable
            }
        } onCancel: { Task { await client.disconnect() } }
    }
}

@MainActor enum AgentInternetTools {
    static var phoneAvailable: Bool { ComposioPhoneKey.exists() }
    static var phoneMailAvailable: Bool { phoneAvailable || !PhoneDirectStore.shared.gmailAccounts.isEmpty }
    enum WebProvider: String, CaseIterable {
        case exa, composio, disabled

        var title: String {
            switch self {
            case .exa: "Exa · gratis"
            case .composio: "Composio · Tavily"
            case .disabled: "Slået fra"
            }
        }
    }

    nonisolated static let webProviderKey = "fadedai.phone.public-web-provider.v1"
    static var webProvider: WebProvider {
        UserDefaults.standard.string(forKey: webProviderKey).flatMap(WebProvider.init(rawValue:)) ?? .exa
    }
    static func webStatus(owner: UUID) -> String {
        guard PhoneAgentToolAccess.allowed("web_search", owner: owner) else {
            return "Websøgning er slået fra for denne AI. Du kan give adgang i AI’ens indstillinger."
        }
        guard phoneWebAvailable else { return "Websøgning er ikke sat op på din iPhone endnu." }
        return "Jeg kan søge på nettet fra din iPhone. Jeg tjekker forbindelsen, når du beder mig slå noget op."
    }

    static var phoneWebAvailable: Bool {
        webProvider == .exa || (webProvider == .composio && phoneAvailable)
    }
    static let paidSearchKey = "fadedai.composio.phone.paid-search.v1"

    static func research(query: String, api: LiveAPI?, rankWithNvidia: Bool = false, phoneOwner: UUID? = nil) async throws -> AgentWebSources {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 2_000 else { throw APIError.input }
        let pc: (() async throws -> AgentWebSources)? = api.map { api in
            { _ = try await api.health(); return try await api.chatResearch(query: query) }
        }
        let provider = webProvider
        let available = phoneWebAvailable
        return try await AgentInternetRead.run(phoneAvailable: available, computer: pc,
            mayFallback: isConnectionFailure) {
            guard available else { throw AgentInternetPayload.WebFailure.disabled }
            let url = URL(string: query)
            let isLink = url?.host != nil && ["https", "http"].contains(url?.scheme?.lowercased() ?? "")
            // Check the actual route, including an unavailable PC falling back to
            // phone search. Standalone manual lookups do not belong to an agent.
            let phoneTool = isLink ? "web_read" : "web_search"
            if let phoneOwner { try PhoneAgentToolAccess.require(phoneTool, owner: phoneOwner) }
            var pages: [AgentInternetPayload.Page]
            if provider == .exa {
                if isLink {
                    guard let link = AgentInternetPayload.exaURL(query) else {
                        throw AgentInternetPayload.WebFailure.publicURLRequired
                    }
                    pages = try await ExaPublicSearch.fetch(link)
                } else {
                    pages = try await ExaPublicSearch.search(query)
                }
            } else {
                pages = try await composioPages(query, isLink: isLink)
            }
            if let phoneOwner { try PhoneAgentToolAccess.require(phoneTool, owner: phoneOwner) }
            if rankWithNvidia, !isLink, pages.count > 1 {
                do {
                    let order = try await NvidiaCloud.rerank(query: query, excerpts: pages.map { $0.title + "\n" + $0.text })
                    let original = pages
                    pages = order.map { original[$0] }
                } catch {
                    // Ranking is optional. Keep the actual evidence when NVIDIA is unavailable.
                    try Task.checkCancellation()
                }
            }
            if let phoneOwner { try PhoneAgentToolAccess.require(phoneTool, owner: phoneOwner) }
            return AgentWebSources(context: pages.map { "\($0.title)\n\($0.url.absoluteString)\n\($0.text)" }.joined(separator: "\n\n"),
                sources: pages.map { .init(title: $0.title, url: $0.url, readPage: $0.readPage, excerpt: String($0.text.prefix(350)), publishedAt: $0.publishedAt) },
                indexedExcerpts: provider == .exa && !isLink).comparingEvidence(query:query)
        }
    }

    private static func composioPages(_ query: String, isLink: Bool) async throws -> [AgentInternetPayload.Page] {
        let client = try await ComposioCloud.client()
        let slug = isLink ? "TAVILY_EXTRACT" : "TAVILY_SEARCH"
        let discovery = try await client.discover(isLink
            ? "Read one public web page with TAVILY_EXTRACT."
            : "Search the public web with TAVILY_SEARCH and return source URLs and text snippets.")
        try checkAccess("tavily", slug: slug, discovery: discovery)
        let arguments: [String: Any] = isLink
            ? ["urls": [query], "format": "text", "extract_depth": "basic", "include_images": false]
            : ["query": query, "max_results": 5, "search_depth": "basic", "include_answer": false,
               "include_images": false, "include_raw_content": false]
        let output = try await client.execute(slug, arguments: arguments, discovery: discovery)
        do { return try AgentInternetPayload.pages(output, extracted: isLink) }
        catch { throw AgentInternetPayload.WebFailure.noSources }
    }

    static func gmailMessages(query: String, api: LiveAPI?) async throws -> BotMailMessages {
        if !phoneAvailable, let api {
            return try await api.moduleJSON("composio/gmail/messages", timeout: 75,
                query: [URLQueryItem(name: "q", value: query)])
        }
        let output = try await gmail("GMAIL_FETCH_EMAILS", arguments: gmailSearchArguments(query))
        return try mailMessages(output)
    }

    /// Phone-agent reads keep the exact connected account from search through read.
    /// Other existing mail screens retain their routes and permissions.
    static func phoneAgentMailSearch(query: String, accountID: String? = nil, previews: Bool = false) async throws -> (accountID: String, messages: BotMailMessages) {
        if let accountID, accountID.hasPrefix("google-") {
            let google = PhoneDirectStore.shared
            let result = try await google.gmail(accountID, path: "messages", params: ["q":query, "maxResults":"8", "includeSpamTrash":"false"])
            if result["messages"] == nil, result["resultSizeEstimate"] as? Int == 0 {
                return (accountID, BotMailMessages(messages: []))
            }
            guard let rows = result["messages"] as? [[String:Any]] else { throw DirectError.rejected }
            var headers = [[String:Any]]()
            for row in rows.prefix(8) {
                guard let id = AgentInternetPayload.identifier(row["id"]) else { throw DirectError.rejected }
                let message = try await google.gmail(accountID, path: "messages/" + id, params: ["format":"metadata"])
                guard (message["id"] as? String) == id else { throw DirectError.changed }
                headers.append(message)
            }
            return (accountID, try mailMessages(["messages":headers], previews: previews))
        }
        let client = try await AgentPhoneMailClient.connect()
        if let accountID, client.accountID != accountID {
            throw ComposioCloudError.unavailable("Mailkontoen er ændret. Genforbind den oprindelige konto, eller start en ny opgave med den ønskede konto.")
        }
        var arguments = gmailSearchArguments(query)
        arguments["max_results"] = 8
        let output = try await client.call("GMAIL_FETCH_EMAILS", arguments, pinAccount: true)
        return (client.accountID, try mailMessages(output, previews: previews))
    }

    static func phoneAgentMailRead(id: String, accountID: String) async throws -> BotMailContent {
        guard AgentInternetPayload.identifier(id) != nil else { throw APIError.input }
        if accountID.hasPrefix("google-") {
            let raw = try await PhoneDirectStore.shared.gmail(accountID, path: "messages/" + id, params: ["format":"full"])
            let mail = try AgentInternetPayload.message(raw, expectedID: id)
            return BotMailContent(text: mail.text, messageID: mail.id, threadID: mail.threadID, truncated: !mail.complete)
        }
        let client = try await AgentPhoneMailClient.connect()
        guard client.accountID == accountID else {
            throw ComposioCloudError.unavailable("Mailkontoen er ændret siden søgningen. Genforbind den oprindelige konto, eller start en ny opgave med den ønskede konto.")
        }
        let output = try await client.call("GMAIL_FETCH_MESSAGE_BY_MESSAGE_ID",
            ["user_id": "me", "message_id": id, "format": "full"], pinAccount: true)
        let value = try AgentInternetPayload.message(output, expectedID: id)
        return BotMailContent(text: value.text, messageID: value.id, threadID: value.threadID)
    }

    static func phoneAgentThreadRead(id: String, accountID: String) async throws -> (text: String, complete: Bool) {
        guard AgentInternetPayload.identifier(id) != nil else { throw APIError.input }
        if accountID.hasPrefix("google-") {
            let raw = try await PhoneDirectStore.shared.gmail(accountID, path: "threads/" + id, params: ["format":"full"])
            return try AgentInternetPayload.thread(raw, expectedID: id)
        }
        let client = try await AgentPhoneMailClient.connect()
        guard client.accountID == accountID else { throw ComposioCloudError.unavailable("Mailkontoen er ændret. Genforbind den oprindelige konto for at læse tråden.") }
        let output = try await client.call("GMAIL_FETCH_MESSAGE_BY_THREAD_ID",
            ["user_id": "me", "thread_id": id], pinAccount: true)
        return try AgentInternetPayload.thread(output, expectedID: id)
    }

    struct GmailCleanupPreview {
        let id = UUID()
        let scope: AgentPhoneGmailCleanup.Scope
        let messages: [BotMailMessages.Message]
        var account: String { scope.address }
    }

    private static var phoneArchiveRunning = false

    static func phoneGmailCleanup(_ age: AgentPhoneGmailCleanup.Age) async throws -> GmailCleanupPreview {
        let client = try await AgentPhoneMailClient.connect()
        let scope = try await gmailScope(client)
        try Task.checkCancellation()
        let output = try await client.call("GMAIL_FETCH_EMAILS", gmailSearchArguments(age.query), pinAccount: true)
        return .init(scope: scope, messages: try mailMessages(output).messages)
    }

    private static func gmailScope(_ client: AgentPhoneMailClient) async throws -> AgentPhoneGmailCleanup.Scope {
        let profile = AgentInternetPayload.object(
            try await client.call("GMAIL_GET_PROFILE", ["user_id": "me"], pinAccount: true))
        guard let address = AgentPhoneMail.address((profile["emailAddress"] ?? profile["email_address"]) as? String ?? "") else {
            throw AgentPhoneMail.Failure.account
        }
        return .init(accountID: client.accountID, address: address)
    }

    static func archivePhoneGmail(_ preview: GmailCleanupPreview, selected: Set<String>) async throws
        -> [String: AgentPhoneGmailCleanup.Result] {
        guard !phoneArchiveRunning else { throw AgentPhoneGmailCleanup.Failure.active }
        phoneArchiveRunning = true
        defer { phoneArchiveRunning = false }

        let targets = preview.messages.filter { selected.contains($0.id) }
            .map { AgentPhoneGmailCleanup.Target(id: $0.id, threadID: $0.threadID) }
        guard !targets.isEmpty, targets.count == selected.count else { throw AgentPhoneGmailCleanup.Failure.selection }

        let client = try await AgentPhoneMailClient.connect()
        guard client.accountID == preview.scope.accountID, try await gmailScope(client) == preview.scope else {
            throw AgentPhoneGmailCleanup.Failure.accountChanged
        }
        let removeInbox = try await client.inboxArchiver()
        try Task.checkCancellation()
        return try await AgentPhoneGmailCleanup.archive(targets, scope: preview.scope, journal: .init(),
            read: { id in
                try await client.call("GMAIL_FETCH_MESSAGE_BY_MESSAGE_ID",
                    ["user_id": "me", "message_id": id, "format": "minimal"], pinAccount: true)
            }, removeInbox: removeInbox)
    }

    private static func gmailSearchArguments(_ query: String) -> [String: Any] {
        [
            "user_id": "me", "query": query, "max_results": 12, "verbose": false,
            "include_payload": false, "include_spam_trash": false
        ]
    }

    private static func mailMessages(_ output: [String: Any], previews: Bool = false) throws -> BotMailMessages {
        do {
            let rows = previews ? AgentInternetPayload.object(output)["messages"] as? [[String: Any]] : nil
            return BotMailMessages(messages: try AgentInternetPayload.mails(output).map { message in
                let row = rows?.prefix(40).first { AgentInternetPayload.identifier($0["messageId"] ?? $0["id"]) == message.id }
                return .init(id: message.id, sender: message.sender, subject: message.subject,
                             timestamp: message.timestamp, threadID: message.threadID,
                             snippet: (row?["snippet"] as? String).map { String($0.prefix(200)) })
            })
        } catch { throw ComposioCloudError.invalidResponse }
    }

    /// Reuse the pinned phone Gmail connector. Mail bodies never enter the model prompt.
    static func parcelEvidence(trackingID: String, onAccount: String? = nil) async throws
        -> (accountID: String, observation: AssistantParcelWatch.Observation?) {
        guard AssistantParcelWatch.trackingID(trackingID) == trackingID else { throw APIError.input }
        let client = try await AgentPhoneMailClient.connect()
        if let onAccount, onAccount != client.accountID { throw AgentPhoneMail.Failure.changed }
        return try await parcelEvidence(trackingID: trackingID, client: client)
    }

    static func parcelEvidence(reference: AssistantParcelWatch.Reference, onAccount: String? = nil) async throws
        -> (trackingID: String?, accountID: String, observation: AssistantParcelWatch.Observation?) {
        let client = try await AgentPhoneMailClient.connect()
        if let onAccount, onAccount != client.accountID { throw AgentPhoneMail.Failure.changed }
        let trackingID: String
        switch reference {
        case .tracking(let id): trackingID = id
        case .proshopOrder(let order):
            guard let id = try await proshopTrackingID(order, client: client) else { return (nil, client.accountID, nil) }
            trackingID = id
        }
        let result = try await parcelEvidence(trackingID: trackingID, client: client)
        return (trackingID, result.accountID, result.observation)
    }

    private static func proshopTrackingID(_ order: String, client: AgentPhoneMailClient) async throws -> String? {
        guard AssistantParcelWatch.proshopOrderID(order) == order else { throw APIError.input }
        let query = "{from:proshop.dk from:proshop.com} \"" + order + "\" newer_than:60d"
        let output = try await client.call("GMAIL_FETCH_EMAILS", gmailSearchArguments(query), pinAccount: true)
        let candidates = try mailMessages(output).messages.filter { AssistantParcelWatch.isProshopSender($0.sender) }
        guard candidates.count <= 6 else { return nil }
        var references = Set<String>()
        for message in candidates {
            try Task.checkCancellation()
            let payload = try await client.call("GMAIL_FETCH_MESSAGE_BY_MESSAGE_ID",
                ["user_id": "me", "message_id": message.id, "format": "full"], pinAccount: true)
            let body = try AgentInternetPayload.message(payload, expectedID: message.id)
            let links = AgentInternetPayload.parcelLinks(payload, expectedID: message.id)
            references.formUnion(AssistantParcelWatch.merchantReferences(sender: message.sender, subject: message.subject,
                body: body.text, links: links, orderID: order))
            if references.count > 1 { return nil }
        }
        return references.first
    }

    private static func parcelEvidence(trackingID: String, client: AgentPhoneMailClient) async throws
        -> (accountID: String, observation: AssistantParcelWatch.Observation?) {
        guard AssistantParcelWatch.trackingID(trackingID) == trackingID else { throw APIError.input }
        let query = "{from:postnord.dk from:postnord.com} \"" + trackingID + "\" newer_than:60d"
        let output = try await client.call("GMAIL_FETCH_EMAILS", gmailSearchArguments(query), pinAccount: true)
        let candidates = try mailMessages(output).messages.filter { AssistantParcelWatch.isCarrierSender($0.sender) }
        var observations: [AssistantParcelWatch.Observation] = []
        for message in candidates.prefix(6) {
            try Task.checkCancellation()
            guard let value = Double(message.timestamp), value.isFinite, value > 0 else { continue }
            let date = Date(timeIntervalSince1970: value > 100_000_000_000 ? value / 1000 : value)
            guard date <= .now.addingTimeInterval(300) else { continue }
            let payload = try await client.call("GMAIL_FETCH_MESSAGE_BY_MESSAGE_ID",
                ["user_id": "me", "message_id": message.id, "format": "full"], pinAccount: true)
            let body = try AgentInternetPayload.message(payload, expectedID: message.id)
            if var observation = AssistantParcelWatch.observation(sender: message.sender, subject: message.subject,
                                                                 body: body.text, trackingID: trackingID, date: date) {
                observation.sourceID = message.id; observation.sourceSubject = message.subject
                observations.append(observation)
            }
        }
        let newestNonRegressing = observations.max {
            $0.status == $1.status ? $0.date < $1.date : $0.status.rawValue < $1.status.rawValue
        }
        return (client.accountID, newestNonRegressing)
    }

    static func gmailMessage(id: String, api: LiveAPI?) async throws -> BotMailContent {
        guard AgentInternetPayload.identifier(id) != nil else { throw APIError.input }
        if !phoneAvailable, let api {
            return try await api.moduleJSON("composio/gmail/message/\(Server.segment(id))", timeout: 75)
        }
        let output = try await gmail("GMAIL_FETCH_MESSAGE_BY_MESSAGE_ID", arguments: [
            "user_id": "me", "message_id": id, "format": "full"
        ])
        do {
            let value = try AgentInternetPayload.message(output, expectedID: id)
            return BotMailContent(text: value.text, messageID: value.id, threadID: value.threadID)
        } catch { throw ComposioCloudError.invalidResponse }
    }

    private static func gmail(_ slug: String, arguments: [String: Any]) async throws -> [String: Any] {
        let client = try await ComposioCloud.client()
        let discovery = try await client.discover("Read Gmail with \(slug). Do not modify or mark messages as read.")
        try checkAccess("gmail", slug: slug, discovery: discovery)
        return try await client.execute(slug, arguments: arguments, discovery: discovery)
    }

    private static func checkAccess(_ toolkit: String, slug: String, discovery: [String: Any]) throws {
        let rows = discovery["toolkit_connection_statuses"] as? [[String: Any]] ?? []
        guard let row = rows.first(where: { ($0["toolkit"] as? String)?.lowercased() == toolkit }),
              row["has_active_connection"] as? Bool == true else {
            throw ComposioCloudError.unavailable(toolkit == "gmail"
                ? "Forbind Gmail i din Composio-konto. Så kan agenten læse mail direkte fra iPhone."
                : "Forbind websøgning i Composio, eller brug PC’ens søgning.")
        }
        if let instant = row["instant_account"] as? [String: Any],
           let allowed = instant["allowed_tool_slugs"] as? [String], !allowed.contains(slug) {
            throw ComposioCloudError.unavailable("Din Composio-forbindelse giver ikke adgang til dette opslag.")
        }
        if toolkit == "tavily", AgentInternetPayload.searchNeedsConsent(row, slug: slug),
           !UserDefaults.standard.bool(forKey: paidSearchKey) {
            throw ComposioCloudError.unavailable("Composios websøgning bruger saldo. Tillad det under Composio på iPhone, forbind din egen søgekonto, eller brug PC’ens søgning.")
        }
    }

    static func isConnectionFailure(_ error: Error) -> Bool {
        if let error = error as? URLError { return connectionCode(error.code.rawValue) }
        switch error as? APIError {
        case .offline, .unhealthy, .localNetwork: return true
        case .transport(let code): return connectionCode(code)
        default: return false
        }
    }

    private static func connectionCode(_ code: Int) -> Bool {
        [URLError.timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
         .dnsLookupFailed, .notConnectedToInternet].contains { $0.rawValue == code }
    }
}
