import Foundation

struct ComposioLinkedAccount: Identifiable, Hashable {
    let id: String
    let label: String
    let status: String
    var active: Bool { status == "ACTIVE" }
}

/// Directory matches are suggestions. Only a fresh SEARCH result for the exact
/// toolkit can authorize a connection operation. No tool names come from a prompt.
enum ComposioDirectory {
    typealias Object = [String: Any]
    enum Action { case list, add, remove(String) }

    // Kilde-Composio-Pipedream-163.csv, columns ID, Composio docs slug and name.
    private static let mappings = """
    21st|21st_mcp|21st MCP
    2chat|_2chat|2chat
    affinity|affinity|Affinity
    agentmail|agent_mail|Agent Mail
    ahrefs|ahrefs|Ahrefs
    airtable|airtable|Airtable
    airwallex|airwallex|Airwallex
    algolia|algolia|Algolia
    alphavantage|alpha_vantage|Alpha Vantage
    amplitude|amplitude|Amplitude
    apify|apify|Apify
    apollo|apollo|Apollo
    atlassian|atlassian_mcp|Atlassian MCP
    attio|attio|Attio
    basecamp|basecamp|Basecamp
    beehiiv|beehiiv|Beehiiv
    betterstack|better_stack|Better Stack
    bird|bird_mcp|Bird MCP
    brave-search|brave_search|Brave Search
    brex|brex|Brex
    brightdata|brightdata|Bright Data
    browserless|browserless|Browserless
    buffer|buffer|Buffer
    buildkite|buildkite|Buildkite
    calendly|calendly|Calendly
    canva|canva|Canva
    cartesia|cartesia|Cartesia
    circleback|circleback_mcp|Circleback MCP
    clarify|clarify_mcp|Clarify MCP
    clickhouse|clickhouse|ClickHouse
    clickup|clickup|ClickUp
    close|close|Close
    cloud66|cloud_66|Cloud 66
    cloudflare|cloudflare|Cloudflare
    cloudinary|cloudinary|Cloudinary
    coda|coda|Coda
    coinbase|coinbase|Coinbase
    coingecko|coingecko|CoinGecko
    coinmarketcap|coinmarketcap|CoinMarketCap
    composio|composio|Composio
    context7|context7_mcp|Context7 MCP
    convex|convex|Convex
    craft|craft_mcp|Craft MCP
    crustdata|crustdata|Crustdata
    customerio|customerio|Customer.io
    dart|dart|Dart
    datadog|datadog|Datadog
    dataforseo|dataforseo|DataForSEO
    deepwiki|deepwiki_mcp|DeepWiki MCP
    digitalocean|digital_ocean|DigitalOcean
    dropbox|dropbox|Dropbox
    elevenlabs|elevenlabs|ElevenLabs
    evernote|evernote_mcp|Evernote MCP
    exa|exa|Exa
    excalidraw|excalidraw_mcp|Excalidraw MCP
    extend|extend_mcp|Extend MCP
    fal|fal_ai|Fal.ai
    fathom|fathom|Fathom
    figma|figma|Figma
    firecrawl|firecrawl|Firecrawl
    fireflies|fireflies|Fireflies
    folk|folk|Folk
    freee|freee|freee
    gitbook|gitbook_mcp|GitBook MCP
    godaddy|godaddy_mcp|GoDaddy MCP
    grafana|grafana|Grafana
    granola|granola_mcp|Granola MCP
    greenhouse|greenhouse|Greenhouse
    harmonic|harmonic|Harmonic
    helpscout|help_scout|Help Scout
    hex|hex|Hex
    heyreach|heyreach|Heyreach
    higgsfield|higgsfield|Higgsfield
    highlevel|highlevel_mcp|HighLevel MCP
    hostinger|hostinger|Hostinger
    hubspot|hubspot|HubSpot
    huggingface|hugging_face|Hugging Face
    incidentio|incident_io|incident.io
    instantly|instantly|Instantly
    intercom|intercom|Intercom
    kajabi|kajabi|Kajabi
    kit|kit|Kit
    klaviyo|klaviyo|Klaviyo
    lark|lark|Lark
    launchdarkly|launch_darkly|LaunchDarkly
    lemlist|lemlist|Lemlist
    linear|linear|Linear
    longbridge|longbridge_mcp|Longbridge MCP
    lusha|lusha|Lusha
    magicpatterns|magic_patterns_mcp|Magic Patterns MCP
    mailerlite|mailerlite|MailerLite
    make|make|Make
    mem|mem|Mem
    mercury|mercury_mcp|Mercury MCP
    metricool|metricool_mcp|Metricool MCP
    miro|miro|Miro
    mixpanel|mixpanel|Mixpanel
    mobbin|mobbin|Mobbin
    monday|monday|Monday
    mural|mural|Mural
    navan|navan|Navan
    neon|neon|Neon
    netlify|netlify_mcp|Netlify MCP
    notion|notion|Notion
    omnisend|omnisend|Omnisend
    otter|otter_ai_mcp|Otter.ai MCP
    pandadoc|pandadoc|PandaDoc
    parallel|parallel|Parallel
    picsart|picsart_mcp|Picsart MCP
    pipedrive|pipedrive|Pipedrive
    planetscale|planetscale|PlanetScale
    posthog|posthog|PostHog
    postiz|postiz_mcp|Postiz
    postman|postman|Postman
    prisma|prisma|Prisma
    pylon|pylon_mcp|Pylon MCP
    quo|quo|Quo
    railway|railway|Railway
    raindrop|raindrop|Raindrop.io
    ramp|ramp|Ramp
    readai|read_ai_mcp|Read AI MCP
    render|render|Render
    resend|resend|Resend
    roam|roam|Roam
    runpod|runpod|RunPod
    runway|runway|Runway
    sanity|sanity|Sanity
    scrapecreators|scrapecreators|ScrapeCreators
    searchatlas|searchatlas_mcp|Search Atlas MCP
    semrush|semrush|Semrush
    sentry|sentry|Sentry
    seranking|se_ranking|SE Ranking
    servicem8|servicem8|Servicem8
    smartlead|smartlead|Smartlead
    square|square|Square
    statsig|statsig|Statsig
    stripe|stripe|Stripe
    supabase|supabase|Supabase
    supermemory|supermemory|Supermemory
    tableau|tableau|Tableau
    tavily|tavily|Tavily
    ticktick|ticktick|Ticktick
    tinyfish|tinyfish|TinyFish
    todoist|todoist|Todoist
    trello|trello|Trello
    turso|turso|Turso
    typeform|typeform|Typeform
    typefully|typefully|Typefully
    vercel|vercel|Vercel
    vidiq|vidiq_mcp|vidIQ MCP
    webflow|webflow|Webflow
    wellnessproject|wellness_project_mcp|Wellness Project MCP
    whop|whop|Whop
    windsor|windsor_ai|Windsor.ai
    wix|wix|Wix
    wordpress|wordpress_com|WordPress.com
    workable|workable|Workable
    workos|workos|WorkOS
    ynab|ynab|YNAB
    you|yousearch|You.com
    zoominfo|zoominfo|Zoominfo
    """
    static let matches: [String: String] = {
        var result: [String: String] = [:]
        for line in mappings.split(separator: "\n") {
            let fields = line.split(separator: "|")
            result[String(fields[0])] = String(fields[1])
        }
        return result
    }()

