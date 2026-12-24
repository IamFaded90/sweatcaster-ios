import Foundation
import Security
import SwiftUI

enum DirectCloudProvider: String, CaseIterable, Identifiable {
    case openAI, anthropic
    var id: Self { self }

    var title: String {
        switch self {
        case .openAI: "OpenAI"
        case .anthropic: "Claude"
        }
    }

    var keyPage: URL {
        switch self {
        case .openAI: URL(string: "https://platform.openai.com/api-keys")!
        case .anthropic: URL(string: "https://console.anthropic.com/settings/keys")!
        }
    }

    func modelTitle(_ id: String) -> String {
        guard id.contains("-") else { return id }
        let title = id.replacingOccurrences(of: "-", with: " ").capitalized
        return title.replacingOccurrences(of: "Gpt ", with: "GPT ")
    }

    fileprivate func supports(_ id: String) -> Bool {
        guard id.utf8.count <= 100 else { return false }
        let pattern: String
        switch self {
        case .openAI:
            pattern = #"^gpt-(?:4(?:o|\.1)|[56](?:\.[0-9]+)?)(?:-(?:mini|nano|luna|terra|sol|astra))?(?:-[0-9]{4}-[0-9]{2}-[0-9]{2})?$"#
        case .anthropic:
            pattern = #"^claude-(?:(?:haiku|sonnet|opus|fable)-[0-9][0-9-]*|[0-9][0-9-]*-(?:haiku|sonnet|opus)(?:-[0-9]+)?)$"#
        }
        return id.range(of: pattern, options: .regularExpression) != nil
    }

