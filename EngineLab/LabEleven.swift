import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif
#if canImport(UIKit)
import AVFoundation
#endif

enum LabElevenFailure: LocalizedError, Equatable {
    case key, storage, denied, changed, unavailable, network, invalid, quota, audio, size, sensitive, original
    var errorDescription: String? {
        switch self {
        case .key: "Kontrollér ElevenLabs-nøglen og dens læseadgang til stemmer."
        case .storage: "iPhone kunne ikke åbne nøgleringen."
        case .denied: "Kontrollér nøglens tilladelser til den valgte handling hos ElevenLabs."
        case .changed: "Nøglen er ændret eller fjernet. Hent listen og vælg stemmen igen."
        case .unavailable: "Elementet er ikke længere tilgængeligt hos ElevenLabs."
        case .network: "Ingen kontakt til ElevenLabs. Kontrollér forbindelsen på iPhone."
        case .invalid: "Svaret fra ElevenLabs kunne ikke kontrolleres."
        case .quota: "Kontrollér kreditter og forbrugsgrænse hos ElevenLabs."
        case .audio: "Lydfilen er beskadiget eller har et format, der ikke understøttes."
        case .size: "Vælg en tekst på højst 1.000 tegn eller et lydklip på højst 20 MB."
        case .sensitive: "Teksten kan indeholde en nøgle. Vælg lokal oplæsning på iPhone."
        case .original: "Kun egne originale optagelser med tilladelse kan bruges til en lokal profil."
        }
    }
}

// Same bot and installation boundaries as LabCloudKeys. A credential revision is
// part of the selected voice ID. Replacing the key invalidates previous choices.
@MainActor private enum LabElevenVault {
    struct Credential: Codable {
        let revision: UUID
        let secret: String
    }

    #if canImport(Security) && !LAB_ELEVEN_CHECKS
    private static let installation: String = {
        let name = "LabEleven.installation"
        if let saved = UserDefaults.standard.string(forKey: name) { return saved }
        let value = UUID().uuidString
        UserDefaults.standard.set(value, forKey: name)
        return value
    }()
    #else
    private static var testKeys: [UUID: Credential] = [:]
    #endif

    @discardableResult
    static func access(_ owner: UUID, set: Credential? = nil, remove: Bool = false) throws -> Credential? {
        #if canImport(Security) && !LAB_ELEVEN_CHECKS
        let query = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: owner.uuidString,
                     kSecAttrService as String: "FadedAI.Test.ElevenLabs.v1." + installation] as [String: Any]
        if remove {
            let code = SecItemDelete(query as CFDictionary)
            guard code == errSecSuccess || code == errSecItemNotFound else { throw LabElevenFailure.storage }
        } else if let set {
            let values = [kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                          kSecValueData as String: try JSONEncoder().encode(set)] as [String: Any]
            let code = SecItemUpdate(query as CFDictionary, values as CFDictionary)
            if code == errSecItemNotFound {
                let item = query.merging(values) { _, value in value }
                guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw LabElevenFailure.storage }
            } else if code != errSecSuccess { throw LabElevenFailure.storage }
        } else {
            var read = query
            read[kSecReturnData as String] = true
            var item: CFTypeRef?
            let code = SecItemCopyMatching(read as CFDictionary, &item)
            if code == errSecItemNotFound { return nil }
            guard code == errSecSuccess, let bytes = item as? Data,
                  let key = try? JSONDecoder().decode(Credential.self, from: bytes) else { throw LabElevenFailure.storage }
            return key
        }
        return nil
        #else
        if remove { testKeys.removeValue(forKey: owner) }
        if let set { testKeys[owner] = set }
        return testKeys[owner]
        #endif
    }
}

private final class LabElevenNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor enum LabEleven {
    struct Voice: Identifiable {
        let id: String
        let name: String
        let category: String
        fileprivate let preview: URL?
        var hasPreview: Bool { preview != nil }
        var mayHaveOriginals: Bool { category == "cloned" || category == "professional" }
    }
    struct Sample: Identifiable {
        fileprivate let voice: String
        let id: String
        let name: String
    }
    struct History: Identifiable {
        let id: String
        let name: String
        let date: Date
    }
    struct Page<Item> {
        let items: [Item]
        let next: Cursor?
    }
    struct Cursor {
        fileprivate let revision: UUID
        fileprivate let token: String
    }

