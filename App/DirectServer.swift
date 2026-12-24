import Foundation

/// User-entered servers never inherit Google, Composio, PC, browser or chat credentials.
/// Require a fresh explicit confirmation for every call, regardless of server annotations.
@MainActor enum DirectServer {
    @MainActor private final class Session {
        let endpoint: URL
        let secret: String
        let network: URLSession
        var sessionID: String?
        var version = "2025-03-26"
        var next = 0

        init(_ text: String, _ token: String) throws {
            guard let url = PhoneConnectionRules.server(text) else { throw DirectError.invalid }
            endpoint = url
            secret = token
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCache = nil
            config.urlCredentialStorage = nil
            config.timeoutIntervalForRequest = 24
            config.timeoutIntervalForResource = 45
            network = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        }
        deinit { network.invalidateAndCancel() }

        func rpc(_ method: String, _ params: [String:Any]) async throws -> [String:Any] {
            try Task.checkCancellation()
            next += 1
            let id = next
            let notify = method == "notifications/initialized"
            var json: [String:Any] = ["jsonrpc":"2.0", "method":method, "params":params]
            if !notify { json["id"] = id }
            var req = URLRequest(url:endpoint)
            req.httpMethod = "POST"
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
            req.setValue("application/json", forHTTPHeaderField:"Content-Type")
            req.setValue("application/json, text/event-stream", forHTTPHeaderField:"Accept")
            if !secret.isEmpty { req.setValue("Bearer " + secret, forHTTPHeaderField:"Authorization") }
            if let sessionID { req.setValue(sessionID, forHTTPHeaderField:"Mcp-Session-Id") }
            if method != "initialize" { req.setValue(version, forHTTPHeaderField:"MCP-Protocol-Version") }
            let (bytes,response) = try await network.bytes(for:req)
            guard let http = response as? HTTPURLResponse else { throw DirectError.offline }
            if http.statusCode == 401 { throw DirectError.expired }
            guard http.statusCode == 200 || (notify && http.statusCode == 202) else { throw DirectError.rejected }
            if notify { return [:] }
            if method == "initialize", let value = http.value(forHTTPHeaderField:"Mcp-Session-Id") {
                guard value.range(of:#"^[!-~]{1,512}$"#, options:.regularExpression) != nil else { throw DirectError.rejected }
                sessionID = value
            }
            func unpack(_ data: Data) throws -> [String:Any]? {
                guard let object = try JSONSerialization.jsonObject(with:data) as? [String:Any], object["id"] as? Int == id else { return nil }
                guard let result = object["result"] as? [String:Any], object["error"] == nil else { throw DirectError.rejected }
                return result
            }
            let stream = response.mimeType == "text/event-stream"
            var packet = Data(), line = Data(), count = 0
            for try await byte in bytes {
                count += 1
                guard count <= 2_000_000 else { throw DirectError.large }
                if !stream { packet.append(byte); continue }
                if byte != 10 { line.append(byte); continue }
                if line.last == 13 { line.removeLast() }
                if line.isEmpty && !packet.isEmpty {
                    if let result = try unpack(packet) { return result }
                    packet.removeAll()
                } else if line.starts(with:"data:".utf8) {
                    packet.append(contentsOf:line.dropFirst(5)); packet.append(10)
                }
                line.removeAll()
            }
            guard let data = try unpack(packet) else { throw DirectError.rejected }
            return data
        }
        func list() async throws -> [String] {
            let response = try await rpc("initialize", ["protocolVersion":version, "capabilities":[String:String](), "clientInfo":["name":"FadedAI","version":"1.0"]])
            guard let negotiated = response["protocolVersion"] as? String,
                  negotiated.range(of:#"^20[0-9]{2}-[0-9]{2}-[0-9]{2}$"#, options:.regularExpression) != nil else { throw DirectError.rejected }
            version = negotiated
            _ = try await rpc("notifications/initialized", [:])
            var parameters = [String:String]()
            var names = Set<String>()
            for _ in 0..<5 {
                let info = try await rpc("tools/list", parameters)
                guard let tools = info["tools"] as? [[String:Any]] else { throw DirectError.rejected }
                for tool in tools {
                    guard let name = tool["name"] as? String, name.range(of:#"^[a-zA-Z0-9_.-]{1,128}$"#, options:.regularExpression) != nil,
                          names.insert(name).inserted else { throw DirectError.rejected }
                    guard names.count <= 400 else { throw DirectError.large }
                }
                guard let cursor = info["nextCursor"] as? String, !cursor.isEmpty else { return names.sorted() }
                parameters["cursor"] = cursor
            }
            throw DirectError.large
        }
    }

    static func catalog(_ endpoint: String, secret: String) async throws -> [String] {
        try await Session(endpoint, secret).list()
    }
    static func call(_ endpoint: String, secret: String, name: String, arguments: String,
                     check: @MainActor () throws -> Void) async throws -> String {
        guard arguments.utf8.count <= 16000, let object = try JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String:Any] else { throw DirectError.invalid }
        let session = try Session(endpoint, secret)
        guard try await session.list().contains(name) else { throw DirectError.changed }
        try check()
        let result = try await session.rpc("tools/call", ["name":name, "arguments":object])
        guard result["isError"] as? Bool != true, let parts = result["content"] as? [[String:Any]] else { throw DirectError.rejected }
        let text = parts.compactMap { $0["text"] as? String }.joined(separator:"\n")
        return text.isEmpty ? "Serveren returnerede ingen læsbar tekst. Kontrollér resultatet hos udbyderen." : String(text.prefix(8000))
    }
}
