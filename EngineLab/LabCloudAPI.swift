import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Adapted from App/{Nvidia,OpenRouter}Cloud and Kilde's openAICompatibleProvider.
// Only these two built-in destinations ever receive the corresponding bearer.
enum LabCloudProvider: String, CaseIterable, Codable, Sendable {
    case nvidia, openrouter

    var title: String { self == .nvidia ? "NVIDIA" : "OpenRouter" }
    var endpoint: String {
        self == .nvidia ? "https://integrate.api.nvidia.com/v1/" : "https://openrouter.ai/api/v1/"
    }
    var accountURL: URL {
        URL(string: self == .nvidia ? "https://build.nvidia.com/" : "https://openrouter.ai/settings/keys")!
    }
    func validate(_ key: String) throws {
        guard key.hasPrefix(self == .nvidia ? "nvapi-" : "sk-or-v1-"), (21..<1024).contains(key.utf8.count),
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw LabCloudFailure.key }
    }

    // No router aliases that delegate model selection, nor media/embedding endpoints.
    func models(_ data: Data) throws -> [String] {
        let catalog = try LabCloudAPI.object(data)
        guard let rows = catalog["data"] as? [[String:Any]] else { throw LabCloudFailure.reply }
        var result = Set<String>()
        for row in rows {
            guard let id = row["id"] as? String, id.count <= 150,
                  id.range(of: #"^[a-zA-Z0-9._-]+/[a-zA-Z0-9._:+-]+$"#, options: .regularExpression) != nil,
                  !id.contains(where: \.isWhitespace) else { continue }
            if self == .openrouter {
                guard id.hasSuffix(":free"), let cost = row["pricing"] as? [String:Any],
                      Self.zero(cost["prompt"]), Self.zero(cost["completion"]),
                      ["request", "internal_reasoning", "input_cache_read", "input_cache_write"].allSatisfy({
                        cost[$0] == nil || Self.zero(cost[$0])
                      }) else { continue }
                if let architecture = row["architecture"] as? [String:Any],
                   let outputs = architecture["output_modalities"] as? [String], !outputs.contains("text") { continue }
            } else {
                let name = id.lowercased()
                let families = ["nemotron", "/glm-", "/llama-", "/qwen", "/deepseek-", "/mistral-", "/gemma-", "/gpt-oss-"]
                let others = ["embed","rerank","guard","shield","reward","retriev","translate","parse","-tts","-asr"]
                guard families.contains(where: name.contains), !others.contains(where: name.contains) else { continue }
            }
            result.insert(id)
        }
        guard !result.isEmpty else { throw LabCloudFailure.catalog }
        return result.sorted()
    }

    fileprivate static func zero(_ amount: Any?) -> Bool {
        guard let text = amount as? String else { return false }
        return text.range(of: #"^0(?:\.0+)?(?:[eE][+-]?[0-9]+)?$"#, options:.regularExpression) != nil
    }

    func choose(in choices: [String], complex: Bool) -> String? {
        let preferred = complex
            ? ["glm-5.3-flash", "nemotron-3.5-super", "nemotron-3-ultra", "deepseek", "gemma-4-31b", "qwen"]
            : ["nemotron-3.5-bolt", "nemotron-3.5-lightning", "flash", "mini", "gemma", "llama"]
        for hint in preferred {
            if let model = choices.first(where: { $0.lowercased().contains(hint) }) { return model }
        }
        return choices.first
    }

    func request(_ route: LabCloudAPI.Route, key: String, body: Data? = nil) throws -> URLRequest {
        try validate(key)
        var request = URLRequest(url: URL(string: endpoint + route.rawValue)!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: route == .chat ? 120 : 20)
        request.setValue("Bearer " + key, forHTTPHeaderField:"Authorization")
        request.setValue("application/json", forHTTPHeaderField:"Accept")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField:"Content-Type")
            request.httpBody = body
        }
        return request
    }

    func body(model: String, prompt: String, rules: String, structured: Bool, limit: Int) throws -> Data {
        guard !prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              prompt.utf8.count + rules.utf8.count <= 180_000 else { throw LabCloudFailure.size }
        let messages = [["role":"system","content":rules], ["role":"user","content":prompt]]
        var input: [String:Any] = ["model":model, "messages":messages, "stream":false, "max_tokens":limit]
        if self == .openrouter {
            guard model.hasSuffix(":free") else { throw LabCloudFailure.price }
            input["provider"] = ["max_price":["prompt":0, "completion":0, "request":0],
                                 "allow_fallbacks":false, "data_collection":"deny"] as [String:Any]
        } else if model.hasPrefix("nvidia/nemotron-3.5-") {
            input["chat_template_kwargs"] = ["enable_thinking":false]
        }
        if structured { input["temperature"] = 0.1 }
        return try JSONSerialization.data(withJSONObject:input)
    }
}

