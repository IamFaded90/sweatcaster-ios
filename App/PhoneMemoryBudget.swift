import Foundation

/// Cold-start heuristic adapted from PocketPal's useMemoryCheck.ts (MIT).
/// Keep the OS's current process allowance as a hard upper bound, even after a successful run.
enum PhoneMemoryBudget {
    /// Only the ordinary conversation and agent paths can opt in. Private
    /// chat, model tests and unscoped one-off calls keep no weight snapshot.
    static func allowsWeightReuse(taskMode: Bool, chatScope: Bool, chatDriver: Bool) -> Bool {
        taskMode || chatScope || chatDriver
    }

    enum RuntimePressure: Equatable {
        case memory, thermal

        static func stop(available: UInt64, criticalHeat: Bool) -> Self? {
            if criticalHeat { return .thermal }
            if available < CompactQwen9B.runtimeFloorBytes { return .memory }
            return nil
        }
    }

    // SwiftKilde/SelectedResources.IdleSessions: shorten retention rather
    // than weakening validation or changing provider on smaller devices.
    // The generation token in PhoneWeightCache invalidates older alarms.
    enum IdlePolicy: Equatable {
        case discard, brief, normal

        static func choose(available: UInt64, lowPower: Bool, hot: Bool) -> Self {
            let reserve = CompactQwen9B.overheadMiB * 1_048_576
            if hot || available < reserve { return .discard }
            if lowPower || available - reserve < 512 * 1_048_576 { return .brief }
            return .normal
        }
    }

    /// Exact GGUF filenames and byte counts published by Unsloth and Nace.
    /// The compact profile covers text only. Keep the generic budget for other files.
    enum CompactQwen9B {
        static let chatContext: UInt32 = 2_048
        static let taskContext: UInt32 = 3_072
        static let batchTokens: UInt32 = 64
        static let taskReplyTokens: Int32 = 512
        static let overheadMiB: UInt64 = 1_024
        static let runtimeFloorBytes: UInt64 = 128 * 1_048_576

        static func isXXS(filename: String, bytes: Int64) -> Bool {
            filename == "Qwen3.5-9B-UD-IQ3_XXS.gguf" && bytes == 4_016_235_744
        }

        /// Fit the native allocation only after the actual template and input
        /// have been tokenized. Never shorten the answer or raise the ceiling.
        static func fittedContext(input: Int32, reply: Int32, task: Bool) -> UInt32? {
            let ceiling = task ? taskContext : chatContext
            guard input > 0, reply > 0, reply <= Int32(ceiling),
                  input <= Int32(ceiling) - reply else { return nil }
            let used = UInt32(input + reply)
            return max(1_024, ((used + 255) / 256) * 256)
        }

        /// The separate hard stop at runtimeFloorBytes still applies. These
        /// smaller prefill chunks never grant a discount on the cold budget.
        static func prefillBatch(available: UInt64, lowPower: Bool, hot: Bool) -> UInt32 {
            if hot || available < 512 * 1_048_576 { return 16 }
            if lowPower || available < overheadMiB * 1_048_576 { return 32 }
            return batchTokens
        }

        static func temperature(structured: Bool) -> Float { structured ? 0.2 : 0.7 }

        static func matches(filename: String, bytes: Int64) -> Bool {
            switch filename {
            case "Qwen3.5-9B-UD-IQ3_XXS.gguf": isXXS(filename: filename, bytes: bytes)
            case "Qwen3.5-9B-UD-Q3_K_XL.gguf": bytes == 5_053_834_464
            case "Qwen3.5-9B-Q3_K_XL.gguf": bytes == 4_707_765_088
            case "Qwen3.5-9B-IQ3_M.gguf": bytes == 4_396_506_976
            default: false
            }
        }
    }

    static func ggufRequiredMiB(bytes: Int64, filename: String? = nil, taskMode: Bool = false) -> UInt64 {
        guard bytes > 0 else { return 0 }
        if let filename, CompactQwen9B.matches(filename: filename, bytes: bytes) {
            // Reserve the entire file plus estimated context, scratch space and headroom.
            // This estimate is shared by compact chat and compact tool calls.
            return UInt64((bytes + 1_048_575) / 1_048_576) + CompactQwen9B.overheadMiB
        }
        let base = UInt64((Double(bytes) * 1.25 / 1_048_576).rounded(.up)) + 420
        return taskMode ? base + 1_024 : base
    }

    static func insufficientMemoryMessage(model: String, requiredMiB: UInt64, availableBytes: UInt64) -> String {
        "\(model) kunne ikke starte. Appens RAM-estimat er \(requiredMiB) MiB; iPhone giver lige nu \(availableBytes / 1_048_576) MiB ledigt råderum. "
            + "Stop andre lokale AI-opgaver, eller vælg en mindre model eller PC. Modellen er stadig hentet, og dit modelvalg er bevaret."
    }

    enum Fit: Equatable { case comfortable, tight, unavailable }

    struct Assessment {
        let fit: Fit
        let recommendedBytes: UInt64

        var explanation: String {
            switch fit {
            case .comfortable: "Ser ud til at passe · prøv modellens test før brug"
            case .tight: "Tæt på hukommelsesgrænsen · en mindre model anbefales"
            case .unavailable: "For lidt ledig hukommelse lige nu · vælg en mindre model eller PC"
            }
        }
    }

    static func assess(required: UInt64, physical: UInt64, available: UInt64) -> Assessment {
        let reserved = physical > 1_200_000_000 ? physical - 1_200_000_000 : 0
        let conservative = min(UInt64(Double(physical) * 0.6), reserved)
        let recommended = min(conservative, available)
        let fit: Fit = required == 0 || required > min(physical, available) ? .unavailable
            : required <= recommended ? .comfortable : .tight
        return Assessment(fit: fit, recommendedBytes: recommended)
    }

    @MainActor static func assess(_ model: GGUFPhoneModel) -> Assessment {
        assess(required: model.memoryEstimateMiB * 1_048_576,
               physical: ProcessInfo.processInfo.physicalMemory, available: LocalCompute.headroom)
    }
}
