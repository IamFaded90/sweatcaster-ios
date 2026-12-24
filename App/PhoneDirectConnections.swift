import AuthenticationServices
import CryptoKit
import Foundation
import Security
import SwiftUI
import UIKit

// Each grant is limited to one service and verified against the signed-in identity.
struct PhoneDirectAccount: Identifiable, Codable, Hashable {
    let id: String
    let service: String
    let label: String
    let subject: String
    let client: String
    let endpoint: String?
    var checked: Date?
    var tools: [String]
}

enum DirectRead: String, CaseIterable, Identifiable {
    case gmail, googledrive, googlecalendar, googledocs, googlesheets, googleslides, googlecontacts, googletasks, googlechat
    case outlook, onedrive, microsoftcalendar
    var id: String { rawValue }
    var microsoft: Bool { [.outlook, .onedrive, .microsoftcalendar].contains(self) }
    var title: String {
        switch self {
        case .gmail: "Gmail"
        case .googledrive: "Google Drive"
        case .googlecalendar: "Google Kalender"
        case .googledocs: "Google Docs"
        case .googlesheets: "Google Sheets"
        case .googleslides: "Google Slides"
        case .googlecontacts: "Google Kontakter"
        case .googletasks: "Google Tasks"
        case .googlechat: "Google Chat"
        case .outlook: "Outlook"
        case .onedrive: "OneDrive"
        case .microsoftcalendar: "Microsoft Kalender"
        }
    }
    var scope: String {
        switch self {
        case .gmail: "gmail.readonly"
        case .googledrive, .googledocs, .googlesheets, .googleslides: "drive.metadata.readonly"
        case .googlecalendar: "calendar.events.readonly"
        case .googlecontacts: "contacts.readonly"
        case .googletasks: "tasks.readonly"
        case .googlechat: "chat.spaces.readonly"
        case .outlook: "Mail.ReadBasic"
        case .onedrive: "Files.Read"
        case .microsoftcalendar: "Calendars.ReadBasic"
        }
    }
    var purpose: String {
        switch self {
        case .gmail: "Læs og søg i mail efter særskilt tilladelse i chat. Ingen afsendelse."
        case .googlecalendar, .microsoftcalendar: "Tidspunkter og titler i kalenderen"
        case .googledrive, .googledocs, .googlesheets, .googleslides: "Filnavne og links fra Drive. Google giver adgang til metadata for alle dine filer."
        case .googlecontacts: "Navne og mailadresser på dine kontakter"
        case .googletasks: "Opgaver i standardlisten"
        case .googlechat: "Navne på dine chatrum"
        case .outlook: "Emner, afsendere og tidspunkter i indbakken"
        case .onedrive: "Filer i rodmappen"
        }
    }
    var listing: String {
        let graph = "https://graph.microsoft.com/v1.0/me/"
        switch self {
        case .gmail: return "https://gmail.googleapis.com/gmail/v1/users/me/profile"
        case .googlecalendar:
            let start = ISO8601DateFormatter().string(from: Date())
            return "https://www.googleapis.com/calendar/v3/calendars/primary/events?maxResults=10&singleEvents=true&orderBy=startTime&timeMin=\(start)&fields=items(summary,start,end,htmlLink)"
        case .googlecontacts: return "https://people.googleapis.com/v1/people/me/connections?personFields=names,emailAddresses&pageSize=10"
        case .googlechat: return "https://chat.googleapis.com/v1/spaces?pageSize=10&fields=spaces(name,displayName)"
        case .googletasks: return "https://tasks.googleapis.com/tasks/v1/lists/@default/tasks?maxResults=10&showCompleted=false&fields=items(title,due,status)"
        case .outlook: return graph + "mailFolders/inbox/messages?$top=10&$select=subject,from,receivedDateTime,isRead&$orderby=receivedDateTime%20desc"
        case .onedrive: return graph + "drive/root/children?$top=10&$select=name,webUrl,lastModifiedDateTime"
        case .microsoftcalendar: return graph + "events?$top=10&$select=subject,start,end"
        default:
            let mime = [Self.googledocs:"document", .googlesheets:"spreadsheet", .googleslides:"presentation"][self]
            let filter = "trashed = false" + (mime.map { " and mimeType = 'application/vnd.google-apps.\($0)'" } ?? "")
            return "https://www.googleapis.com/drive/v3/files?pageSize=10&orderBy=modifiedTime%20desc&fields=files(name,modifiedTime,webViewLink)&" + PhoneConnectionRules.form(["q":filter])
        }
    }
}

