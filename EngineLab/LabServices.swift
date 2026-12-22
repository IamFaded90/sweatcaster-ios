import Foundation
import PhoneAgentCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

struct LabServiceAccount: Identifiable, Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case direct = "Direkte", composio = "Composio", mcp = "MCP", openAPI = "OpenAPI"
    }

    private(set) var id = UUID()
    let mode: Mode
    let service: DirectRead?
    let label: String
    var token: LabServiceToken
    var client = ""    // OAuth client, Composio user or MCP URL. Never provided by the model.
    var subject = ""   // OAuth subject or Composio connected account
    var apiKey = false
    var tools = [LabMCPTool]()
    var checked = Date()

    var toolkit: String?
    var dynamic: Bool { mode == .mcp || mode == .openAPI || toolkit != nil }
    var title: String { service?.title ?? toolkit ?? mode.rawValue }
    var display: String { title + " · " + label }
    var description: String { service?.purpose ?? "Benyt kun en server, du stoler på. Vælg ét læseværktøj og bekræft de præcise argumenter." }

    // Only present immediately after a successful metadata request. A stored
    // account alone never proves this login or any permission is still valid.
    var identityResult: String {
        if dynamic { return "Værktøjsliste hentet. Ingen værktøjer er kørt." }
        if service == .gmail { return "Gmail-profil bekræftet. Ingen mails læst." }
        if mode == .composio { return "Konto aktiv hos Composio. Læseadgang til indhold er ikke testet." }
        return "Login bekræftet. Læseadgang til indhold er ikke testet."
    }
}

@MainActor enum LabServices {
    // Whitelist only safe metadata. Composio may include credential-bearing
    // state, data and auth_config objects. Never persist or log the raw response.
    struct Candidate: Identifiable {
        let id:String
        let service:DirectRead
        let configID:String?
        let status:String
        var usable:Bool { status == "ACTIVE" }
        var title:String { service.title + " · …" + String(id.suffix(6)) }
    }

    static func discover(user:String, key:String) async throws -> [Candidate] {
        try await privateAccounts(user:user,key:key).compactMap(\.direct).sorted { $0.title < $1.title }
    }

    struct PrivateAccount: Identifiable {
        let id:String
        let slug:String
        let configID:String?
        let status:String
        var direct:Candidate? {
            guard let service = LabServices.directService(slug) else { return nil }
            return .init(id:id,service:service,configID:configID,status:status)
        }
        var title:String { slug + " · …" + String(id.suffix(6)) }
    }
    // Provider slugs can be joined or snake_case, but arbitrary underscores
    // must not map an unrelated toolkit to an approved first-party route.
    private nonisolated static func directService(_ slug:String) -> DirectRead? {
        if let service = DirectRead(rawValue:slug) { return service }
        let parts = slug.split(separator:"_",omittingEmptySubsequences:false)
        guard parts.count == 2, ["google","microsoft","one"].contains(String(parts[0])) else { return nil }
        return DirectRead(rawValue:parts.joined())
    }

