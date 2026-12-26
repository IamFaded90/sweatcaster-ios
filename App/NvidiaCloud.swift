import Foundation
import Security
import SwiftUI

// The raw values and account are existing Keychain identities, not display
// strings. No migration, cross-provider search or persistent in-memory cache.
enum PhoneProviderKey: String {
    case nvidia = "FadedAI NVIDIA"
    case openRouter = "FadedAI OpenRouter"

    private var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: rawValue, kSecAttrAccount as String: "phone"
    ] }
    func load() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    func save(_ key: String) throws {
        let value = Data(key.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: value] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw APIError.storage }
        var item = query
        item[kSecValueData as String] = value
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw APIError.storage }
    }
    func remove() { SecItemDelete(query as CFDictionary) }
}

@MainActor final class NvidiaCloudAccount: ObservableObject {
    static let shared = NvidiaCloudAccount()
    @Published private(set) var enabled = PhoneProviderKey.nvidia.load() != nil
    @Published private(set) var models = UserDefaults.standard.stringArray(forKey: "fadedai.nvidia.models.v1") ?? []

    @Published var rerankPublicSources = UserDefaults.standard.bool(forKey: "fadedai.nvidia.rerank-public") {
        didSet { UserDefaults.standard.set(rerankPublicSources, forKey: "fadedai.nvidia.rerank-public") }
    }

    func refresh() async throws {
        guard let key = PhoneProviderKey.nvidia.load() else { throw APIError.input }
        try await install(key, refreshing: true)
    }

    func install(_ key: String, refreshing: Bool = false) async throws {
        let attempt = ConnectionLedger.shared.begin(.nvidia)
        guard key.hasPrefix("nvapi-"), key.count > 20, key.count < 1024,
              !key.contains(where: { $0.isWhitespace }) else { throw APIError.input }
        let result = try await NvidiaCloud.request(path: "models", key: key)
        let available = (result["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        let choices = NvidiaCloud.preferredModels.filter { available.contains($0) }
        guard !choices.isEmpty else {
            throw ComposioCloudError.unavailable("NVIDIA viser ingen af de understøttede chatmodeller for denne nøgle.")
        }
        try Task.checkCancellation()
        try ConnectionLedger.shared.validate(.nvidia, attempt)
        if refreshing {
            guard PhoneProviderKey.nvidia.load() == key else { throw CancellationError() }
        } else {
            let changed = PhoneProviderKey.nvidia.load() != key
            try PhoneProviderKey.nvidia.save(key)
            if changed { rerankPublicSources = false }
        }
        UserDefaults.standard.set(choices, forKey: "fadedai.nvidia.models.v1")
        models = choices
        enabled = true
        ConnectionLedger.shared.record(refreshing ? .checked : .installed, for: .nvidia)
    }

    func remove() {
        ConnectionLedger.shared.begin(.nvidia)
        PhoneProviderKey.nvidia.remove()
        enabled = PhoneProviderKey.nvidia.load() != nil
        if !enabled {
            ConnectionLedger.shared.record(.forget, for: .nvidia)
            rerankPublicSources = false
            models = []
            UserDefaults.standard.removeObject(forKey: "fadedai.nvidia.models.v1")
        }
    }
}

enum NvidiaCloud {
    static let glmFlash = "z-ai/glm-5.3-flash"
    static let rerankModel = "nvidia/nemotron-3.5-rerank-1b"
    static let translationModel = "nvidia/riva-translate-4b-instruct-v2"
    static let translationTitle = "Riva Translate 4B"
    static let translationDetail = "Oversætter engelsk, tysk, svensk eller norsk til dansk. Teksten sendes til NVIDIA."
    static let imageModel = "black-forest-labs/flux-3-image-klein"
    // Visningsnavnet bærer vej og udbyder, så modellen ikke forveksles med
    // WanGP-profilen "FLUX.3 Klein" på PC'en — det er to forskellige endpoints.
    static let imageTitle = "FLUX 3 Image Klein · Cloud (NVIDIA)"
    static let imageDetail = "Laver ét billede fra tekst over internet. NVIDIA modtager din billedbeskrivelse."
    static let preferredModels = [glmFlash, "nvidia/nemotron-3.5-bolt-e4b",
                                  "nvidia/nemotron-3.5-super-vl-120b-a12b"]

    static func modelDetail(_ id: String) -> String? {
        switch id {
        case glmFlash: "Chat, research og valg af værktøjer i opgaver med flere trin."
        case "nvidia/nemotron-3.5-bolt-e4b": "Korte tekstsvar og enkle opgaver. Dansk bør afprøves."
        case "nvidia/nemotron-3.5-super-vl-120b-a12b": "Komplekse spørgsmål og analyse. Tidlig adgang."
        default: nil
        }
    }

    static let rerankDetail = "Prioriterer danske og andre offentlige kildeuddrag efter relevans."

    static func title(_ id: String) -> String {
        switch id {
        case glmFlash: "GLM 5.3 Flash"
        case "deepseek-ai/deepseek-v3.2": "DeepSeek V3.2 · NVIDIA"
        case "nvidia/nemotron-3.5-bolt-e4b": "Nemotron Bolt · NVIDIA"
        case "nvidia/nemotron-3.5-super-vl-120b-a12b": "Nemotron Super · NVIDIA"
        default: "Llama 3.1 · NVIDIA"
        }
    }

    static func request(path: String, key: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        let url: URL
        switch path {
        case "models", "chat/completions":
            url = URL(string: "https://integrate.api.nvidia.com/v1/" + path)!
        case "rerank":
            url = URL(string: "https://ai.api.nvidia.com/v1/retrieval/" + rerankModel + "/reranking")!
        case "image":
            url = URL(string: "https://ai.api.nvidia.com/v1/genai/" + imageModel)!
        default:
            throw APIError.input
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: path == "rerank" ? 12 : 180)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.url?.host == url.host else { throw APIError.input }
        switch http.statusCode {
        case 200: break
        case 401, 403: throw ComposioCloudError.unavailable("NVIDIA afviste nøglen. Tjek adgangen på din NVIDIA-konto.")
        case 402: throw ComposioCloudError.unavailable("NVIDIAs gratis adgang er brugt op eller kræver en anden konto.")
        case 429: throw ComposioCloudError.unavailable("NVIDIAs gratis brugsgrænse er nået. Vent lidt, og prøv igen.")
        default: throw ComposioCloudError.unavailable("NVIDIA kunne ikke svare. Prøv igen senere.")
        }
        var data = Data()
        let byteLimit = path == "image" ? 6_000_000 : 2_000_000
        for try await byte in bytes {
            guard data.count < byteLimit else { throw ComposioCloudError.invalidResponse }
            data.append(byte)
        }
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ComposioCloudError.invalidResponse
        }
        return result
    }

    static func translateToDanish(_ text: String, from language: String) async throws -> String {
        guard ["en", "de", "sv", "no"].contains(language), !text.isEmpty,
              text.unicodeScalars.count <= 500, let key = PhoneProviderKey.nvidia.load() else { throw APIError.input }
        let result = try await request(path: "chat/completions", key: key, body: [
            "model": translationModel, "stream": false, "temperature": 0, "top_p": 0.9, "max_tokens": 512,
            "messages": [["role": "system", "content": language + "-da"], ["role": "user", "content": text]]
        ])
        guard let choices = result["choices"] as? [[String: Any]], let choice = choices.first,
              choice["finish_reason"] as? String != "length",
              let message = choice["message"] as? [String: Any], let translation = message["content"] as? String,
              !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ComposioCloudError.unavailable("NVIDIA returnerede ingen fuld oversættelse.")
        }
        return translation
    }