enum DirectError: LocalizedError {
    case invalid, expired, changed, rejected, large, busy, offline, storage, notReady
    var errorDescription: String? {
        switch self {
        case .invalid: "Tjek klient-id, serveradresse og returadresse."
        case .expired: "Forbindelsen er udløbet. Log ind igen."
        case .changed: "Kontoen er ændret eller fjernet. Vælg den igen."
        case .rejected: "Tjenesten afviste kaldet. Kontrollér læseadgang, API og kvote."
        case .large: "Svaret er for stort. Vælg en mindre forespørgsel."
        case .busy: "Et login er allerede i gang."
        case .offline: "Tjenesten svarede ikke. Tjek netværket, og prøv igen."
        case .storage: "iPhone kunne ikke opdatere nøgleringen."
        case .notReady: "Ingen bekræftet forbindelse til denne tjeneste."
        }
    }
}

private struct PhoneDirectToken: Codable {
    let access: String
    let refresh: String?
    let expires: Date

    private static func query(_ id: String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"FadedAI.Direct.v1", kSecAttrAccount as String:id]
    }
    func save(_ id: String) throws {
        var request = Self.query(id)
        let fields = [kSecValueData as String:try JSONEncoder().encode(self)]
        let status = SecItemUpdate(request as CFDictionary, fields as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw DirectError.storage }
        request[kSecValueData as String] = fields[kSecValueData as String]
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw DirectError.storage }
    }
    static func get(_ id: String) throws -> Self {
        var q = query(id)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { throw DirectError.expired }
        return try JSONDecoder().decode(Self.self, from: d)
    }
    static func remove(_ id: String) throws {
        let code = SecItemDelete(query(id) as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else { throw DirectError.storage }
    }
}

@MainActor private final class DirectLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: UIWindow
    private var browser: ASWebAuthenticationSession?
    private var waiting: CheckedContinuation<URL, Error>?
    init(window: UIWindow) { self.window = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }
    func open(_ url: URL, redirect: URL) async throws -> URL {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                waiting = continuation
                let session = ASWebAuthenticationSession(url: url, callbackURLScheme: redirect.scheme) { [weak self] url, _ in
                    Task { @MainActor in
                        if let url { self?.finish(.success(url)) }
                        else { self?.finish(.failure(CancellationError())) }
                    }
                }
                browser = session
                session.presentationContextProvider = self
                if !session.start() { finish(.failure(DirectError.invalid)) }
            }
        } onCancel: { Task { @MainActor in
            self.browser?.cancel()
            self.finish(.failure(CancellationError()))
        } }
    }
    private func finish(_ result: Result<URL, Error>) {
        let current = waiting
        waiting = nil
        browser = nil
        current?.resume(with: result)
    }
}

@MainActor final class PhoneDirectStore: ObservableObject {
    static let shared = PhoneDirectStore()
    private let storage = "fadedai.direct.v1"
    @Published private(set) var accounts: [PhoneDirectAccount] = []
    private var signingIn = false
    private var pendingRefresh = [String:Task<PhoneDirectToken,Error>]()
    var gmailAccounts: [PhoneDirectAccount] { accounts.filter { $0.service == "gmail" } }
    func checkedAt(_ id: String) -> Date? { accounts.filter { $0.service == id }.compactMap(\.checked).max() }