    static func privateAccounts(user:String,key:String) async throws -> [PrivateAccount] {
        guard validKey(key), !user.isEmpty, user.utf8.count <= 256, !user.contains(",") else { throw DirectError.invalid }
        var rows = [PrivateAccount](), seen = Set<String>(), cursors = Set<String>()
        var query = ["user_ids":user, "account_type":"PRIVATE", "limit":"50"]
        for _ in 0..<20 {
            guard let url = URL(string:"https://backend.composio.dev/api/v3/connected_accounts?" + LabServiceRules.form(query))
            else { throw DirectError.invalid }
            var req = URLRequest(url:url)
            req.setValue(key,forHTTPHeaderField:"x-api-key")
            let result = try await request(req)
            guard let items = result["items"] as? [[String:Any]] else { throw DirectError.rejected }
            for item in items {
                guard item["user_id"] as? String == user,
                      (item["account_type"] as? String ?? "PRIVATE") == "PRIVATE",
                      ((item["experimental"] as? [String:Any])?["account_type"] as? String ?? "PRIVATE") == "PRIVATE",
                      let id = item["id"] as? String, validID(id),
                      let slug = (item["toolkit"] as? [String:Any])?["slug"] as? String,
                      slug.range(of:#"^[A-Za-z0-9_]{1,70}$"#,options:.regularExpression) != nil,
                      seen.insert(id).inserted else { continue }
                let config = item["auth_config"] as? [String:Any]
                let disabled = item["is_disabled"] as? Bool == true || config?["is_disabled"] as? Bool == true ||
                    config?["status"] as? String == "DISABLED"
                let status = item["status"] as? String ?? ""
                let known = ["ACTIVE","INACTIVE","INITIALIZING","INITIATED","EXPIRED","FAILED","REVOKED","PENDING"]
                let configID = config?["id"] as? String
                let normalized = slug.lowercased()
                if directService(normalized) == nil,
                   DirectRead(rawValue:normalized.replacingOccurrences(of:"_",with:"")) != nil { continue }
                rows.append(PrivateAccount(id:id,slug:normalized,configID:configID,status:disabled ? "DISABLED" : (known.contains(status) ? status : "UNKNOWN")))
            }
            guard let cursor = result["next_cursor"] as? String, !cursor.isEmpty else {
                return rows.sorted { $0.title < $1.title }
            }
            guard cursor.utf8.count <= 2048, cursors.insert(cursor).inserted else { throw DirectError.rejected }
            query["cursor"] = cursor
        }
        throw DirectError.large
    }

    private static func validID(_ value:String) -> Bool {
        validKey(value) && value.range(of:#"^ca_[a-zA-Z0-9_-]{1,160}$"#,options:.regularExpression) != nil
    }

    struct AuthConfig:Identifiable,Equatable {
        let id:String
        let service:DirectRead
        var title:String { service.title + " · …" + String(id.suffix(6)) }
    }

    struct Login {
        let config:AuthConfig
        let accountID:String
        let user:String
    }

    static func authConfigs(key:String) async throws -> [AuthConfig] {
        guard validKey(key) else { throw DirectError.invalid }
        var query = ["is_composio_managed":"true","show_disabled":"false"]
        var configs = [AuthConfig](), seen = Set<String>(), cursors = Set<String>()
        for _ in 0..<20 {
            guard let url = URL(string:"https://backend.composio.dev/api/v3/auth_configs?" + LabServiceRules.form(query))
            else { throw DirectError.invalid }
            var req = URLRequest(url:url)
            req.setValue(key,forHTTPHeaderField:"x-api-key")
            let result = try await request(req)
            guard let items = result["items"] as? [[String:Any]] else { throw DirectError.rejected }
            for item in items {
                guard item["status"] as? String == "ENABLED",
                      item["is_composio_managed"] as? Bool == true,
                      item["auth_scheme"] as? String == "OAUTH2",
                      let id = item["id"] as? String, validKey(id),
                      id.range(of:#"^ac_[a-zA-Z0-9_-]{1,160}$"#,options:.regularExpression) != nil,
                      let slug = (item["toolkit"] as? [String:Any])?["slug"] as? String,
                      let service = directService(slug.lowercased()),
                      seen.insert(id).inserted else { continue }
                configs.append(AuthConfig(id:id,service:service))
            }
            guard let cursor = result["next_cursor"] as? String, !cursor.isEmpty else {
                return configs.sorted { $0.title < $1.title }
            }
            guard cursor.utf8.count <= 2048, cursors.insert(cursor).inserted else { throw DirectError.rejected }
            query["cursor"] = cursor
        }
        throw DirectError.large
    }

    static func login(_ config:AuthConfig,user:String,key:String) async throws -> (Login,URL) {
        guard !user.isEmpty, user.utf8.count <= 256, !user.contains(","),
              try await authConfigs(key:key).contains(config) else { throw DirectError.changed }
        var req = URLRequest(url:URL(string:"https://backend.composio.dev/api/v3/connected_accounts/link")!)
        req.httpMethod = "POST"
        req.setValue(key,forHTTPHeaderField:"x-api-key")
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject:["auth_config_id":config.id,"user_id":user])
        let response = try await request(req,status:201)
        // Never open a generic redirect, custom domain, URL with query, or token mismatch.
        guard let id = response["connected_account_id"] as? String, validID(id),
              let token = response["link_token"] as? String, validKey(token),
              token.range(of:#"^lk_[A-Za-z0-9_-]{1,512}$"#,options:.regularExpression) != nil,
              let link = response["redirect_url"] as? String,
              link == "https://connect.composio.dev/link/" + token,
              let url = URL(string:link) else { throw DirectError.rejected }
        return (Login(config:config,accountID:id,user:user),url)
    }

    static func confirm(_ pending:Login,key:String) async throws -> Candidate {
        let items = try await discover(user:pending.user,key:key)
        guard let item = items.first(where:{ $0.id == pending.accountID && $0.service == pending.config.service &&
            $0.configID == pending.config.id && $0.usable }) else { throw DirectError.notReady }
        return item
    }
    // All credentials and labels are device-only Keychain data. No app group or iCloud.
    #if LAB_SERVICE_TESTS
    static var fixture = [UUID:[LabServiceAccount]]()
    static var mock: ((URLRequest) throws -> [String:Any])?
    #elseif canImport(Security)
    // Keychain entries can survive a reinstall. The starter bot deliberately
    // has a stable UUID, so namespace credentials by installation as well.
    private static let installation:String = {
        let key = "LabServices.installation"
        if let saved = UserDefaults.standard.string(forKey:key) { return saved }
        let value = UUID().uuidString
        UserDefaults.standard.set(value,forKey:key)
        return value
    }()
    private static func query(_ id: UUID) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"FadedAI.Test.Services.v1." + installation, kSecAttrAccount as String:id.uuidString]
    }
    #endif

    static func accounts(_ owner: UUID) throws -> [LabServiceAccount] {
        #if LAB_SERVICE_TESTS
        return fixture[owner] ?? []
        #elseif canImport(Security)
        var q = query(owner)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let d = item as? Data,
              let rows = try? JSONDecoder().decode([LabServiceAccount].self, from:d) else { throw DirectError.storage }
        return rows
        #else
        throw DirectError.storage
        #endif
    }

    private static func save(_ owner: UUID, _ rows: [LabServiceAccount]) throws {
        #if LAB_SERVICE_TESTS
        fixture[owner] = rows
        #elseif canImport(Security)
        var request = query(owner)
        if rows.isEmpty {
            let code = SecItemDelete(request as CFDictionary)
            guard code == errSecSuccess || code == errSecItemNotFound else { throw DirectError.storage }
            return
        }
        let fields = [kSecValueData as String:try JSONEncoder().encode(rows)]
        let result = SecItemUpdate(request as CFDictionary, fields as CFDictionary)
        if result == errSecSuccess { return }
        guard result == errSecItemNotFound else { throw DirectError.storage }
        request[kSecValueData as String] = fields[kSecValueData as String]
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(request as CFDictionary,nil) == errSecSuccess else { throw DirectError.storage }
        #else
        throw DirectError.storage
        #endif
    }

    static func purge(owner:UUID) throws {
        let removed = try accounts(owner)
        try save(owner, [])
        for row in removed { UserDefaults.standard.removeObject(forKey: "lab.watch.\(owner).\(row.id)") }
        LabCatalogStore.clear(owner)
    }

    static func quickGmail(owner:UUID) -> LabServiceGrant? {
        guard let rows = try? accounts(owner).filter({ $0.service == .gmail }),
              rows.count == 1, let row = rows.first else { return nil }
        return LabServiceGrant(owner:owner,row:row)
    }

    static func disconnect(owner:UUID, id:UUID) throws {
        try save(owner, accounts(owner).filter { $0.id != id })
        UserDefaults.standard.removeObject(forKey: "lab.watch.\(owner).\(id)")
    }

    static func current(_ owner:UUID, _ id:UUID) throws -> LabServiceAccount {
        try Task.checkCancellation()
        guard let row = try accounts(owner).first(where: { $0.id == id }) else { throw DirectError.changed }
        return row
    }

    static func install(_ row:LabServiceAccount, owner:UUID) throws {
        try Task.checkCancellation()
        var rows = try accounts(owner)
        rows.removeAll { $0.mode == row.mode && $0.service == row.service &&
            $0.client == row.client && $0.subject == row.subject }
        try save(owner, rows + [row])
    }

    static func request(_ req:URLRequest,status:Int = 200,allowArray:Bool = false) async throws -> [String:Any] {
        try Task.checkCancellation()
        #if LAB_SERVICE_TESTS
        guard let mock else { throw DirectError.rejected }
        return try mock(req)
        #else
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 45
        let session = URLSession(configuration:config, delegate:LabNoRedirects(), delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        #if canImport(FoundationNetworking)
        let (data,response) = try await session.data(for:req)
        guard data.count <= 4_000_000 else { throw DirectError.large }
        #else
        let (bytes,response) = try await session.bytes(for:req)
        var data = Data()
        for try await byte in bytes {
            guard data.count < 4_000_000 else { throw DirectError.large }
            data.append(byte)
        }
        #endif
        guard let http = response as? HTTPURLResponse else { throw DirectError.offline }
        if http.statusCode == 401 { throw DirectError.expired }
        guard http.statusCode == status, let payload = try? JSONSerialization.jsonObject(with:data) else { throw DirectError.rejected }
        if allowArray, let items = payload as? [Any] { return ["items":items] }
        guard let json = payload as? [String:Any], json["error"] == nil || json["error"] is NSNull else { throw DirectError.rejected }
        return json
        #endif
    }

    static func validKey(_ key:String) -> Bool {
        (1...8192).contains(key.utf8.count) && key.utf8.allSatisfy { (33...126).contains($0) }
    }

    // Only adapter-defined endpoints reach the proxy. The model cannot select a host,
    // a method, a Composio action slug, an account, or an authentication header.
    static func get(_ url:URL, row:LabServiceAccount) async throws -> [String:Any] {
        switch row.mode {
        case .direct: return try await LabServiceOAuth.request(url, access:row.token.access)
        case .mcp,.openAPI: throw DirectError.invalid
        case .composio:
            guard validID(row.subject),
                  !row.client.isEmpty, validKey(row.token.access) else { throw DirectError.invalid }
            var req = URLRequest(url:URL(string:"https://backend.composio.dev/api/v3/tools/execute/proxy")!)
            req.httpMethod = "POST"
            req.setValue(row.token.access, forHTTPHeaderField:"x-api-key")
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject:[
                "method":"GET", "endpoint":url.absoluteString,
                "user_id":row.client, "connected_account_id":row.subject])
            let json = try await request(req)
            guard json["status"] as? Int == 200,
                  let object = json["data"] as? [String:Any], object["error"] == nil else { throw DirectError.rejected }
            return object
        }
    }

    static func gmailAddress(_ row:LabServiceAccount) async throws -> String {
        guard row.service == .gmail, let url = URL(string:DirectRead.gmail.listing) else { throw DirectError.invalid }
        let profile = try await get(url,row:row)
        guard let mail = profile["emailAddress"] as? String, mail.utf8.count <= 320,
              mail.split(separator:"@",omittingEmptySubsequences:false).count == 2,
              !mail.hasPrefix("@"), !mail.hasSuffix("@"), !mail.contains(where:\.isWhitespace),
              row.token.access.count < 8 || !mail.contains(row.token.access) else { throw DirectError.rejected }
        return mail
    }

    private static func checkComposio(_ row:LabServiceAccount) async throws {
        guard let service = row.service, validID(row.subject) else { throw DirectError.invalid }
        let accounts = try await privateAccounts(user:row.client,key:row.token.access)
        guard accounts.contains(where:{ item in
            item.id == row.subject && item.status == "ACTIVE" && item.direct?.service == service
        }) else { throw DirectError.changed }
    }

    static func composio(_ service:DirectRead, user:String, account:String, key:String) async throws -> LabServiceAccount {
        // Recheck the selected account. Discovery may now be stale.
        let token = LabServiceToken(access:key, refresh:nil, expires:.distantFuture)
        let identity = LabServiceAccount(mode:.composio,service:service,label:account,
                                         token:token,client:user,subject:account)
        try await checkComposio(identity)
        try Task.checkCancellation()
        let label = service == .gmail ? try await gmailAddress(identity) : "…"+String(account.suffix(6))
        return LabServiceAccount(mode:.composio,service:service,label:label,token:token,client:user,subject:account)
    }

    static func mcp(_ endpoint:String, key:String, apiKey:Bool) async throws -> LabServiceAccount {
        guard let host = LabServiceRules.server(endpoint)?.host, key.isEmpty || validKey(key) else { throw DirectError.invalid }
        let tools = try await LabMCP.catalog(endpoint, secret:key, apiKey:apiKey)
        guard !tools.isEmpty else { throw DirectError.notReady }
        return LabServiceAccount(mode:.mcp,service:nil,label:host,
            token:.init(access:key,refresh:nil,expires:.distantFuture), client:endpoint,apiKey:apiKey,tools:tools)
    }

    static func openAPI(_ endpoint:String,key:String,apiKey:Bool) async throws -> LabServiceAccount {
        guard let host = LabServiceRules.server(endpoint)?.host, key.isEmpty || validKey(key) else { throw DirectError.invalid }
        var row = LabServiceAccount(mode:.openAPI,service:nil,label:host,token:.init(access:key,refresh:nil,expires:.distantFuture),
                                    client:endpoint,apiKey:apiKey)
        row.tools = try await LabCatalogTransport.list(row)
        return row
    }

    static func dynamic(_ candidate:PrivateAccount,user:String,key:String) async throws -> LabServiceAccount {
        guard candidate.status == "ACTIVE", candidate.direct == nil else { throw DirectError.invalid }
        var row = LabServiceAccount(mode:.composio,service:nil,label:"…" + String(candidate.id.suffix(6)),
                                    token:.init(access:key,refresh:nil,expires:.distantFuture),client:user,
                                    subject:candidate.id,apiKey:true,toolkit:candidate.slug)
        row.tools = try await LabCatalogTransport.list(row)
        return row
    }

    // Shared by chat and connection settings. Do not fetch a sample of the
    // user's content, run a tool, or return credentials and provider payloads.
    static func checkIdentity(owner:UUID, id:UUID) async throws -> String {
        do {
            let checked = try await refreshIdentity(owner:owner,id:id)
            return checked.identityResult
        } catch let error as DirectError { throw error }
        catch {
            try Task.checkCancellation()
            throw DirectError.offline
        }
    }

    private static func refreshIdentity(owner:UUID, id:UUID) async throws -> LabServiceAccount {
        var row = try current(owner,id)
        let original = row
        func checkCurrent() throws {
            guard try current(owner,id) == original else { throw DirectError.changed }
        }
        if row.dynamic {
            row.tools = try await LabCatalogTransport.list(row)
        } else {
            guard let service = row.service else { throw DirectError.invalid }
            switch row.mode {
            case .direct:
                if row.token.expires <= Date() {
                    guard let refresh = row.token.refresh, !refresh.isEmpty else { throw DirectError.expired }
                    row.token = try await LabServiceOAuth.token(service,fields:[
                        "client_id":row.client,"grant_type":"refresh_token","refresh_token":refresh])
                }
                try checkCurrent()
                let (sub, name) = try await LabServiceOAuth.identity(service,row.token)
                guard sub == row.subject, name.lowercased() == row.label.lowercased() else { throw DirectError.changed }
            case .composio: try await checkComposio(row)
            default: throw DirectError.invalid
            }
            if service == .gmail {
                try checkCurrent()
                guard try await gmailAddress(row).lowercased() == row.label.lowercased() else { throw DirectError.changed }
            }
        }
        try checkCurrent()
        row.checked = Date()
        try save(owner,accounts(owner).map { $0.id == id ? row : $0 })
        return row
    }

    // A user-enabled watch only asks for opaque IDs within a bounded time window.
    static func eventIDs(owner: UUID, account: UUID, since: Date, until: Date) async throws -> Set<String> {
        let row = try await refreshIdentity(owner: owner, id: account)
        var params: [String:String]
        let endpoint: String
        let key: String
        let pageKey: String
        switch row.service {
        case .gmail:
            endpoint = "https://gmail.googleapis.com/gmail/v1/users/me/messages"
            params = ["q":"in:inbox after:\(Int(since.timeIntervalSince1970) - 1) before:\(Int(until.timeIntervalSince1970) + 1)", "fields":"messages(id),nextPageToken","maxResults":"100"]
            key = "messages"
            pageKey = "nextPageToken"
        case .googlecalendar:
            endpoint = "https://www.googleapis.com/calendar/v3/calendars/primary/events"
            let iso = ISO8601DateFormatter()
            params = ["timeMin":iso.string(from: since),"timeMax":iso.string(from: until),"singleEvents":"true","fields":"items(id,start),nextPageToken","maxResults":"250"]
            key = "items"
            pageKey = "nextPageToken"
        default: throw DirectError.invalid
        }
        var ids = Set<String>(), seenPages = Set<String>()
        repeat {
            try Task.checkCancellation()
            guard try current(owner,account) == row,
                  let url = URL(string:endpoint + "?" + LabServiceRules.form(params)) else { throw DirectError.changed }
            let result = try await get(url,row:row)
            for item in result[key] as? [[String:Any]] ?? [] {
                if let id = item["id"] as? String { ids.insert(id) }
            }
            guard let page = result[pageKey] as? String, !page.isEmpty else { break }
            guard seenPages.insert(page).inserted, seenPages.count < 50 else { throw DirectError.rejected }
            params["pageToken"] = page
        } while true
        guard try current(owner,account) == row else { throw DirectError.changed }
        return ids
    }

    // Only the approved LabServiceAccess.perform path may request content.
    // Gmail has its own narrower message lookup after the profile check.
    static func verified(owner:UUID, id:UUID) async throws -> (LabServiceAccount,[String:Any]) {
        let row = try await refreshIdentity(owner:owner,id:id)
        if row.dynamic || row.service == .gmail { return (row,[:]) }
        guard let service = row.service, let url = URL(string:service.listing) else { throw DirectError.invalid }
        let data = try await get(url,row:row)
        guard try current(owner,id) == row else { throw DirectError.changed }
        return (row,data)
    }

    static func access(for record:AgentRecord, grant:LabServiceGrant?, restoring:LabReadCheckpoint? = nil) throws -> LabServiceAccess? {
        guard let grant else { return nil }
        if let restoring {
            guard try LabReadCheckpoint(record:record,grant:grant) == restoring,
                  !restoring.missing(record).isEmpty else { throw DirectError.changed }
        }
        guard grant.parts.allSatisfy({ !$0.used && $0.owner == record.owner }), record.context.isEmpty,
              record.photoInput == nil, record.hasSharedFile != true, record.revision == nil,
              record.receipts.isEmpty || restoring != nil else { throw DirectError.changed }
        let row = try current(grant.owner,grant.id)
        guard !row.dynamic || row.tools == grant.catalog else { throw DirectError.changed }
        let access = try LabServiceAccess(record:record,row:row,grant:grant)
        // Consume all constituents as a unit. Retaining a reference to a single
        // approval or an earlier pair never allows it to be reused in a new turn.
        for item in grant.parts { item.used = true }
        return access
    }
}

@MainActor final class LabMailSession {
    let owner: UUID
    let thread: UUID
    let account: UUID
    private var metadata = [String:[String:Any]]()
    private var since = ProcessInfo.processInfo.systemUptime
    private(set) var closed = false
    init(owner:UUID,thread:UUID,account:UUID) {
        self.owner = owner; self.thread = thread; self.account = account
    }
    func matches(_ bot:UUID,_ chat:UUID,_ id:UUID) -> Bool {
        !closed && bot == owner && thread == chat && id == account
    }
    func close() { closed = true; metadata.removeAll() }
    func cached(_ id:String) -> [String:Any]? {
        let now = ProcessInfo.processInfo.systemUptime
        if now - since >= 300 { metadata.removeAll(); since = now }
        return closed ? nil : metadata[id]
    }
    func remember(_ id:String,_ data:[String:Any]) {
        guard !closed else { return }
        if metadata.count >= 24 { metadata.removeAll() }
        metadata[id] = data
    }
}

@MainActor final class LabServiceGrant {
    var mailSession: LabMailSession?
    let owner: UUID
    let label: String
    let id: UUID
    let tool: LabMCPTool?
    let catalog: [LabMCPTool]
    let arguments: String
    fileprivate var used = false
    private let members:[LabServiceGrant]?
    var parts:[LabServiceGrant] { members ?? [self] }
    var count:Int { parts.count }
    var hasDynamicReads:Bool { parts.allSatisfy { $0.tool != nil } }
    private init(first:LabServiceGrant,parts:[LabServiceGrant]) {
        owner = first.owner
        id = first.id
        label = parts.map(\.label).joined(separator:" + ")
        tool = first.tool
        catalog = first.catalog
        arguments = first.arguments
        members = parts
    }

