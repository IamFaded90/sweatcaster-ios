import Foundation

@MainActor enum AgentInternetTools {
    static var phoneAvailable: Bool { ComposioPhoneKey.exists() }
    static let paidSearchKey = "fadedai.composio.phone.paid-search.v1"

    static func research(query: String, api: LiveAPI?) async throws -> AgentWebSources {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 2_000 else { throw APIError.input }
        let pc: (() async throws -> AgentWebSources)? = api.map { api in
            { _ = try await api.health(); return try await api.chatResearch(query: query) }
        }
        return try await AgentInternetRead.run(phoneAvailable: phoneAvailable, computer: pc,
            mayFallback: isConnectionFailure) {
            let client = try await ComposioCloud.client()
            let url = URL(string: query)
            let isLink = url?.host != nil && ["https", "http"].contains(url?.scheme?.lowercased() ?? "")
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
            let pages: [AgentInternetPayload.Page]
            do { pages = try AgentInternetPayload.pages(output, extracted: isLink) }
            catch { throw ComposioCloudError.unavailable("Søgningen gav ingen læsbare kilder. Prøv et andet søgeord eller link.") }
            return AgentWebSources(context: pages.map { "\($0.title)\n\($0.url.absoluteString)\n\($0.text)" }.joined(separator: "\n\n"),
                sources: pages.map { .init(title: $0.title, url: $0.url, readPage: $0.readPage) })
        }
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
    static func phoneAgentMailSearch(query: String, accountID: String? = nil) async throws -> (accountID: String, messages: BotMailMessages) {
        let client = try await AgentPhoneMailClient.connect()
        if let accountID, client.accountID != accountID {
            throw ComposioCloudError.unavailable("Mailkontoen er ændret. Genforbind den oprindelige konto, eller start en ny opgave med den ønskede konto.")
        }
        let output = try await client.call("GMAIL_FETCH_EMAILS", gmailSearchArguments(query), pinAccount: true)
        return (client.accountID, try mailMessages(output))
    }

    static func phoneAgentMailRead(id: String, accountID: String) async throws -> BotMailContent {
        guard AgentInternetPayload.identifier(id) != nil else { throw APIError.input }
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

    private static func mailMessages(_ output: [String: Any]) throws -> BotMailMessages {
        do {
            return BotMailMessages(messages: try AgentInternetPayload.mails(output).map {
                .init(id: $0.id, sender: $0.sender, subject: $0.subject, timestamp: $0.timestamp, threadID: $0.threadID)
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

    static func parcelEvidence(reference: AssistantParcelWatch.Reference) async throws
        -> (trackingID: String?, accountID: String, observation: AssistantParcelWatch.Observation?) {
        let client = try await AgentPhoneMailClient.connect()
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
