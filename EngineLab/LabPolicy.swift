import Foundation
import PhoneAgentCore

/// The lab ranks already imported GGUF files only. Selection never grants
/// tool access, transfers prior turns or changes a task's original model.
@MainActor enum LabPolicy {
    private enum Role: String, Codable, CaseIterable {
        case chat = "Chat", language = "Sprog", source = "Bilag", task = "Opgaver"
    }

    /// As in PhoneSpecialistRouter, a vote is keyed by a stable event.
    /// No prompt, response, file name, account, timing or device ID is saved.
    private struct Vote: Codable {
        let task: UUID
        let model: UUID
        let role: Role
        let positive: Bool
    }
    private static let key = "engineLab.explicitVotes.v1"

    private static func votes() -> [Vote] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let entries = try? JSONDecoder().decode([Vote].self, from: data) else { return [] }
        return Array(entries.suffix(200))
    }

    private static func save(_ entries: [Vote]) {
        guard !entries.isEmpty else { reset(); return }
        if let data = try? JSONEncoder().encode(Array(entries.suffix(200))) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func role(_ question: String, source: Bool) -> Role {
        if source { return .source }
        if AgentIntent.needsSavedArtifact(question) || AgentIntent.needsEvidence(question) { return .task }
        if AgentLanguage.instructions(for: question, base: "", structured: false) != nil { return .language }
        return AgentChatIntent.classify(question, hasSharedMaterial: false) == .conversation ? .chat : .task
    }

    static func rate(_ item: AgentRecord, positive: Bool) {
        guard item.state == .completed, !item.answer.isEmpty,
              item.model.hasPrefix(GGUFPhoneModel.prefix),
              let model = UUID(uuidString: String(item.model.dropFirst(GGUFPhoneModel.prefix.count))) else { return }
        var entries = votes().filter { $0.task != item.id }
        entries.append(Vote(task: item.id, model: model,
                            role: role(item.goal, source: item.hasSharedFile == true),
                            positive: positive))
        save(entries)
    }

    static func reset() { UserDefaults.standard.removeObject(forKey: key) }
    static func forget(task id: UUID) { save(votes().filter { $0.task != id }) }
    static func forget(model: GGUFPhoneModel) { save(votes().filter { $0.model != model.uuid }) }

    static func summary(_ model: GGUFPhoneModel) -> String {
        let entries = votes().filter { $0.model == model.uuid }
        let labels = Role.allCases.compactMap { role -> String? in
            let group = entries.filter { $0.role == role }
            guard !group.isEmpty else { return nil }
            return "\(role.rawValue) \(group.filter(\.positive).count)/\(group.count)"
        }
        return labels.isEmpty ? "Ingen vurderinger" : "Dine positive vurderinger · " + labels.joined(separator: " · ")
    }

    static func pick(_ question: String, source: Bool, models: [GGUFPhoneModel]) -> GGUFPhoneModel? {
        let purpose = role(question, source: source)
        let task = purpose == .task || purpose == .source
        let available = LocalCompute.headroom
        let physical = ProcessInfo.processInfo.physicalMemory
        let entries = votes().filter { $0.role == purpose }
        var winner: GGUFPhoneModel?
        var best = -Double.infinity
        for model in models where model.bytes > 0 {
            let required = GGUFPhoneRuntime.routingMiB(for: model, taskMode: task) * 1_048_576
            let fit = PhoneMemoryBudget.assess(required: required, physical: physical, available: available).fit
            guard fit != .unavailable else { continue }
            let data = entries.filter { $0.model == model.uuid }
            // Shrink tiny samples toward neutral. The previous lab comparison
            // supplies only a weak prior, never a personal rating.
            let balance = data.reduce(0) { $0 + ($1.positive ? 1 : -1) }
            var score = Double(balance) / Double(data.count + 4)
            let file = model.url.lastPathComponent
            if PhoneMemoryBudget.Hauhau9B.matches(filename: file, bytes: model.bytes) {
                score += task ? 0.08 : 0.02
            } else if PhoneMemoryBudget.CompactQwen9B.isXXS(filename: file, bytes: model.bytes) {
                score += task ? 0.05 : 0.08
            }
            if fit == .tight { score -= 0.12 }
            if score > best || (score == best && model.bytes < (winner?.bytes ?? Int64.max)) {
                winner = model
                best = score
            }
        }
        return winner
    }

    /// The runtime still checks actual templated input, context and thermal
    /// limits. Never lower a structured response below the known JSON budget.
    static func limit(_ model: GGUFPhoneModel, structured: Bool) -> Int32 {
        if structured { return PhoneMemoryBudget.CompactQwen9B.taskReplyTokens }
        if PhoneMemoryBudget.Hauhau9B.matches(filename: model.url.lastPathComponent, bytes: model.bytes) {
            let context = PhoneMemoryBudget.Hauhau9B.contextLimit(available: LocalCompute.headroom, task: false, q8: false)
            return (context ?? 0) >= 2048 ? 512 : 320
        }
        return model.usesCompactQwenProfile ? 384 : 320
    }
}