    private static let extra = [
        "gmail": "Gmail", "googlecalendar": "Google Kalender", "googledrive": "Google Drive",
        "googlesheets": "Google Sheets", "googlephotos": "Google Fotos", "google_maps": "Google Maps",
        "googledocs": "Google Docs", "googleslides": "Google Slides", "youtube": "YouTube",
        "github": "GitHub", "one_drive": "OneDrive", "outlook": "Outlook", "slack": "Slack",
        "discord": "Discord", "twitch": "Twitch", "facebook": "Facebook",
        "deepseek": "DeepSeek", "veo": "Veo", "grok": "Grok"
    ]
    static let additionalToolkits = extra.keys.sorted()
    private static let names: [String: String] = {
        var result = extra
        for line in mappings.split(separator: "\n") {
            let fields = line.split(separator: "|")
            result[String(fields[1])] = String(fields[2])
        }
        return result
    }()
    static func toolkit(for id: String) -> String? { matches[id] ?? (names[id] == nil ? nil : id) }
    static func name(for toolkit: String) -> String { names[toolkit] ?? toolkit.replacingOccurrences(of: "_", with: " ").capitalized }

    static func valid(_ toolkit: String) -> Bool {
        toolkit.range(of: #"\A[a-z0-9_][a-z0-9_-]{0,79}\z"#, options: .regularExpression) != nil
            && !["instagram", "meta_ads", "meta-ads"].contains(toolkit)
    }

    private static func identifier(_ value: Any?) throws -> String {
        guard let id = value as? String,
              id.range(of: #"\A[A-Za-z0-9_:-]{1,200}\z"#, options: .regularExpression) != nil else {
            throw ComposioCloudError.invalidResponse
        }
        return id
    }

    static func operation(_ toolkit: String, _ action: Action) throws -> [String: String] {
        guard valid(toolkit) else { throw APIError.input }
        switch action {
        case .list: return ["name": toolkit, "action": "list"]
        case .add: return ["name": toolkit, "action": "add"]
        case .remove(let id): return ["name": toolkit, "action": "remove", "account_id": try identifier(id)]
        }
    }

    static func session(_ data: Object) throws -> String {
        try identifier((data["session"] as? Object)?["id"])
    }

    static func discovered(_ data: Object) throws -> [String: Object] {
        guard let rows = data["toolkit_connection_statuses"] as? [Object] else {
            throw ComposioCloudError.invalidResponse
        }
        var result: [String: Object] = [:]
        for row in rows {
            guard let slug = row["toolkit"] as? String, valid(slug) else { continue }
            guard result[slug] == nil else { throw ComposioCloudError.invalidResponse }
            result[slug] = row
        }
        return result
    }

    // Connect returns either a map keyed by toolkit or a list of named results.
    static func result(_ data: Object, for toolkit: String) throws -> Object {
        let row: Object?
        if let map = data["results"] as? Object {
            row = map[toolkit] as? Object
        } else if let rows = data["results"] as? [Object] {
            let matches = rows.filter { ($0["toolkit"] ?? $0["name"]) as? String == toolkit }
            row = matches.count == 1 ? matches.first : nil
        } else {
            row = data[toolkit] as? Object ?? (data["toolkit"] as? String == toolkit ? data : nil)
        }
        guard let row, row["successful"] as? Bool != false, row["success"] as? Bool != false,
              row["error"] == nil || row["error"] is NSNull,
              row["toolkit"] == nil || row["toolkit"] as? String == toolkit else {
            throw ComposioCloudError.unavailable("Composio kunne ikke bekræfte den valgte tjeneste. Tjek forbindelsen igen.")
        }
        return row
    }

    static func accounts(_ row: Object, toolkit: String? = nil) throws -> [ComposioLinkedAccount] {
        guard let accounts = (row["accounts"] ?? row["connected_accounts"]) as? [Object], accounts.count <= 100 else {
            throw ComposioCloudError.invalidResponse
        }
        var ids = Set<String>()
        let parsed = try accounts.map { account -> ComposioLinkedAccount in
            let id = try identifier(account["id"] ?? account["account_id"] ?? account["connected_account_id"])
            guard ids.insert(id).inserted,
                  account["toolkit"] == nil || account["toolkit"] as? String == toolkit,
                  account["account_id"] == nil || account["account_id"] as? String == id,
                  let status = account["status"] as? String,
                  status.range(of: #"\A[A-Z_]{1,40}\z"#, options: .regularExpression) != nil else {
                throw ComposioCloudError.invalidResponse
            }
            let alias = (account["alias"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let label = alias.isEmpty ? id : "\(alias.prefix(64)) · \(id.suffix(8))"
            return .init(id: id, label: label, status: account["is_disabled"] as? Bool == true ? "DISABLED" : status)
        }
        if let active = row["has_active_connection"] as? Bool, active != parsed.contains(where: \.active) {
            throw ComposioCloudError.invalidResponse
        }
        return parsed
    }

    static func confirmed(_ rows: [ComposioLinkedAccount], existing: Set<String>, expected: String?) -> Bool {
        let added = rows.filter { $0.active && !existing.contains($0.id) }
        if let expected { return added.contains { $0.id == expected } }
        return added.count == 1
    }

    static func requireRemoval(_ id: String, displayed: [ComposioLinkedAccount],
                               current: [ComposioLinkedAccount]) throws {
        guard let original = displayed.first(where: { $0.id == id }), current.contains(original) else {
            throw ComposioCloudError.unavailable("Kontoen er ændret. Tjek den valgte konto igen.")
        }
    }

    static func login(_ row: Object) throws -> (URL, String?) {
        guard let url = row["redirect_url"] as? String, url.utf8.count <= 2048,
              let parts = URLComponents(string: url), parts.scheme == "https",
              parts.percentEncodedHost == "connect.composio.dev", parts.user == nil, parts.password == nil,
              parts.port == nil, parts.fragment == nil,
              parts.percentEncodedPath.range(of: #"\A/link/[A-Za-z0-9_-]{1,512}\z"#, options: .regularExpression) != nil,
              let validURL = parts.url else {
            throw ComposioCloudError.unavailable("Composio gav ikke et gyldigt loginlink til tjenesten.")
        }
        let accountID = row["account_id"] ?? row["connected_account_id"]
        return (validURL, try accountID.map { try identifier($0) })
    }

    // Fixed, reviewed reads. No arbitrary tool, request body, URL, or write
    // arguments from a model or the directory. Gmail has a separate consent path.
    private static let reads: [String: String] = [
        "canva": "CANVA_LIST_USER_DESIGNS", "figma": "FIGMA_GET_CURRENT_USER",
        "elevenlabs": "ELEVENLABS_GET_VOICES", "cartesia": "CARTESIA_LIST_VOICES",
        "cloudinary": "CLOUDINARY_LIST_IMAGES", "notion": "NOTION_SEARCH_NOTION_PAGE",
        "todoist": "TODOIST_GET_ALL_TASKS", "dropbox": "DROPBOX_LIST_FILES_IN_FOLDER",
        "googledrive": "GOOGLEDRIVE_FIND_FILE", "googlesheets": "GOOGLESHEETS_SEARCH_SPREADSHEETS",
        "googlecalendar": "GOOGLECALENDAR_EVENTS_LIST", "trello": "TRELLO_GET_MEMBERS_BOARDS_BY_ID_MEMBER",
        "github": "GITHUB_LIST_REPOSITORIES_FOR_THE_AUTHENTICATED_USER", "youtube": "YOUTUBE_LIST_CHANNELS",
        "one_drive": "ONE_DRIVE_GET_ROOT", "slack": "SLACK_LIST_ALL_CHANNELS",
        "clickup": "CLICKUP_GET_AUTHORIZED_TEAMS_WORKSPACES", "hubspot": "HUBSPOT_LIST_COMPANIES",
        "linear": "LINEAR_LIST_LINEAR_TEAMS", "miro": "MIRO_GET_BOARDS2",
        "typeform": "TYPEFORM_LIST_FORMS", "vercel": "VERCEL_GET_PROJECTS"
    ]
    static let readableToolkits = reads.keys.sorted()
    static func canRead(_ toolkit: String) -> Bool { reads[toolkit] != nil }
    static func readSlug(_ toolkit: String) throws -> String {
        guard let slug = reads[toolkit] else {
            throw ComposioCloudError.unavailable("Denne tjeneste har endnu ingen godkendt læsefunktion.")
        }
        return slug
    }

    // Keep an intentionally small projection. Provider payloads can contain
    // signed download links, private configuration, or huge nested records.
    static func preview(_ output: Object) throws -> String {
        let fields: Set<String> = [
            "name", "title", "display_name", "displayname", "handle", "username", "login",
            "full_name", "summary", "description", "snippet", "text", "plain_text", "content",
            "status", "state", "type", "category", "format", "mimetype", "resource_type",
            "public_id", "path_display", "voice_id", "language", "duration", "size",
            "start", "end", "date", "datetime", "due", "created_at", "updated_at", "modifiedtime",
            "updatedat", "createdat", "last_edited_time", "publishedat", "server_modified"
        ]
        var records: [Object] = []
        func collect(_ value: Any, depth: Int) {
            guard depth < 10, records.count < 10 else { return }
            if let list = value as? [Any] {
                for item in list.prefix(10) { collect(item, depth: depth + 1) }
            } else if let row = value as? Object {
                var record: Object = [:]
                for (key, item) in row where fields.contains(key.lowercased()) {
                    if let text = item as? String { record[key] = String(text.prefix(300)) }
                    else if let number = item as? NSNumber { record[key] = number }
                }
                if !record.isEmpty { records.append(record) }
                for key in row.keys.sorted() where !["credentials", "auth", "headers", "secrets", "tokens"].contains(key.lowercased()) {
                    if let item = row[key] { collect(item, depth: depth + 1) }
                }
            }
        }
        collect(output, depth: 0)
        if records.isEmpty { return "Ingen oplysninger at vise i denne forhåndsvisning." }
        let data = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys, .prettyPrinted])
        return String(String(decoding: data, as: UTF8.self).prefix(6000))
    }

    static func arguments(_ toolkit: String, schema: Object, query: String) throws -> Object {
        _ = try readSlug(toolkit)
        guard let properties = schema["properties"] as? Object else { throw ComposioCloudError.invalidResponse }
        var arguments: Object = [:]
        func set(_ fields: [String], _ value: Any) {
            if let key = fields.first(where: { properties[$0] != nil }) { arguments[key] = value }
        }
        set(["limit", "max_results", "maxResults", "page_size", "pageSize", "per_page"], 10)
        let term = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
        switch toolkit {
        case "trello": set(["id_member", "idMember", "id", "member_id"], "me")
        case "youtube":
            set(["mine"], true)
            set(["part"], "snippet")
            guard arguments["mine"] != nil else { throw ComposioCloudError.invalidResponse }
        case "dropbox": set(["path"], "")
        case "googlecalendar":
            set(["calendar_id", "calendarId"], "primary")
            set(["time_min", "timeMin"], ISO8601DateFormatter().string(from: Date()))
            set(["single_events", "singleEvents"], true)
            if !term.isEmpty { set(["q"], term) }
        case "googledrive":
            let escaped = term.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            set(["q"], term.isEmpty ? "trashed = false" : "trashed = false and name contains '\(escaped)'")
            set(["order_by", "orderBy"], "modifiedTime desc")
        case "googlesheets", "notion", "canva":
            if !term.isEmpty { set(["query", "search_query", "search", "title"], term) }
        default: break
        }
        let required = schema["required"] as? [String] ?? []
        guard required.allSatisfy({ arguments[$0] != nil }) else {
            throw ComposioCloudError.unavailable("Læsefunktionen kræver flere oplysninger, end appen kan sende.")
        }
        return arguments
    }
}