    // No requests to user-supplied servers, profile reads or token rotations.
    func localDiagnostics(now: Date) -> [PhoneDiagnostic] {
        var counts: [String: Int] = [:]
        return accounts.map { row in
            counts[row.service, default: 0] += 1
            let name = DirectRead(rawValue: row.service)?.title ?? "MCP-server"
            let title = name + " · " + String(counts[row.service, default: 0])
            let token = try? PhoneDirectToken.get(row.id)
            let server = row.service == "mcp"
            let valid = server ? PhoneConnectionRules.server(row.endpoint ?? "") != nil
                : DirectRead(rawValue: row.service) != nil && token?.access.isEmpty == false
            return .login(title, service: row.service, exists: token != nil && valid,
                          expired: !server && (token?.expires ?? .distantPast) <= now,
                          renewable: token?.refresh?.isEmpty == false)
        }
    }
    private init() {
        if let data = UserDefaults.standard.data(forKey: storage), let rows = try? JSONDecoder().decode([PhoneDirectAccount].self, from: data) { accounts = rows }
    }
    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: storage)
    }
    func remove(_ id: String) throws {
        guard let row = accounts.first(where: { $0.id == id }) else { return }
        try PhoneDirectToken.remove(id)
        pendingRefresh.removeValue(forKey: id)?.cancel()
        accounts.removeAll { $0.id == id }
        persist()
        if row.service == "gmail" { PhoneServiceAccess.revokeMailbox(id) }
        AgentConnectionAccess.shared.clearDirect(id)
    }
    private func current(_ row: PhoneDirectAccount) throws {
        try Task.checkCancellation()
        guard accounts.contains(where: { $0.id == row.id && $0.subject == row.subject && $0.client == row.client && $0.endpoint == row.endpoint }) else { throw DirectError.changed }
    }

    private func request(_ url: URL, access: String = "", form: [String:String]? = nil) async throws -> [String:Any] {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if let form {
            req.httpMethod = "POST"
            req.httpBody = Data(PhoneConnectionRules.form(form).utf8)
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        if !access.isEmpty { req.setValue("Bearer " + access, forHTTPHeaderField: "Authorization") }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw DirectError.offline }
        if http.statusCode == 401 || (form != nil && http.statusCode == 400) { throw DirectError.expired }
        guard http.statusCode == 200 else { throw DirectError.rejected }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 4_000_000 else { throw DirectError.large }
            data.append(byte)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String:Any], json["error"] == nil else { throw DirectError.rejected }
        return json
    }

    private func token(_ service: DirectRead, fields: [String:String]) async throws -> PhoneDirectToken {
        let endpoint = service.microsoft ? "https://login.microsoftonline.com/common/oauth2/v2.0/token" : "https://oauth2.googleapis.com/token"
        let json = try await request(URL(string: endpoint)!, form: fields)
        guard let access = json["access_token"] as? String, !access.isEmpty, let ttl = json["expires_in"] as? Int, ttl > 60 else { throw DirectError.rejected }
        return .init(access: access, refresh: (json["refresh_token"] as? String) ?? fields["refresh_token"],
                     expires: Date().addingTimeInterval(TimeInterval(ttl - 60)))
    }

    private func credential(_ row: PhoneDirectAccount) async throws -> PhoneDirectToken {
        try current(row)
        let saved = try PhoneDirectToken.get(row.id)
        if saved.expires > Date() { return saved }
        guard let service = DirectRead(rawValue: row.service), let refresh = saved.refresh else { throw DirectError.expired }
        if let pending = pendingRefresh[row.id] { return try await pending.value }
        let job = Task {
            let value = try await token(service, fields: ["client_id":row.client, "grant_type":"refresh_token", "refresh_token":refresh])
            try current(row)
            try value.save(row.id)
            return value
        }
        pendingRefresh[row.id] = job
        defer { pendingRefresh.removeValue(forKey: row.id) }
        return try await job.value
    }

    private func identity(_ service: DirectRead, _ token: PhoneDirectToken) async throws -> (String,String) {
        let url = service.microsoft ? "https://graph.microsoft.com/v1.0/me?$select=id,userPrincipalName" : "https://openidconnect.googleapis.com/v1/userinfo"
        let data = try await request(URL(string: url)!, access: token.access)
        guard let sub = data[service.microsoft ? "id" : "sub"] as? String, !sub.isEmpty,
              let name = data[service.microsoft ? "userPrincipalName" : "email"] as? String, !name.isEmpty else { throw DirectError.rejected }
        return (sub,name)
    }

    private func nonce() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "") }
    func signIn(_ service: DirectRead, client: String) async throws {
        guard !signingIn else { throw DirectError.busy }
        let ms = service.microsoft
        guard ms ? UUID(uuidString: client) != nil : client.range(of: #"^[0-9]+-[a-zA-Z0-9-]+\.apps\.googleusercontent\.com$"#, options: .regularExpression) != nil,
              let window = UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).first(where: {$0.activationState == .foregroundActive})?.keyWindow else { throw DirectError.invalid }
        let scheme = client.split(separator: ".").reversed().joined(separator: ".")
        let redirect = ms ? "fadedai://oauth/microsoft" : scheme + ":/oauthredirect"
        guard let callback = URL(string: redirect) else { throw DirectError.invalid }
        let verifier = nonce(), state = nonce()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let scopes = ms ? "offline_access User.Read " + service.scope : "openid email https://www.googleapis.com/auth/" + service.scope
        var fields = ["client_id":client,"response_type":"code","redirect_uri":redirect,"state":state,
                      "code_challenge":challenge,"code_challenge_method":"S256","scope":scopes,"prompt":"select_account"]
        if !ms { fields["access_type"] = "offline"; fields["prompt"] = "select_account consent" }
        let base = ms ? "https://login.microsoftonline.com/common/oauth2/v2.0/authorize" : "https://accounts.google.com/o/oauth2/v2/auth"
        guard let url = URL(string: base + "?" + PhoneConnectionRules.form(fields)) else { throw DirectError.invalid }
        signingIn = true
        defer { signingIn = false }
        let browser = DirectLogin(window: window)
        let reply = try await browser.open(url, redirect: callback)
        try Task.checkCancellation()
        guard let code = PhoneConnectionRules.callback(reply, redirect: callback, state: state) else { throw DirectError.rejected }
        let value = try await token(service, fields: ["client_id":client,"redirect_uri":redirect,"code":code,"code_verifier":verifier,"grant_type":"authorization_code"])
        let (sub, name) = try await identity(service, value)
        let row = PhoneDirectAccount(id: (ms ? "ms-" : "google-") + UUID().uuidString,
            service: service.rawValue, label: name, subject: sub, client: client, endpoint: nil, checked: Date(), tools: [])
        let test = try await request(URL(string: service.listing)!, access: value.access)
        if service == .gmail { try checkAddress(test, row) }
        try Task.checkCancellation()
        try install(row, value)
    }
    private func install(_ row: PhoneDirectAccount, _ value: PhoneDirectToken) throws {
        try value.save(row.id)
        if let prior = accounts.first(where: { $0.service == row.service && $0.subject == row.subject }) {
            do { try remove(prior.id) } catch { try? PhoneDirectToken.remove(row.id); throw error }
        }
        accounts.append(row)
        persist()
    }
    private func checkAddress(_ profile: [String:Any], _ row: PhoneDirectAccount) throws {
        guard let address = profile["emailAddress"] as? String, address.lowercased() == row.label.lowercased() else { throw DirectError.changed }
    }
    func verifyGmail(_ id: String) async throws {
        guard let account = gmailAccounts.first(where: { $0.id == id }) else { throw DirectError.changed }
        _ = try await read(account)
    }

    func read(_ row: PhoneDirectAccount) async throws -> String {
        do {
            let key = try await credential(row)
            try current(row)
            if let endpoint = row.endpoint {
                let tools = try await DirectServer.catalog(endpoint, secret: key.access)
                try current(row)
                guard let i = accounts.firstIndex(where: { $0.id == row.id }) else { throw DirectError.changed }
                accounts[i].tools = tools
                accounts[i].checked = Date()
                persist()
                return tools.joined(separator: "\n")
            }
            guard let service = DirectRead(rawValue: row.service) else { throw DirectError.invalid }
            let (subject, _) = try await identity(service, key)
            guard subject == row.subject else { throw DirectError.changed }
            try current(row)
            let data = try await request(URL(string: service.listing)!, access: key.access)
            try current(row)
            if service == .gmail { try checkAddress(data, row) }
            guard let index = accounts.firstIndex(where: { $0.id == row.id }) else { throw DirectError.changed }
            accounts[index].checked = Date()
            persist()
            if service == .gmail { return "Bekræftet · " + row.label }
            let raw = try JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys])
            return String(String(decoding: raw, as: UTF8.self).prefix(7000))
        } catch {
            if !Task.isCancelled, let index = accounts.firstIndex(where: { $0.id == row.id }) {
                accounts[index].checked = nil; persist()
            }
            throw error
        }
    }

    func gmail(_ id: String, path: String, params: [String:String]) async throws -> [String:Any] {
        guard let row = gmailAccounts.first(where: { $0.id == id }),
              path.range(of: #"^(messages|(?:messages|threads)/[a-zA-Z0-9_-]+)$"#, options:.regularExpression) != nil,
              let url = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/" + path + "?" + PhoneConnectionRules.form(params))
        else { throw DirectError.changed }
        let key = try await credential(row)
        try current(row)
        try AgentPhoneMailClient.beforeRead?()
        let data = try await request(url, access: key.access)
        try current(row)
        try AgentPhoneMailClient.beforeRead?()
        return data
    }

    func addServer(_ input: String, secret: String) async throws {
        guard let url = PhoneConnectionRules.server(input), let host = url.host, secret.count <= 6000,
              secret.allSatisfy({ $0.isASCII && !$0.isWhitespace && !$0.isNewline }) else { throw DirectError.invalid }
        let tools = try await DirectServer.catalog(input, secret: secret)
        try Task.checkCancellation()
        let row = PhoneDirectAccount(id: "mcp-" + UUID().uuidString, service: "mcp", label: host, subject: input, client: "", endpoint: input, checked: Date(), tools: tools)
        try install(row, .init(access: secret, refresh: nil, expires: .distantFuture))
    }

    func invoke(_ row: PhoneDirectAccount, name: String, arguments: String) async throws -> String {
        try current(row)
        guard let endpoint = row.endpoint, row.tools.contains(name) else { throw DirectError.changed }
        let token = try PhoneDirectToken.get(row.id)
        let result = try await DirectServer.call(endpoint, secret: token.access, name: name, arguments: arguments) {
            try self.current(row)
        }
        try current(row)
        return result
    }
}