    static func generateImage(prompt: String) async throws -> Data {
        guard !prompt.isEmpty, prompt.count <= 2_000, let key = PhoneProviderKey.nvidia.load() else { throw APIError.input }
        let result = try await request(path: "image", key: key, body: [
            "prompt": prompt, "width": 1024, "height": 1024, "samples": 1, "steps": 24
        ])
        guard let artifacts = result["artifacts"] as? [[String: Any]], artifacts.count == 1,
              let artifact = artifacts.first else {
            throw ComposioCloudError.unavailable("NVIDIA returnerede ikke et billede.")
        }
        if artifact["finishReason"] as? String == "CONTENT_FILTERED" {
            throw ComposioCloudError.unavailable("NVIDIA afviste billedbeskrivelsen. Prøv en anden beskrivelse.")
        }
        guard artifact["finishReason"] as? String == "SUCCESS", let image = artifact["base64"] as? String,
              let data = Data(base64Encoded: image), data.starts(with: [0xff, 0xd8, 0xff]) else {
            throw ComposioCloudError.unavailable("NVIDIAs billede kunne ikke læses.")
        }
        return data
    }

    static func rerank(query: String, excerpts: [String]) async throws -> [Int] {
        let original = Array(excerpts.indices)
        guard (2...5).contains(excerpts.count), let key = PhoneProviderKey.nvidia.load() else { return original }
        let result = try await request(path: "rerank", key: key, body: [
            "model": rerankModel, "query": ["text": query], "truncate": "END",
            "passages": excerpts.map { ["text": String($0.prefix(1_200))] }
        ])
        guard let rankings = result["rankings"] as? [[String: Any]] else { throw ComposioCloudError.invalidResponse }
        let order = rankings.compactMap { $0["index"] as? Int }
        guard order.count == original.count, Set(order) == Set(original) else { throw ComposioCloudError.invalidResponse }
        return order
    }