    func appending(_ next:LabServiceGrant) throws -> LabServiceGrant {
        let selected = parts + next.parts
        guard selected.count <= 3, hasDynamicReads, next.hasDynamicReads,
              selected.allSatisfy({ !$0.used && $0.owner == owner }) else {
            throw PhoneAgentError.invalid("Vælg op til tre særskilt godkendte værktøjer til samme bot. Mail og kontoadgang bruges alene.")
        }
        var known = Set<String>()
        for item in selected {
            let row = try LabServices.current(owner,item.id)
            guard row.dynamic, let action = item.tool, row.tools == item.catalog, row.tools.contains(action) else { throw DirectError.changed }
            let canonical = try action.canonical(item.arguments)
            guard known.insert(item.id.uuidString + "/" + action.name + "/" + canonical).inserted else {
                throw PhoneAgentError.invalid("Du har allerede godkendt dette opslag.")
            }
        }
        return LabServiceGrant(first:self,parts:selected)
    }
    init(owner:UUID, row:LabServiceAccount, tool:LabMCPTool? = nil, arguments:String = "{}") {
        self.members = nil
        self.owner = owner
        self.id = row.id
        self.label = row.display + (tool.map { " · " + $0.name } ?? "")
        self.tool = tool
        self.catalog = row.tools
        self.arguments = arguments
    }
}

