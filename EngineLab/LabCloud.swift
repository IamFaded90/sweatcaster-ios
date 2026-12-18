import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

// Separate service and account per bot. No bearer goes into UserDefaults,
// chat data, logs, the settings snapshot or a task's persisted model identifier.
@MainActor private enum LabCloudKeys {
    #if !canImport(Security) || LAB_CLOUD_CHECKS
    private static var testKeys: [String:String] = [:]
    #else
    // Never reattach surviving Keychain entries to the starter bot on reinstall.
    private static let installation:String = {
        let name = "LabCloud.installation"
        if let saved = UserDefaults.standard.string(forKey:name) { return saved }
        let value = UUID().uuidString
        UserDefaults.standard.set(value,forKey:name)
        return value
    }()
    #endif

    static func access(_ owner: UUID, _ provider: LabCloudProvider,
                       set: String? = nil, remove: Bool = false) throws -> String? {
        let account = owner.uuidString + "." + provider.rawValue
        #if canImport(Security) && !LAB_CLOUD_CHECKS
        let query = [kSecClass as String:kSecClassGenericPassword, kSecAttrAccount as String:account,
                     kSecAttrService as String:"FadedAI.Test.Cloud.v1." + installation] as [String:Any]
        if remove {
            let code = SecItemDelete(query as CFDictionary)
            guard code == errSecSuccess || code == errSecItemNotFound else { throw LabCloudFailure.storage }
        } else if let set {
            let values = [kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                          kSecValueData as String:Data(set.utf8)] as [String:Any]
            let code = SecItemUpdate(query as CFDictionary,values as CFDictionary)
            if code == errSecItemNotFound {
                let item = query.merging(values) { _, value in value }
                guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { throw LabCloudFailure.storage }
            } else if code != errSecSuccess { throw LabCloudFailure.storage }
        } else {
            var read = query
            read[kSecReturnData as String] = true
            var item: CFTypeRef?
            let code = SecItemCopyMatching(read as CFDictionary,&item)
            if code == errSecItemNotFound { return nil }
            guard code == errSecSuccess, let bytes = item as? Data,
                  let key = String(data:bytes,encoding:.utf8) else { throw LabCloudFailure.storage }
            return key
        }
        return nil
        #else
        if remove { testKeys.removeValue(forKey:account) }
        if let set { testKeys[account] = set }
        return testKeys[account]
        #endif
    }
}

struct LabCloudSettings: Codable, Equatable {
    var provider: LabCloudProvider?
    var preferred = ""      // empty = choose from the verified list for this task
    var reserve = ""        // never infer a fallback
    var freeOnly = true
    var dailyCalls = 12
    var outputLimit = 2048

    mutating func select(_ provider: LabCloudProvider?) {
        self.provider = provider
        preferred = ""
        reserve = ""
    }
}

struct LabCloudUsage: Codable {
    var started = Date()
    var attempts = 0
    var completed = 0
    var measured = 0
    var input = 0
    var output = 0
    var lastModel = ""
}

@MainActor enum LabCloud {
    struct Catalog: Codable {
        let models: [String]
        let checked: Date
    }

    private struct Store: Codable {
        var settings = LabCloudSettings()
        var revision = UUID()
        var catalogs: [String:Catalog] = [:]
        var usage = LabCloudUsage()
    }

    #if !canImport(Security) || LAB_CLOUD_CHECKS
    static var mock: (@MainActor (URLRequest) async throws -> Data)?
    #endif

    private static func storageKey(_ owner: UUID) -> String { "FadedAI.Test.Cloud.v1." + owner.uuidString }

    private static func read(_ owner: UUID) -> Store {
        guard let data = UserDefaults.standard.data(forKey:storageKey(owner)),
              var value = try? JSONDecoder().decode(Store.self,from:data) else { return Store() }
        if !Calendar.current.isDateInToday(value.usage.started) { value.usage = LabCloudUsage() }
        return value
    }