    // Narrow decoders deliberately exclude history transcripts and extraneous account metadata.
    private struct RemoteVoice: Decodable {
        let voice_id: String
        let name, category, preview_url: String?
        let is_owner: Bool?
        let samples: [RemoteSample]?
    }
    private struct RemoteSample: Decodable {
        let sample_id, file_name: String?
        let size_bytes: Int?
    }
    private struct VoiceList: Decodable {
        let voices: [RemoteVoice]
        let has_more: Bool
        let next_page_token: String?
    }
    private struct HistoryList: Decodable {
        struct Item: Decodable { let history_item_id: String; let voice_name: String?; let date_unix: Int }
        let history: [Item]
        let has_more: Bool
        let last_history_item_id: String?
    }
    struct Reply {
        let status: Int
        let url: URL?
        let mime: String
        let data: Data
    }

    #if !canImport(Security) || LAB_ELEVEN_CHECKS
    static var mock: (@MainActor (URLRequest) async throws -> Reply)?
    #endif

    private typealias Key = LabElevenVault.Credential
    private static var edits: [UUID: UUID] = [:]
    private static let host = "api.elevenlabs.io"

    static func connected(owner: UUID) -> Bool { (try? LabElevenVault.access(owner)) != nil }
    static func validate(owner: UUID, id: String) throws { _ = try split(owner, id) }

    static func purge(owner: UUID) throws {
        edits.removeValue(forKey: owner)
        try LabElevenVault.access(owner, remove: true)
    }

    private static func key(_ owner: UUID, revision: UUID? = nil) throws -> Key {
        guard let current = try LabElevenVault.access(owner),
              revision == nil || revision == current.revision else { throw LabElevenFailure.changed }
        return current
    }

