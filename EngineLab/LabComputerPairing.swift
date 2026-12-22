import Foundation

struct LabComputerInvite: Codable {
    let version: Int
    let address: String
    let id: String
    let secret: Data
    let expires: Int
    var existing: String?
    var expected: String?

    func matches(owner: UUID) -> Bool {
        guard let expected else { return true }
        return owner.uuidString.lowercased().hasPrefix(expected)
    }

    private var validTarget: Bool {
        guard let existing, let expected else { return existing == nil && expected == nil }
        return UUID(uuidString: existing) != nil && expected.utf8.count == 8
            && expected.allSatisfy { $0.isASCII && $0.isHexDigit && !$0.isUppercase }
    }

    static func parse(_ json: String, now: Date = Date()) throws -> Self {
        guard json.utf8.count <= 1024, let data = json.data(using: .utf8),
              let pair = try? JSONDecoder().decode(Self.self, from: data),
              pair.version == 1, pair.secret.count == 32, UUID(uuidString: pair.id) != nil,
              pair.expires >= Int(now.timeIntervalSince1970),
              pair.expires <= Int(now.timeIntervalSince1970) + 360, local(pair.address), pair.validTarget
        else { throw LabComputerError("Brug koden fra Modelcenter → FadedAI Test. Den almindelige PC-kode angiver ingen bot.") }
        return pair
    }

    static func local(_ address: String) -> Bool {
        let octets = address.components(separatedBy: ".").compactMap { UInt8($0) }
        guard octets.count == 4, octets.map({ String($0) }).joined(separator: ".") == address else { return false }
        let a = octets[0], b = octets[1]
        return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
            || (a == 100 && (64...127).contains(b))
    }
}

struct LabComputerError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

#if canImport(UIKit)
import CryptoKit
import Security

@MainActor enum LabComputerPairing {
    static func manual(address: String, code: String) throws -> LabComputerInvite {
        let digits = code.lowercased().filter { $0 != "-" && !$0.isWhitespace }
        guard LabComputerInvite.local(address), digits.utf8.count == 32,
              digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw LabComputerError("Kontrollér PC’ens adresse og de otte grupper på fire tegn.")
        }
        let bytes = Array(SHA256.hash(data: Data(("lab-id/" + digits).utf8)).prefix(16))
        let uid = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                             bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        let secret = Data(SHA256.hash(data: Data(("lab-key/" + digits).utf8)))
        return LabComputerInvite(version: 1, address: address, id: uid.uuidString.lowercased(), secret: secret, expires: 0)
    }

    private static var installation: String {
        let name = "lab.pc.installation"
        if let id = UserDefaults.standard.string(forKey: name) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: name)
        return id
    }

    private static func query(_ owner: UUID, bridge: Bool = false) -> [String:Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (bridge ? "FadedAI.Test.Bridge." : "FadedAI.Test.PC.") + installation, kSecAttrAccount as String: owner.uuidString]
    }

    static func load(owner: UUID, bridge: Bool = false) throws -> LabComputerInvite? {
        var request = query(owner, bridge: bridge)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data else { throw DirectError.storage }
        return try JSONDecoder().decode(LabComputerInvite.self, from: bytes)
    }

    static func purge(owner: UUID, bridge: Bool = false) throws {
        let result = SecItemDelete(query(owner, bridge: bridge) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw DirectError.storage }
    }

    static func pair(_ invitation: LabComputerInvite, owner: UUID, bridge: Bool = false) async throws -> LabComputerInvite {
        guard try load(owner: owner, bridge: bridge) == nil else { throw DirectError.changed }
        guard invitation.matches(owner: owner) else { throw LabComputerError("Koden er til en anden testbot.") }
        let result = try await request(invitation, owner: owner, action: "pair", bridge: bridge)
        try Task.checkCancellation()
        guard let id = result["id"] as? String, UUID(uuidString: id) != nil,
              let value = result["secret"] as? String, let secret = Data(base64Encoded: value),
              secret.count == 32 else { throw DirectError.invalid }
        let existing = result["existing"] as? String
        guard existing.map({ UUID(uuidString: $0) != nil }) ?? true,
              invitation.expires == 0 || existing == invitation.existing else { throw DirectError.invalid }
        let pair = LabComputerInvite(version: 1, address: invitation.address, id: id, secret: secret, expires: 0,
                                     existing: existing)
        var q = query(owner, bridge: bridge)
        q[kSecValueData as String] = try JSONEncoder().encode(pair)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw DirectError.storage }
        return pair
    }

    static func request(_ pc: LabComputerInvite, owner: UUID, action: String,
                        fields: [String:Any] = [:], bridge: Bool = false) async throws -> [String:Any] {
        guard LabComputerInvite.local(pc.address), UUID(uuidString: pc.id) != nil,
              let url = URL(string: "http://\(pc.address):\(bridge ? 8767 : 8765)/api/modules/v1/lab/\(pc.id)") else {
            throw DirectError.invalid
        }
        let key = SymmetricKey(data: pc.secret)
        var body = fields
        if let existing = pc.existing { body["workspace"] = existing }
        body["owner"] = owner.uuidString.lowercased()
        body["timestamp"] = Int(Date().timeIntervalSince1970)
        body["action"] = action
        let payload = try JSONSerialization.data(withJSONObject: body)
        guard payload.count < 65500 else { throw DirectError.large }
        let box = try AES.GCM.seal(payload, using: key, authenticating: Data("request/\(pc.id)".utf8))
        guard let packet = box.combined else { throw DirectError.invalid }
        let nonce = packet.prefix(12).map { String(format: "%02x", $0) }.joined()
        let aad = Data("response/\(pc.id)/\(nonce)".utf8)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = packet.base64EncodedData()
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = bridge ? 230 : action == "start" ? 140 : action == "searchWeb" ? 6 : 20
        let decrypted = try await exchange(request, url: url, key: key, aad: aad, isScreen: action == "screen" || action == "phoneFrame")
        try Task.checkCancellation()
        guard let result = try JSONSerialization.jsonObject(with: decrypted) as? [String:Any] else {
            throw DirectError.invalid
        }
        if action != "pair", try load(owner: owner, bridge: bridge)?.id != pc.id { throw DirectError.changed }
        if let error = result["error"] as? String { throw LabComputerError(error) }
        return result
    }

    nonisolated private static func exchange(_ request: URLRequest, url: URL, key: SymmetricKey,
                                             aad: Data, isScreen: Bool) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = request.timeoutInterval
        let session = URLSession(configuration: config, delegate: LabNoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let reply = response as? HTTPURLResponse, reply.statusCode == 200, reply.url == url else {
            throw LabComputerError("PC’en afviste parringen. Kontrollér tiden, QR-koden og PC-versionen.")
        }
        let limit = isScreen ? 16_000_000 : 6_000_000
        guard (1...Int64(limit)).contains(reply.expectedContentLength) else { throw DirectError.large }
        var encoded = Data(capacity: Int(reply.expectedContentLength))
        for try await byte in bytes {
            guard encoded.count < limit else { throw DirectError.large }
            encoded.append(byte)
        }
        try Task.checkCancellation()
        guard let raw = Data(base64Encoded: encoded),
              let decrypted = try? AES.GCM.open(AES.GCM.SealedBox(combined: raw), using: key, authenticating: aad) else {
            throw DirectError.invalid
        }
        return decrypted
    }
}
#endif
