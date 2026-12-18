// Shared with FadedAI's PhoneDirectConnections and LabServiceRules.
// Native PKCE and read-only routes, isolated credentials for each lab bot.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(UIKit)
import UIKit
import CryptoKit
import AuthenticationServices
#endif

final class LabNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum DirectRead: String, Codable, CaseIterable, Identifiable {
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
        case .gmail: return "https://gmail.googleapis.com/gmail/v1/users/me/profile?fields=emailAddress"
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
            return "https://www.googleapis.com/drive/v3/files?pageSize=10&orderBy=modifiedTime%20desc&fields=files(name,modifiedTime,webViewLink)&" + LabServiceRules.form(["q":filter])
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

struct LabServiceToken: Codable, Equatable {
    let access: String
    let refresh: String?
    let expires: Date
}
#if canImport(UIKit)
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
                guard let scheme = redirect.scheme else {
                    finish(.failure(DirectError.invalid))
                    return
                }
                let session = ASWebAuthenticationSession(url: url, callback:.customScheme(scheme)) { [weak self] url, _ in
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
#endif

@MainActor enum LabServiceOAuth {
    static func request(_ url: URL, access: String = "", form: [String:String]? = nil) async throws -> [String:Any] {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if let form {
            req.httpMethod = "POST"
            req.httpBody = Data(LabServiceRules.form(form).utf8)
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        if !access.isEmpty { req.setValue("Bearer " + access, forHTTPHeaderField: "Authorization") }
        return try await LabServices.request(req)
    }
    static func token(_ service: DirectRead, fields: [String:String]) async throws -> LabServiceToken {
        let endpoint = service.microsoft ? "https://login.microsoftonline.com/common/oauth2/v2.0/token" : "https://oauth2.googleapis.com/token"
        let json = try await request(URL(string: endpoint)!, form: fields)
        guard let access = json["access_token"] as? String, LabServices.validKey(access),
              let ttl = json["expires_in"] as? Int, ttl > 60 else { throw DirectError.rejected }
        return .init(access: access, refresh: (json["refresh_token"] as? String) ?? fields["refresh_token"],
                     expires: Date().addingTimeInterval(TimeInterval(ttl - 60)))
    }

    static func identity(_ service: DirectRead, _ token: LabServiceToken) async throws -> (String,String) {
        guard LabServices.validKey(token.access) else { throw DirectError.expired }
        let url = service.microsoft ? "https://graph.microsoft.com/v1.0/me?$select=id,userPrincipalName" : "https://openidconnect.googleapis.com/v1/userinfo"
        let data = try await request(URL(string: url)!, access: token.access)
        guard let sub = data[service.microsoft ? "id" : "sub"] as? String, !sub.isEmpty,
              let name = data[service.microsoft ? "userPrincipalName" : "email"] as? String,
              (1...320).contains(name.utf8.count), !name.contains(where:\.isWhitespace),
              token.access.count < 8 || !name.contains(token.access) else { throw DirectError.rejected }
        return (sub,name)
    }

    // Login establishes identity only. Access to Outlook subjects, files,
    // calendar entries and other content is tested only on an approved task.
    static func account(_ service: DirectRead, client: String, token: LabServiceToken) async throws -> LabServiceAccount {
        let (sub, name) = try await identity(service, token)
        let row = LabServiceAccount(mode:.direct, service:service, label:name, token:token, client:client, subject:sub)
        if service == .gmail {
            guard try await LabServices.gmailAddress(row).lowercased() == name.lowercased() else {
                throw DirectError.changed
            }
        }
        try Task.checkCancellation()
        return row
    }


    #if canImport(UIKit)
    private static var signingIn = false
    static func nonce() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "") }
    static func signIn(_ service: DirectRead, client: String) async throws -> LabServiceAccount {
        guard !signingIn else { throw DirectError.busy }
        let ms = service.microsoft
        guard ms ? UUID(uuidString: client) != nil : client.range(of: #"^[0-9]+-[a-zA-Z0-9-]+\.apps\.googleusercontent\.com$"#, options: .regularExpression) != nil,
              let window = UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).first(where: {$0.activationState == .foregroundActive})?.keyWindow else { throw DirectError.invalid }
        let scheme = client.split(separator: ".").reversed().joined(separator: ".")
        let redirect = ms ? "fadedaitest://oauth/microsoft" : scheme + ":/oauthredirect"
        guard let callback = URL(string: redirect) else { throw DirectError.invalid }
        let verifier = nonce(), state = nonce()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let scopes = ms ? "offline_access User.Read " + service.scope : "openid email https://www.googleapis.com/auth/" + service.scope
        var fields = ["client_id":client,"response_type":"code","redirect_uri":redirect,"state":state,
                      "code_challenge":challenge,"code_challenge_method":"S256","scope":scopes,"prompt":"select_account"]
        if !ms { fields["access_type"] = "offline"; fields["prompt"] = "select_account consent" }
        let base = ms ? "https://login.microsoftonline.com/common/oauth2/v2.0/authorize" : "https://accounts.google.com/o/oauth2/v2/auth"
        guard let url = URL(string: base + "?" + LabServiceRules.form(fields)) else { throw DirectError.invalid }
        signingIn = true
        defer { signingIn = false }
        let browser = DirectLogin(window: window)
        let reply = try await browser.open(url, redirect: callback)
        try Task.checkCancellation()
        guard let code = LabServiceRules.callback(reply, redirect: callback, state: state) else { throw DirectError.rejected }
        let value = try await token(service, fields: ["client_id":client,"redirect_uri":redirect,"code":code,"code_verifier":verifier,"grant_type":"authorization_code"])
        return try await account(service,client:client,token:value)
    }
    #endif
}


enum LabServiceRules {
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

}
