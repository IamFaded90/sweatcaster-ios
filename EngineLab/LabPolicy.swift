import Foundation
import PhoneAgentCore

/// Rank installed local models without changing the execution destination. Selection never grants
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
        var owner: UUID? = nil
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
        guard item.eligibleForModelFeedback, !item.answer.isEmpty, item.cloudProvider == nil else { return }
        let model: UUID
        #if canImport(UIKit)
        if let installed = LabMoEPack.chatModels.first(where: { $0.id == item.model }) {
            model = installed.uuid
        } else { return }
        #else
        guard item.model.hasPrefix(GGUFPhoneModel.prefix),
              let id = UUID(uuidString: String(item.model.dropFirst(GGUFPhoneModel.prefix.count))) else { return }
        model = id
        #endif
        var entries = votes().filter { $0.task != item.id }
        entries.append(Vote(task: item.id, model: model,
                            role: role(item.goal, source: item.hasSharedFile == true),
                            positive: positive, owner: item.owner))
        save(entries)
    }

    static func reset() { UserDefaults.standard.removeObject(forKey: key) }
    static func forget(task id: UUID) { save(votes().filter { $0.task != id }) }
    static func forget(model: GGUFPhoneModel) { save(votes().filter { $0.model != model.uuid }) }

    static func summary(_ model: GGUFPhoneModel, owner: UUID) -> String {
        let entries = votes().filter { $0.owner == owner && $0.model == model.uuid }
        let labels = Role.allCases.compactMap { role -> String? in
            let group = entries.filter { $0.role == role }
            guard !group.isEmpty else { return nil }
            return "\(role.rawValue) \(group.filter(\.positive).count)/\(group.count)"
        }
        return labels.isEmpty ? "Ingen vurderinger" : "Dine positive vurderinger · " + labels.joined(separator: " · ")
    }

    static func pick(_ question: String, source: Bool, owner: UUID, models: [GGUFPhoneModel]) -> GGUFPhoneModel? {
        let purpose = role(question, source: source)
        let task = purpose == .task || purpose == .source
        let available = LocalCompute.headroom
        let physical = ProcessInfo.processInfo.physicalMemory
        let entries = votes().filter { $0.owner == owner && $0.role == purpose }
        var winner: GGUFPhoneModel?
        var best = -Double.infinity
        for model in models where model.bytes > 0 {
            let required: UInt64
            #if canImport(UIKit)
            if model.format == .swiftletHeretic35 {
                guard question.utf8.count <= 16384, LabMoEPack.complete(model.url),
                      ProcessInfo.processInfo.thermalState == .nominal || ProcessInfo.processInfo.thermalState == .fair else { continue }
                required = model.requiredMemoryMiB(taskMode: task) * 1_048_576
            } else {
                required = GGUFPhoneRuntime.routingMiB(for: model, taskMode: task) * 1_048_576
            }
            #else
            required = GGUFPhoneRuntime.routingMiB(for: model, taskMode: task) * 1_048_576
            #endif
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
            #if canImport(UIKit)
            let engine = LabMetrics.engine(model)
            // Measurements identify a runtime family, not a file or bot.
            if engine != .gguf && models.filter({ LabMetrics.engine($0) == engine }).count == 1 {
                let recent = LabMetrics.shared.rows.filter { $0.engine == engine }
                score -= LabRuntimeCost.penalty(recent, savingPower:ProcessInfo.processInfo.isLowPowerModeEnabled)
            }
            #endif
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

enum LabAttention: Int {
    case uncertain, approval, blocked, incomplete, paused, followUp

    static func classify(uncertain: Bool, approval: Bool, blocked: Bool, incomplete: Bool, paused: Bool, due: Bool = false) -> Self? {
        if uncertain { return .uncertain }
        if approval { return .approval }
        if blocked { return .blocked }
        if incomplete { return .incomplete }
        if paused { return .paused }
        return due ? .followUp : nil
    }
    var title: String {
        switch self {
        case .uncertain: return "Tjek om handlingen gik igennem"
        case .approval: return "En handling venter på dit svar"
        case .blocked: return "En opgave kræver din hjælp"
        case .incomplete: return "Et resultat mangler bekræftelse"
        case .paused: return "En opgave er sat på pause"
        case .followUp: return "Det er tid til at følge op"
        }
    }
}

extension AgentRecord {
    var eligibleForModelFeedback: Bool {
        deliveryGap == nil && !executing
    }

    var safeHistoryResult: Bool {
        eligibleForModelFeedback && deliveryEvidence == nil && verifiedPlanProgress == nil
    }

    // A verified action alone is not proof of the requested delivery.
    var deliveryGap: String? {
        if hasUncertainChange { return "Tjek den sidste handling, før du prøver igen." }
        if pending != nil { return "Et trin venter stadig på dig." }
        guard state == .completed else { return "Opgaven er ikke afsluttet." }
        if let plan = verifiedPlanProgress, plan.done < plan.total {
            return "Kun \(plan.done) af \(plan.total) plantrin er bekræftet."
        }
        if requiresArtifact == true {
            guard let id = deliveredDocumentID, !deletedResults.contains(id),
                  currentReceipts.contains(where: { $0.id == id && $0.tool == "document_create" && $0.verified })
            else { return "Det ønskede dokument er ikke bekræftet." }
        }
        if (requiresEvidence || deliveryEvidence != nil || !currentReceipts.isEmpty) && !resultsChecked {
            return "Hele svaret kunne ikke bekræftes. Se de enkelte trin."
        }
        return nil
    }
}

// Small bounded tie-breaker. User ratings and hard memory limits still take precedence.
enum LabRuntimeCost {
    static func penalty(_ samples: [LabObservation], savingPower: Bool) -> Double {
        let recent = samples.filter {
            switch $0.code {
            case .ok, .memory, .heat, .pressure: return true
            default: return false
            }
        }.prefix(5)
        guard recent.count >= 3 else { return 0 }
        let stressed = recent.filter { $0.code != .ok || $0.warnings > 0 }.count
        let times = recent.compactMap { $0.code == .ok ? $0.firstTokenMS : nil }.sorted()
        let slow = times.count >= 3 && times[times.count / 2] > 6000
        return min(0.16, Double(stressed) * 0.04 + (slow ? (savingPower ? 0.08 : 0.03) : 0))
    }
}

enum LabLocalRetry {
    static func allowed(auto: Bool, local: Bool, fresh: Bool, history: Bool,
                        untouched: Bool, cancelled: Bool) -> Bool {
        auto && local && fresh && !history && untouched && !cancelled
    }
}
