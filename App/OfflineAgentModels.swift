import Foundation

enum OfflineAgentModels {
    // Non-thinking instruct model: reasoning does not consume the mobile reply budget.
    static let chat = GGUFHub.File(repository: "unsloth/Qwen3-4B-Instruct-2507-GGUF",
        revision: "a06e946bb6b655725eafa393f4a9745d460374c9",
        name: "Qwen3-4B-Instruct-2507-Q4_K_M.gguf", bytes: 2_497_281_120,
        sha256: "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597")

    static func matches(_ model: GGUFPhoneModel) -> Bool {
        model.url.lastPathComponent == chat.name && model.bytes == chat.bytes
    }
    static var installedChat: GGUFPhoneModel? { GGUFPhoneModel.installed.first(where: matches) }
}

extension PhoneModels {
    @MainActor static func readyTextModel(for agentID: UUID) -> String {
        readyTextModels(for: [agentID])[agentID] ?? ""
    }

    /// Only share file checks within this synchronous request. A later approval
    /// must observe a model that was removed, replaced or disabled in between.
    @MainActor static func readyTextModels(for agentIDs: [UUID]) -> [UUID: String] {
        guard !agentIDs.isEmpty else { return [:] }
        let defaults = UserDefaults.standard
        var readiness = [String: Bool]()
        func ready(_ id: String) -> Bool {
            if let value = readiness[id] { return value }
            let value = isReady(id)
            readiness[id] = value
            return value
        }
        let preferred = defaults.string(forKey: selectionKey) ?? ""
        var fallback: String?
        var models = [UUID: String]()
        for owner in agentIDs {
            if let id = defaults.string(forKey: agentModelKey(owner)), !id.isEmpty, ready(id) {
                models[owner] = selectionID(for: id)
                continue
            }
            if fallback == nil {
                if !preferred.isEmpty, ready(preferred) {
                    fallback = selectionID(for: preferred)
                } else {
                    fallback = textOptions.first { ready($0.id) }?.id ?? ""
                }
            }
            if let fallback, !fallback.isEmpty { models[owner] = fallback }
        }
        return models
    }

    @MainActor static func preferredVisionModel(preferred: String? = nil) -> String? {
        OfflineAgentPolicy.visionModel(preferred: preferred, candidates: readyVisionModelIDs.map {
            .init(id: $0, requiredMiB: minimumMemory(for: $0))
        }, availableMiB: LocalCompute.headroom / 1_048_576)
    }
}