    static func reply(model: String, messages: [[String: String]]) async throws -> String {
        guard preferredModels.contains(model), let key = PhoneProviderKey.nvidia.load() else {
            throw ComposioCloudError.unavailable("Forbind NVIDIA under chatindstillinger først.")
        }
        var body: [String: Any] = [
            "model": model, "messages": messages, "stream": false, "max_tokens": 2048, "temperature": 0.6
        ]
        if model != glmFlash { body["chat_template_kwargs"] = ["enable_thinking": false] }
        let result = try await request(path: "chat/completions", key: key, body: body)
        guard let choices = result["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ComposioCloudError.invalidResponse
        }
        await MainActor.run {
            if PhoneProviderKey.nvidia.load() == key { ConnectionLedger.shared.record(.used, for: .nvidia) }
        }
        return text
    }
}

@MainActor struct NvidiaCloudSetup: View {
    let api: LiveAPI?
    @ObservedObject private var account = NvidiaCloudAccount.shared
    @State private var key = ""
    @State private var busy = false
    @State private var notice: String?

    var body: some View {
        FadedCard(accent: .green) {
            VStack(alignment: .leading, spacing: 12) {
                Label("NVIDIA · Gratis prøveadgang", systemImage: "cloud").font(.headline)
                FadedDetailText("Kræver internet. NVIDIA bestemmer grænsen. PC kan være slukket.")
                if account.enabled {
                    ForEach(account.models, id: \.self) { model in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(NvidiaCloud.title(model)).font(.subheadline.weight(.semibold))
                            if let detail = NvidiaCloud.modelDetail(model) { FadedDetailText(detail) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(NvidiaCloud.imageTitle).font(.subheadline.weight(.semibold))
                        FadedDetailText(NvidiaCloud.imageDetail + " Vælg NVIDIA under Billeder.")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(NvidiaCloud.translationTitle).font(.subheadline.weight(.semibold))
                        FadedDetailText(NvidiaCloud.translationDetail + " Vælg modellen under Oversæt til dansk i agentchatten.")
                    }
                    Toggle(isOn: $account.rerankPublicSources) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Nemotron Rerank 1B")
                            FadedDetailText(NvidiaCloud.rerankDetail + " Søgeord og offentlige uddrag sendes til NVIDIA, når du bruger NVIDIA til chat.")
                        }
                    }.disabled(busy)
                    Button("Opdatér NVIDIA-modellisten", systemImage: "arrow.clockwise") {
                        busy = true
                        Task {
                            defer { busy = false }
                            do {
                                try await account.refresh()
                                notice = "NVIDIA-modellisten er opdateret."
                            } catch { notice = error.localizedDescription }
                        }
                    }.disabled(busy).frame(minHeight: 44)
                }
                if let api {
                    Button {
                        busy = true
                        Task {
                            defer { busy = false }
                            do {
                                let transfer = ConnectionLedger.shared.begin(.nvidia)
                                struct Credential: Decodable { let key: String }
                                let value: Credential = try await api.moduleJSON("composio/nvidia-phone-connection",
                                    upload: Data("{}".utf8), timeout: 10, maximumBytes: 1500)
                                try ConnectionLedger.shared.validate(.nvidia, transfer)
                                try await account.install(value.key)
                                notice = "NVIDIA er forbundet på telefonen."
                            } catch { notice = error.localizedDescription }
                        }
                    } label: {
                        MuseChoice(title: "Forbind via denne PC", icon: "desktopcomputer", height: 75)
                    }.buttonStyle(MusePress()).disabled(busy)
                }
                Link(destination: URL(string: "https://build.nvidia.com/")!) {
                    MuseControlLabel(title: "Hent nøgle hos NVIDIA", icon: "key")
                }
                SecureField("NVIDIA API-nøgle", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textFieldStyle(.fadedTask).privacySensitive()
                FadedPrimaryButton(account.enabled ? "Opdatér forbindelse" : "Forbind NVIDIA", icon: "icloud") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await account.install(key.trimmingCharacters(in: .whitespacesAndNewlines))
                            key = ""
                            notice = "Forbundet. NVIDIA-modellerne kan vælges i chatten."
                        } catch { notice = error.localizedDescription }
                    }
                }.disabled(busy || key.isEmpty).frame(minHeight: 44)
                if busy { ProgressView("Tjekker NVIDIA…") }
                if let notice { FadedDetailText(notice) }
                if account.enabled {
                    RemoveConnectionButton(service: .nvidia) {
                        account.remove()
                        notice = account.enabled ? "Nøglen kunne ikke fjernes." : "Nøglen er fjernet fra telefonen."
                    }
                        .disabled(busy).frame(minHeight: 44)
                }
            }
        }
    }
}