    private static func safeID(_ value: String) -> Bool {
        (1...128).contains(value.utf8.count)
            && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0)
                  || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }

    private static func split(_ owner: UUID, _ id: String) throws -> (Key, String) {
        let parts = id.components(separatedBy: ".")
        guard parts.count == 2, let revision = UUID(uuidString: parts[0]), safeID(parts[1]) else {
            throw LabElevenFailure.invalid
        }
        return (try key(owner, revision: revision), parts[1])
    }

    private static func label(_ name: String?, fallback: String, key: Key) -> String {
        let value = (name ?? "").components(separatedBy: .controlCharacters)
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value.contains(key.secret) ? fallback : String(value.prefix(60))
    }

    private static func next(_ more: Bool, _ token: String?, _ current: Cursor?, _ credential: Key) throws -> Cursor? {
        guard more else { return nil }
        guard let token, (1...1024).contains(token.utf8.count), token != current?.token,
              token.utf8.allSatisfy({ (33...126).contains($0) }), !token.contains(credential.secret)
        else { throw LabElevenFailure.invalid }
        return Cursor(revision: credential.revision, token: token)
    }

    // No HTTP requests on view appearance. A new key only replaces the previous
    // one after the user requested and received a valid personal voice catalog.
    static func voices(owner: UUID, newKey: String? = nil, after: Cursor? = nil) async throws -> Page<Voice> {
        let chosen: Key
        if let newKey {
            let raw = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard after == nil, (16...512).contains(raw.utf8.count),
                  raw.utf8.allSatisfy({ (33...126).contains($0) }) else { throw LabElevenFailure.key }
            chosen = Key(revision: UUID(), secret: raw)
            edits[owner] = chosen.revision
        } else {
            chosen = try key(owner, revision: after?.revision)
        }
        defer { if edits[owner] == chosen.revision { edits.removeValue(forKey: owner) } }
        var query = ["voice_type":"personal", "page_size":"30", "include_total_count":"false"]
        query["next_page_token"] = after?.token
        let result: VoiceList = try await json("/v2/voices", query, chosen)
        var seen = Set<String>()
        let items: [Voice] = result.voices.compactMap { row in
            guard safeID(row.voice_id), !row.voice_id.contains(chosen.secret),
                  seen.insert(row.voice_id).inserted else { return nil }
            return Voice(id: chosen.revision.uuidString + "." + row.voice_id,
                         name: label(row.name, fallback: "Min stemme", key: chosen),
                         category: row.category ?? "", preview: previewURL(row.preview_url, key: chosen))
        }
        guard result.voices.isEmpty || !items.isEmpty else { throw LabElevenFailure.invalid }
        let page = Page(items: items, next: try next(result.has_more, result.next_page_token, after, chosen))
        try Task.checkCancellation()
        if newKey != nil {
            guard edits[owner] == chosen.revision else { throw LabElevenFailure.changed }
            try LabElevenVault.access(owner, set: chosen)
        } else {
            _ = try key(owner, revision: chosen.revision)
        }
        return page
    }

    static func history(owner: UUID, after: Cursor? = nil) async throws -> Page<History> {
        let chosen = try key(owner, revision: after?.revision)
        var query = ["source":"TTS", "page_size":"20"]
        query["start_after_history_item_id"] = after?.token
        let result: HistoryList = try await json("/v1/history", query, chosen)
        _ = try key(owner, revision: chosen.revision)
        var seen = Set<String>()
        let items: [History] = result.history.compactMap { item in
            guard safeID(item.history_item_id), !item.history_item_id.contains(chosen.secret),
                  seen.insert(item.history_item_id).inserted else { return nil }
            return History(id: chosen.revision.uuidString + "." + item.history_item_id,
                           name: label(item.voice_name, fallback: "Oplæsning", key: chosen),
                           date: Date(timeIntervalSince1970: TimeInterval(item.date_unix)))
        }
        return Page(items: items, next: try next(result.has_more, result.last_history_item_id, after, chosen))
    }

    static func samples(owner: UUID, voice: Voice) async throws -> [Sample] {
        guard voice.mayHaveOriginals else { throw LabElevenFailure.original }
        let (chosen, raw) = try split(owner, voice.id)
        let details: RemoteVoice = try await json("/v1/voices/" + raw, [:], chosen)
        _ = try key(owner, revision: chosen.revision)
        guard details.is_owner == true, details.voice_id == raw, details.category == voice.category
        else { throw LabElevenFailure.original }
        var seen = Set<String>()
        return (details.samples ?? []).compactMap { item in
            guard let id = item.sample_id, safeID(id), !id.contains(chosen.secret),
                  seen.insert(id).inserted, (1...20_000_000).contains(item.size_bytes ?? 1) else { return nil }
            return Sample(voice: voice.id, id: id, name: label(item.file_name, fallback: "Optagelse", key: chosen))
        }
    }

    static func original(owner: UUID, sample: Sample, authorized: Bool) async throws -> (data: Data, ext: String) {
        guard authorized, safeID(sample.id) else { throw LabElevenFailure.original }
        let (chosen, voice) = try split(owner, sample.voice)
        let request = try request("/v1/voices/" + voice + "/samples/" + sample.id + "/audio", [:], chosen)
        let data = try await fetch(request, audio: true)
        _ = try key(owner, revision: chosen.revision)
        return (data, try format(data))
    }

    static func download(owner: UUID, item: History) async throws -> Data {
        let (chosen, raw) = try split(owner, item.id)
        let request = try request("/v1/history/" + raw + "/audio", [:], chosen)
        return try await mp3(request, owner, chosen)
    }

    // Called only after the parent presents the exact text and paid provider.
    // One approved request, no silent retry or fallback to another voice.
    static func audio(owner: UUID, id: String, text: String) async throws -> Data {
        let (chosen, raw) = try split(owner, id)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.count <= 1000, text.utf8.count <= 8_000 else { throw LabElevenFailure.size }
        guard !text.contains(chosen.secret),
              text.range(of: #"(?i)(?:\bbearer\s+\S+|(?:api[-_ ]?key|xi-api-key|authorization)\s*[:=]\s*\S+|\b(?:sk[-_]|nvapi-|ghp_)[\w-]{15,})"#,
                         options: .regularExpression) == nil else { throw LabElevenFailure.sensitive }
        var call = try request("/v1/text-to-speech/" + raw, ["output_format":"mp3_44100_128"], chosen)
        call.httpMethod = "POST"
        call.setValue("application/json", forHTTPHeaderField: "Content-Type")
        call.httpBody = try JSONSerialization.data(withJSONObject: ["model_id":"eleven_multilingual_v2", "text":text])
        return try await mp3(call, owner, chosen)
    }

    private static func previewURL(_ raw: String?, key: Key) -> URL? {
        // The public preview asset may use a different ID than the user's voice.
        guard let raw, raw.utf8.count <= 1024, !raw.contains(key.secret),
              let url = URL(string: raw), url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              url.host == "storage.googleapis.com", url.path.hasPrefix("/eleven-public-prod/"),
              url.path.contains("/voices/"), url.pathExtension.lowercased() == "mp3",
              !raw.contains("%"), !raw.contains(".."), !raw.contains("\\") else { return nil }
        return url
    }

    static func preview(owner: UUID, voice: Voice) async throws -> Data {
        let (chosen, _) = try split(owner, voice.id)
        guard let url = voice.preview else { throw LabElevenFailure.unavailable }
        // The published preview is a separate origin. Never forward the API key.
        return try await mp3(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30),
                             owner, chosen)
    }

    private static func mp3(_ request: URLRequest, _ owner: UUID, _ chosen: Key) async throws -> Data {
        let data = try await fetch(request, audio: true)
        _ = try key(owner, revision: chosen.revision)
        guard try format(data) == "mp3" else { throw LabElevenFailure.audio }
        return data
    }

    private static func format(_ data: Data) throws -> String {
        guard data.count >= 12 else { throw LabElevenFailure.audio }
        #if canImport(UIKit) && !LAB_ELEVEN_CHECKS
        guard let player = try? AVAudioPlayer(data: data), player.duration.isFinite, player.duration > 0 else {
            throw LabElevenFailure.audio
        }
        #endif
        if data.starts(with: "RIFF".utf8), data.dropFirst(8).starts(with: "WAVE".utf8) { return "wav" }
        if data.starts(with: "fLaC".utf8) { return "flac" }
        if data.starts(with: "FORM".utf8) { return "aiff" }
        if data.starts(with: "caff".utf8) { return "caf" }
        if data.dropFirst(4).starts(with: "ftyp".utf8) { return "m4a" }
        let bytes = Array(data.prefix(2))
        if bytes[0] == 255, bytes[1] & 0xF6 == 0xF0 { return "aac" }
        if data.starts(with: "ID3".utf8) || (bytes[0] == 255 && bytes[1] & 0xE6 == 0xE2) { return "mp3" }
        throw LabElevenFailure.audio
    }

    private static func request(_ path: String, _ query: [String:String], _ key: Key) throws -> URLRequest {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = path
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url, url.host == host, !url.absoluteString.contains(key.secret)
        else { throw LabElevenFailure.invalid }
        var call = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        call.setValue(key.secret, forHTTPHeaderField: "xi-api-key")
        return call
    }

    private static func json<T: Decodable>(_ path: String, _ query: [String:String], _ key: Key) async throws -> T {
        let data = try await fetch(request(path, query, key), audio: false)
        guard data.range(of: Data(key.secret.utf8)) == nil,
              let result = try? JSONDecoder().decode(T.self, from: data) else { throw LabElevenFailure.invalid }
        return result
    }

    private static func fetch(_ request: URLRequest, audio: Bool) async throws -> Data {
        let maxBytes = audio ? 20_000_000 : 3_000_000
        do {
            try Task.checkCancellation()
            let reply: Reply
            #if !canImport(Security) || LAB_ELEVEN_CHECKS
            guard let mock else { throw LabElevenFailure.network }
            reply = try await mock(request)
            #else
            reply = try await transfer(request, maxBytes: maxBytes)
            #endif
            try Task.checkCancellation()
            guard reply.url == request.url else { throw LabElevenFailure.invalid }
            switch reply.status {
            case 200: break
            case 401: throw LabElevenFailure.key
            case 403: throw LabElevenFailure.denied
            case 402, 429: throw LabElevenFailure.quota
            case 404: throw LabElevenFailure.unavailable
            default: throw LabElevenFailure.invalid
            }
            guard reply.data.count <= maxBytes else { throw LabElevenFailure.size }
            guard audio ? (reply.mime.hasPrefix("audio/") || reply.mime == "application/octet-stream")
                        : reply.mime == "application/json" else { throw LabElevenFailure.invalid }
            return reply.data
        } catch let problem as LabElevenFailure { throw problem }
        catch {
            try Task.checkCancellation()
            throw LabElevenFailure.network
        }
    }

    #if canImport(Security) && !LAB_ELEVEN_CHECKS
    // Adapted from LabCloudAPI, with a larger bounded audio payload and no cookies.
    private nonisolated static func transfer(_ request: URLRequest, maxBytes: Int) async throws -> Reply {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 90
        let session = URLSession(configuration: config, delegate: LabElevenNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw LabElevenFailure.invalid }
        guard response.expectedContentLength <= maxBytes else { throw LabElevenFailure.size }
        var data = Data()
        if http.statusCode == 200 {
            for try await byte in bytes {
                if data.count.isMultiple(of: 65_536) { try Task.checkCancellation() }
                guard data.count < maxBytes else { throw LabElevenFailure.size }
                data.append(byte)
            }
        }
        return Reply(status: http.statusCode, url: http.url, mime: http.mimeType ?? "", data: data)
    }
    #endif
}