    func acceptsKey(_ key: String) -> Bool {
        guard (20...1024).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) }) else { return false }
        switch self {
        case .openAI: return key.hasPrefix("sk-") && !["sk-ant-", "sk-or-", "sk-admin-"].contains(where: key.hasPrefix)
        case .anthropic: return key.hasPrefix("sk-ant-") && !key.hasPrefix("sk-ant-admin")
        }
    }

    fileprivate func request(key: String, chat: [String: Any]? = nil) throws -> URLRequest {
        guard acceptsKey(key) else { throw DirectCloudError.message("Indtast en API-nøgle fra \(title).") }
        let url: URL
        switch self {
        case .openAI: url = URL(string: chat == nil ? "https://api.openai.com/v1/models" : "https://api.openai.com/v1/responses")!
        case .anthropic: url = URL(string: chat == nil ? "https://api.anthropic.com/v1/models?limit=1000" : "https://api.anthropic.com/v1/messages")!
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: chat == nil ? 20 : 180)
        switch self {
        case .openAI: request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        case .anthropic:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let chat {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: chat)
        }
        return request
    }

    fileprivate func catalog(_ json: [String: Any]) throws -> [String] {
        let ids = (json["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }.filter(supports)
        // Prefer live aliases over equivalent dated snapshots to keep the picker short.
        let available = Set(ids)
        let choices = available.filter { model in
            let alias = model.replacingOccurrences(of: #"-[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, with: "", options: .regularExpression)
            return alias == model || !available.contains(alias)
        }.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        guard !choices.isEmpty else { throw DirectCloudError.message("\(title) viser ingen understøttede chatmodeller for denne nøgle.") }
        return Array(choices.prefix(60))
    }

    fileprivate func chatBody(model: String, messages: [[String: String]]) throws -> [String: Any] {
        guard supports(model), messages.last?["role"] == "user", messages.allSatisfy({
            ["user", "assistant", "system"].contains($0["role"] ?? "") && !($0["content"] ?? "").isEmpty
        }) else { throw DirectCloudError.message("Beskeden eller modellen kunne ikke bruges til chat.") }
        let instructions = messages.filter { $0["role"] == "system" }.compactMap { $0["content"] }.joined(separator: "\n")
        let turns = messages.filter { $0["role"] != "system" }
        var body: [String: Any] = ["model": model]
        switch self {
        case .openAI:
            body["input"] = turns
            body["max_output_tokens"] = 4096
            body["store"] = false
            if !instructions.isEmpty { body["instructions"] = instructions }
        case .anthropic:
            body["messages"] = turns
            body["max_tokens"] = 4096
            if !instructions.isEmpty { body["system"] = instructions }
        }
        return body
    }

    fileprivate func parseReply(_ json: [String: Any], requested: String) throws -> DirectCloudReply {
        let paragraphs: [String]
        switch self {
        case .openAI:
            guard json["status"] as? String == "completed" else {
                throw DirectCloudError.message("OpenAI afsluttede ikke svaret. Prøv en kortere opgave.")
            }
            let messages = (json["output"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "message" && $0["role"] as? String == "assistant" }
            paragraphs = messages.flatMap { $0["content"] as? [[String: Any]] ?? [] }.compactMap {
                if $0["type"] as? String == "refusal" { return $0["refusal"] as? String }
                return $0["type"] as? String == "output_text" ? $0["text"] as? String : nil
            }
        case .anthropic:
            paragraphs = (json["content"] as? [[String: Any]] ?? []).compactMap {
                $0["type"] as? String == "text" ? $0["text"] as? String : nil
            }
        }
        let text = paragraphs.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw DirectCloudError.message("\(title) gav ingen læsbar svartekst.") }
        let used = json["model"] as? String
        return DirectCloudReply(text: text, modelID: used.flatMap { supports($0) ? $0 : nil } ?? requested)
    }
}

struct DirectCloudReply {
    let text: String
    let modelID: String
}

enum DirectCloudError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

struct DirectCloudCredential: Codable {
    let key: String
    let models: [String]
}

protocol DirectCloudCredentialStore {
    func load(_ provider: DirectCloudProvider) -> DirectCloudCredential?
    func save(_ credential: DirectCloudCredential, for provider: DirectCloudProvider) throws
    func remove(_ provider: DirectCloudProvider) throws
}

private struct PhoneDirectCloudStore: DirectCloudCredentialStore {
    private func query(_ provider: DirectCloudProvider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "FadedAI direct cloud chat",
         kSecAttrAccount as String: provider.rawValue]
    }

    func load(_ provider: DirectCloudProvider) -> DirectCloudCredential? {
        var request = query(provider)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(DirectCloudCredential.self, from: data)
    }

    func save(_ credential: DirectCloudCredential, for provider: DirectCloudProvider) throws {
        let data = try JSONEncoder().encode(credential)
        var item = query(provider)
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw APIError.storage }
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw APIError.storage }
    }

    func remove(_ provider: DirectCloudProvider) throws {
        let status = SecItemDelete(query(provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw APIError.storage }
    }
}

@MainActor final class DirectCloudAccounts: ObservableObject {
    static let shared = DirectCloudAccounts(store: PhoneDirectCloudStore(), send: DirectCloudAccounts.load)
    @Published private var catalogs: [DirectCloudProvider: [String]] = [:]
    private let store: any DirectCloudCredentialStore
    private let send: (URLRequest) async throws -> (Data, HTTPURLResponse)
    private func log(_ event: ConnectionLedger.Event, _ provider: DirectCloudProvider) {
        guard store is PhoneDirectCloudStore else { return }
        ConnectionLedger.shared.record(event, for: provider == .openAI ? .openAI : .anthropic)
    }
    private var edits: [DirectCloudProvider: UUID] = [:]

    init(store: any DirectCloudCredentialStore, send: @escaping (URLRequest) async throws -> (Data, HTTPURLResponse)) {
        self.store = store
        self.send = send
        reload()
    }

    func reload() {
        var found: [DirectCloudProvider: [String]] = [:]
        for provider in DirectCloudProvider.allCases {
            if let credential = store.load(provider), provider.acceptsKey(credential.key) {
                found[provider] = credential.models.filter(provider.supports)
            }
        }
        if catalogs != found { catalogs = found }
    }