    private static func save(_ owner: UUID, _ value: Store) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(value), forKey:storageKey(owner))
    }

    static func settings(owner: UUID) -> LabCloudSettings { read(owner).settings }
    fileprivate static func matches(_ owner: UUID, _ revision: UUID) -> Bool { read(owner).revision == revision }
    static func usage(owner: UUID) -> LabCloudUsage { read(owner).usage }
    static func catalog(_ owner: UUID, _ provider: LabCloudProvider) -> Catalog? {
        read(owner).catalogs[provider.rawValue]
    }
    static func hasKey(_ owner: UUID, _ provider: LabCloudProvider) -> Bool {
        (try? LabCloudKeys.access(owner,provider)) != nil
    }
    static func label(owner: UUID) -> String? {
        let config = settings(owner:owner)
        guard let provider = config.provider else { return nil }
        return provider.title + " · " + (config.preferred.isEmpty ? "Auto" : config.preferred)
    }

    static func configure(owner: UUID, settings: LabCloudSettings) throws {
        var state = read(owner)
        guard (1...200).contains(settings.dailyCalls), (256...4096).contains(settings.outputLimit) else {
            throw LabCloudFailure.budget
        }
        if let provider = settings.provider {
            guard !settings.freeOnly || provider == .openrouter else { throw LabCloudFailure.price }
            guard hasKey(owner,provider),
                  let list = state.catalogs[provider.rawValue]?.models, !list.isEmpty else { throw LabCloudFailure.catalog }
            guard settings.preferred.isEmpty || list.contains(settings.preferred),
                  settings.reserve.isEmpty || (list.contains(settings.reserve) && settings.reserve != settings.preferred)
            else { throw LabCloudFailure.expired }
        }
        state.revision = UUID()
        state.settings = settings
        if settings.provider == nil { state.settings.select(nil) }
        try save(owner,state)
    }

    // The verified PC handoff only installs the secret. It never authorizes inference
    // or a network check, and rotating an active key invalidates in-flight grants.
    static func importKey(owner: UUID, provider: String, key: String) throws {
        guard let service = LabCloudProvider(rawValue:provider.lowercased()) else { throw LabCloudFailure.key }
        try service.validate(key)
        try invalidate(owner, service)
        _ = try LabCloudKeys.access(owner,service,set:key)
    }

    private static func invalidate(_ owner: UUID, _ provider: LabCloudProvider) throws {
        var state = read(owner)
        state.revision = UUID()
        state.catalogs.removeValue(forKey:provider.rawValue)
        if state.settings.provider == provider { state.settings.select(nil) }
        try save(owner,state)
    }

    static func disconnect(owner: UUID, provider: LabCloudProvider) throws {
        try invalidate(owner,provider)
        _ = try LabCloudKeys.access(owner,provider,remove:true)
    }

    static func eraseUsage(owner: UUID) throws {
        var state = read(owner)
        state.usage = LabCloudUsage()
        state.revision = UUID()
        try save(owner,state)
    }

    static func purge(owner: UUID) throws {
        for provider in LabCloudProvider.allCases { try disconnect(owner:owner,provider:provider) }
        UserDefaults.standard.removeObject(forKey:storageKey(owner))
    }

    private static func fetch(_ request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        #if !canImport(Security) || LAB_CLOUD_CHECKS
        guard let mock else { throw LabCloudFailure.network }
        return try await mock(request)
        #else
        return try await LabCloudAPI.send(request)
        #endif
    }

    // Validate a replacement before overwriting a working key. Check revision again
    // after each suspension so a late reply cannot resurrect a removed account.
    static func refresh(owner: UUID, provider: LabCloudProvider, newKey: String? = nil) async throws {
        if UserDefaults.standard.data(forKey:storageKey(owner)) == nil { try save(owner,Store()) }
        let revision = read(owner).revision
        let key = try newKey ?? LabCloudKeys.access(owner,provider)
        guard let key else { throw LabCloudFailure.key }
        if provider == .openrouter {
            let data = try await fetch(provider.request(.key,key:key))
            guard try LabCloudAPI.object(data)["data"] is [String:Any] else { throw LabCloudFailure.key }
            guard read(owner).revision == revision else { throw LabCloudFailure.changed }
        }
        let data = try await fetch(provider.request(.models,key:key))
        // A catalog can be several MB. Parse it away from SwiftUI's main actor.
        let models = try await Task.detached(priority:.utility) { try provider.models(data) }.value
        guard !models.contains(where: { $0.contains(key) }) else { throw LabCloudFailure.reply }
        try Task.checkCancellation()
        var state = read(owner)
        guard state.revision == revision else { throw LabCloudFailure.changed }
        if newKey != nil {
            try importKey(owner:owner,provider:provider.rawValue,key:key)
            state = read(owner)
        }
        state.catalogs[provider.rawValue] = Catalog(models:models,checked:Date())
        try save(owner,state)
    }

    static func prepare(owner: UUID, prompt: String, resuming: String? = nil) throws -> LabCloudRun? {
        let state = read(owner)
        let config = state.settings
        guard let provider = config.provider else {
            if resuming?.hasPrefix("cloud:") == true { throw LabCloudFailure.changed }
            return nil
        }
        guard !config.freeOnly || provider == .openrouter else { throw LabCloudFailure.price }
        guard hasKey(owner,provider), let models = state.catalogs[provider.rawValue]?.models else {
            throw LabCloudFailure.catalog
        }
        guard state.usage.attempts < config.dailyCalls else { throw LabCloudFailure.budget }
        let prefix = "cloud:" + provider.rawValue + ":"
        let primary: String
        if let resuming {
            guard resuming.hasPrefix(prefix) else { throw LabCloudFailure.changed }
            primary = String(resuming.dropFirst(prefix.count))
            guard config.preferred.isEmpty || config.preferred == primary else { throw LabCloudFailure.changed }
        } else if !config.preferred.isEmpty {
            primary = config.preferred
        } else {
            let complex = prompt.count > 240 || prompt.contains("\n") ||
                prompt.split(whereSeparator:{ ".?!".contains($0) }).count > 1
            guard let choice = provider.choose(in:models,complex:complex) else { throw LabCloudFailure.catalog }
            primary = choice
        }
        guard models.contains(primary) else { throw LabCloudFailure.expired }
        let fallback = models.contains(config.reserve) && primary != config.reserve ? config.reserve : nil
        return LabCloudRun(owner:owner,provider:provider,revision:state.revision,primary:primary,reserve:fallback)
    }

    fileprivate static func generate(_ run: LabCloudRun, model: String, prompt: String,
                                     rules: String, structured: Bool) async throws -> String {
        try Task.checkCancellation()
        let provider = run.provider, owner = run.owner
        var state = read(owner)
        guard state.revision == run.revision, let catalog = state.catalogs[provider.rawValue],
              let key = try LabCloudKeys.access(owner,provider) else { throw LabCloudFailure.changed }
        let content = prompt + "\n" + rules
        guard !content.contains(key), content.range(of:#"(?i)\b(?:nvapi-|sk-|ghp_|github_pat_|bearer\s+)[a-z0-9._-]{12,}|-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----"#,
                                                    options:.regularExpression) == nil else { throw LabCloudFailure.sensitive }
        guard state.usage.attempts < state.settings.dailyCalls else { throw LabCloudFailure.budget }
        if !(0..<3600).contains(Date().timeIntervalSince(catalog.checked)) {
            try await refresh(owner:owner,provider:provider)
            state = read(owner)
        }
        guard state.revision == run.revision else { throw LabCloudFailure.changed }
        guard state.catalogs[provider.rawValue]?.models.contains(model) == true else { throw LabCloudFailure.expired }
        guard state.usage.attempts < state.settings.dailyCalls else { throw LabCloudFailure.budget }
        let body = try provider.body(model:model,prompt:prompt,rules:rules,structured:structured,limit:state.settings.outputLimit)
        let request = try provider.request(.chat,key:key,body:body)
        // Charge the local call budget before suspension, also on failure or cancellation.
        state.usage.attempts += 1
        let day = state.usage.started
        try save(owner,state)
        let data = try await fetch(request)
        try Task.checkCancellation()
        state = read(owner)
        guard state.revision == run.revision else { throw LabCloudFailure.changed }
        let result = try LabCloudAPI.object(data)
        let info = result["usage"] as? [String:Any]
        if provider == .openrouter, let cost = info?["cost"], !LabCloudAPI.isZeroCost(cost) {
            state.settings.select(nil)
            state.revision = UUID()
            try save(owner,state)
            throw LabCloudFailure.price
        }
        let response = Result { try LabCloudAPI.text(result) }
        if day == state.usage.started {
            if case .success = response {
                state.usage.completed += 1
                state.usage.lastModel = provider.title + " · " + model
            }
            // Providers can count tokens for partial answers too.
            if let input = info?["prompt_tokens"] as? Int, let output = info?["completion_tokens"] as? Int,
               (0...10_000_000).contains(input), (0...10_000_000).contains(output) {
                state.usage.measured += 1
                state.usage.input += input
                state.usage.output += output
            }
            try save(owner,state)
        }
        return try response.get()
    }
}