enum LabCloudFailure: LocalizedError {
    case key, storage, denied, changed, catalog, expired, budget, price, unavailable, quota, network, reply, truncated, size, sensitive
    var errorDescription: String? {
        switch self {
        case .key: "Tjek nøglen og dens adgang hos udbyderen."
        case .storage: "iPhone kunne ikke åbne nøgleringen eller gemme indstillingerne."
        case .denied: "Godkend først deling for denne opgave."
        case .changed: "Cloud-valget er ændret. Vælg modellen igen og godkend på ny."
        case .catalog: "Ingen understøttede tekstmodeller i det aktuelle katalog."
        case .expired: "Den valgte model er ikke længere tilgængelig. Kontrollér modelvalget under Cloud."
        case .budget: "Bottens daglige grænse for cloudkald er nået."
        case .price: "Gratis pris kunne ikke bekræftes. Kontrollér pris og konto hos udbyderen."
        case .unavailable: "Modellen er midlertidigt utilgængelig. Prøv senere."
        case .quota: "Udbyderens grænse er nået. Prøv senere."
        case .network: "Ingen kontakt til udbyderen. Kontrollér internet på iPhone."
        case .reply: "Kunne ikke bekræfte svaret fra udbyderen."
        case .truncated: "Modellen nåede svargrænsen. Prøv med en kortere opgave."
        case .size: "Beskeden er tom eller for stor til Cloud."
        case .sensitive: "Teksten indeholder en mulig adgangsnøgle. Fjern den eller brug iPhone lokalt."
        }
    }
}

private final class LabCloudNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum LabCloudAPI {
    enum Route: String { case key, models, chat = "chat/completions" }

    static func isZeroCost(_ amount: Any) -> Bool {
        LabCloudProvider.zero(amount) || (amount as? NSNumber)?.doubleValue == 0
    }

    static func object(_ data: Data) throws -> [String:Any] {
        guard let result = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              result["error"] == nil else { throw LabCloudFailure.reply }
        return result
    }

    static func text(_ result: [String:Any]) throws -> String {
        guard let choice = (result["choices"] as? [[String:Any]])?.first else { throw LabCloudFailure.reply }
        if choice["finish_reason"] as? String == "length" { throw LabCloudFailure.truncated }
        guard choice["finish_reason"] as? String == "stop",
              let message = choice["message"] as? [String:Any], var text = message["content"] as? String else {
            throw LabCloudFailure.reply
        }
        // Separate reasoning from display text as in Kilde's ThinkTagParser. Never show a partial block.
        text = text.replacingOccurrences(of: #"(?is)<think>.*?</think>"#, with:"", options:.regularExpression)
            .trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty, text.range(of: #"(?i)</?think>"#, options:.regularExpression) == nil else {
            throw LabCloudFailure.reply
        }
        return text
    }

    static func status(_ code: Int) throws {
        switch code {
        case 200: return
        case 401,403: throw LabCloudFailure.key
        case 402: throw LabCloudFailure.price
        case 429: throw LabCloudFailure.quota
        case 404,502,503,504: throw LabCloudFailure.unavailable
        default: throw LabCloudFailure.reply
        }
    }

    static func send(_ request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration:config, delegate:LabCloudNoRedirect(), delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let limit = request.httpBody == nil ? 6_000_000 : 512_000
        do {
            #if canImport(FoundationNetworking)
            let (body,response) = try await session.data(for:request)
            #else
            let (bytes,response) = try await session.bytes(for:request)
            defer { bytes.task.cancel() }
            #endif
            guard let http = response as? HTTPURLResponse, http.url == request.url else { throw LabCloudFailure.reply }
            try status(http.statusCode)
            guard response.expectedContentLength <= limit else { throw LabCloudFailure.reply }
            #if canImport(FoundationNetworking)
            guard body.count <= limit else { throw LabCloudFailure.reply }
            #else
            var body = Data()
            for try await byte in bytes {
                guard body.count < limit else { throw LabCloudFailure.reply }
                body.append(byte)
            }
            #endif
            return body
        } catch let failure as LabCloudFailure { throw failure }
        catch {
            try Task.checkCancellation()
            throw LabCloudFailure.network
        }
    }
}