    func models(for provider: DirectCloudProvider) -> [String] { catalogs[provider] ?? [] }
    func keySuffix(for provider: DirectCloudProvider) -> String? {
        store.load(provider).flatMap { PhoneConnection.visibleSuffix($0.key) }
    }

    func install(_ provider: DirectCloudProvider, key value: String) async throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let attempt = UUID()
        edits[provider] = attempt
        let request = try provider.request(key: key)
        let response = try await perform(request, provider: provider)
        let choices = try provider.catalog(response)
        try Task.checkCancellation()
        guard edits[provider] == attempt else { throw CancellationError() }
        let same = store.load(provider)?.key == key
        try store.save(DirectCloudCredential(key: key, models: choices), for: provider)
        catalogs[provider] = choices
        log(same ? .checked : .installed, provider)
    }

    func remove(_ provider: DirectCloudProvider) throws {
        edits[provider] = UUID()
        try store.remove(provider)
        catalogs[provider] = nil
        log(.forget, provider)
    }

    func refresh(_ provider: DirectCloudProvider) async throws {
        guard let credential = store.load(provider) else {
            throw DirectCloudError.message("Forbind tjenesten med din API-nøgle.")
        }
        try await install(provider, key: credential.key)
    }

    /// Fetch metadata without reinstalling the credential or changing model choices.
    func diagnose(_ provider: DirectCloudProvider) async throws -> Int {
        guard let credential = store.load(provider) else { throw APIError.input }
        let request = try provider.request(key: credential.key)
        let response = try await perform(request, provider: provider)
        try Task.checkCancellation()
        guard store.load(provider)?.key == credential.key else { throw CancellationError() }
        return try provider.catalog(response).count
    }

    func reply(provider: DirectCloudProvider, model: String, messages: [[String: String]]) async throws -> DirectCloudReply {
        guard let credential = store.load(provider), credential.models.contains(model) else {
            throw DirectCloudError.message("Vælg en tilsluttet model fra \(provider.title) under Cloud.")
        }
        let request = try provider.request(key: credential.key, chat: provider.chatBody(model: model, messages: messages))
        let response = try await perform(request, provider: provider)
        try Task.checkCancellation()
        let reply = try provider.parseReply(response, requested: model)
        if store.load(provider)?.key == credential.key { log(.used, provider) }
        return reply
    }

    private func perform(_ request: URLRequest, provider: DirectCloudProvider) async throws -> [String: Any] {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await send(request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw DirectCloudError.message("\(provider.title) svarede ikke i tide. Prøv igen om lidt.")
            case .notConnectedToInternet: throw DirectCloudError.message("Forbind iPhone til internettet for at bruge \(provider.title).")
            default: throw DirectCloudError.message("Forbindelsen til \(provider.title) blev afbrudt. Tjek internettet, og prøv igen.")
            }
        }
        guard response.url == request.url else { throw DirectCloudError.message("Cloudtjenestens adresse ændrede sig.") }
        switch response.statusCode {
        case 200: break
        case 401, 403: throw DirectCloudError.message("\(provider.title) afviste nøglen eller adgangen til modellen. Tjek API-nøgler.")
        case 402: throw DirectCloudError.message("Tjek saldo og fakturering hos \(provider.title).")
        case 429: throw DirectCloudError.message("Forbrugsgrænsen hos \(provider.title) er nået. Tjek saldoen, eller prøv igen senere.")
        case 404: throw DirectCloudError.message("Modellen er ikke længere tilgængelig. Opdatér modellisten under API-nøgler.")
        default: throw DirectCloudError.message("\(provider.title) kunne ikke gennemføre kaldet (HTTP \(response.statusCode)).")
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw DirectCloudError.message("Svaret fra \(provider.title) kunne ikke læses.")
        }
        return json
    }

    private static func load(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.input }
        guard http.statusCode == 200 else { return (Data(), http) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2_000_000 else { throw DirectCloudError.message("Svaret fra cloudtjenesten var for stort.") }
            data.append(byte)
        }
        return (data, http)
    }
}