@MainActor final class LabCloudRun {
    fileprivate let owner: UUID
    fileprivate let provider: LabCloudProvider
    fileprivate let revision: UUID
    private let primary: String
    private let reserve: String?
    private var approved: UUID?
    private var alternate = false

    fileprivate init(owner: UUID, provider: LabCloudProvider, revision: UUID, primary: String, reserve: String?) {
        self.owner = owner
        self.provider = provider
        self.revision = revision
        self.primary = primary
        self.reserve = reserve
    }

    var modelID: String { "cloud:" + provider.rawValue + ":" + primary }
    var isCurrent: Bool { approved == nil && LabCloud.matches(owner,revision) }
    var label: String { provider.title + " · " + (alternate ? reserve ?? primary : primary) }
    var destination: String {
        let backup = reserve.map { "\nTilladt reserve hos samme tjeneste er " + $0 + "." } ?? ""
        let price = provider == .nvidia ? "Din NVIDIA-kvote kan blive brugt. Prisen er ukendt." :
            "Kun gratis modeller. OpenRouter videresender til en modeludbyder."
        return "\(label)\(backup)\n\(price)"
    }
    var consentText: String {
        destination + "\nDel beskeden og relevante uddrag fra opgaven, bilag og værktøjssvar. Godkendelsen gælder alle modelkald i denne kørsel."
    }

    func approve(taskID: UUID) {
        if approved == nil { approved = taskID }
    }

    func generate(taskID: UUID, prompt: String, rules: String, structured: Bool) async throws -> String {
        guard approved == taskID else { throw LabCloudFailure.denied }
        do {
            return try await LabCloud.generate(self,model:alternate ? reserve ?? primary : primary,
                                               prompt:prompt,rules:rules,structured:structured)
        } catch LabCloudFailure.unavailable {
            guard !alternate, let reserve else { throw LabCloudFailure.unavailable }
            try Task.checkCancellation()
            let answer = try await LabCloud.generate(self,model:reserve,prompt:prompt,rules:rules,structured:structured)
            alternate = true
            return answer
        }
    }
}
