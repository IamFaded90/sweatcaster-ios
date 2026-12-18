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

        static func choose(available: UInt64, lowPower: Bool, hot: Bool,
                           reserveMiB: UInt64 = CompactQwen9B.overheadMiB) -> Self {
            let reserve = reserveMiB * 1_048_576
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

    /// Swift adaptation of Off Grid Mobile's llmHelpers.getGpuLayersForDevice
    /// and llmSafetyChecks.resolveSafeContext (MIT, docs/OffGridToolRouter-LICENSE.txt).
    /// Use the process allowance, not device-wide free RAM. No forced load.
    enum Hauhau9B {
        // Keep this Foundation-only policy usable by the model handoff checks.
        // A test binds these exact identifiers to the curated release.
        static let filename = "Qwen3.5-9B-Uncensored-HauhauCS-Aggressive-Q4_K_M.gguf"
        static let bytes: Int64 = 5_627_044_224
        static let mib: UInt64 = 1_048_576
        static let weightsMiB = (UInt64(bytes) + mib - 1) / mib
        static func matches(filename: String, bytes: Int64) -> Bool {
            filename == Self.filename && bytes == Self.bytes
        }

        // Header of the pinned Q4_K_M: 32 blocks, full attention every
        // fourth block, 4 KV heads, 256 dimensions per key and value.
        // Keep the entire mapped file in the admission cost. The scratch
        // reserve (graph, recurrent state, small batch and OS margin) is a
        // heuristic to verify on-device. Q8 blocks hold 32 values + one scale.
        private static let scratchMiB: UInt64 = 448
        static func workingMiB(context: UInt32, q8: Bool) -> UInt64 {
            let elements = UInt64(context) * 8 * 4 * 256 * 2
            let cache = q8 ? ((elements + 31) / 32) * 34 : elements * 2
            return scratchMiB + (cache + mib - 1) / mib
        }
        // Both cold and warm gates reserve enough for 3K even on the
        // non-quantized path. A larger context needs fresh free headroom.
        static let reserveMiB = workingMiB(context: 3_072, q8: false)
        static let coldMiB = weightsMiB + reserveMiB

        static func gpuLayers(available: UInt64, physical: UInt64, supported: Bool) -> Int32 {
            guard supported, physical > 4 * 1_073_741_824 else { return 0 }
            // Off Grid reserves 1.6 GiB before estimating the portion on
            // Metal. Scale the model's real block count, not a nominal 99.
            let metalReserve: UInt64 = 1_717_986_919
            guard available > metalReserve else { return 0 }
            let budget = available - metalReserve
            if budget >= UInt64(bytes) { return 33 } // includes output
            return Int32(32 * budget / UInt64(bytes))
        }

        static func contextLimit(available: UInt64, task: Bool, q8: Bool) -> UInt32? {
            // Reserve enough for the scratch buffers before even the minimum
            // window. Never begin a generation with an overcommitted plan.
            let allowed = available / mib
            let sizes: [UInt32] = task ? [8_192, 6_144, 4_096, 3_072, 2_048, 1_024] : [2_048, 1_024]
            return sizes.first { workingMiB(context: $0, q8: q8) <= allowed }
        }
        static func fittedContext(input: Int32, reply: Int32, limit: UInt32) -> UInt32? {
            guard input > 0, reply > 0, limit <= 8_192, limit >= 1_024,
                  input <= Int32(limit), reply <= Int32(limit) - input else { return nil }
            let capacity = max(1_024, ((UInt32(input + reply) + 255) / 256) * 256)
            return capacity <= limit ? capacity : nil
        }

        static func canRetry(usedRetry: Bool, hasOutput: Bool, available: UInt64,
                             context: UInt32, criticalHeat: Bool, cancelled: Bool) -> Bool {
            !usedRetry && !hasOutput && !cancelled && !criticalHeat && context >= 1_024 && context <= 8_192 &&
                available / mib >= workingMiB(context: context, q8: false)
        }
    }

    static func ggufRequiredMiB(bytes: Int64, filename: String? = nil, taskMode: Bool = false) -> UInt64 {
        guard bytes > 0 else { return 0 }
        if let filename, Hauhau9B.matches(filename: filename, bytes: bytes) { return Hauhau9B.coldMiB }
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
