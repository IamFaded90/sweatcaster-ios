import Foundation
import Dispatch
import Darwin
import os
import SwiftletCore

/// Caller validates the immutable QPack, pins the directory against deletion,
/// and holds the shared compute lease until this call returns.
public enum FlashMoEPhone {
    public enum Failure: Error {
        case invalidInput, memory, temperature, unavailable, truncated, malformed
    }

    private static func checkHeat(_ heat: ProcessInfo.ThermalState) throws {
        guard heat != .serious && heat != .critical else { throw Failure.temperature }
    }

    private static let log = Logger(subsystem: "FadedAI", category: "Swiftlet")

    // Swiftlet's pressure handler rebuilds the expert cache at 0.4 GiB.
    // Start there at the admission floor, spending only additional headroom
    // on cache slots up to the original 0.6 GiB ceiling.
    public static let minimumMiB: UInt64 = 3072
    private static func expertCacheGiB(availableBytes: UInt64) throws -> Double {
        let floor = minimumMiB * 1_048_576
        guard availableBytes >= floor else { throw Failure.memory }
        return min(0.6, 0.4 + Double(availableBytes - floor) / 1_073_741_824)
    }

    public static func stream(modelDir: URL, messages: [[String: String]], maxTokens: Int,
                              onReady: @escaping @Sendable () async -> Void,
                              onText: @escaping @Sendable (String) -> Void) async throws -> String {
        try Task.checkCancellation()
        guard modelDir.isFileURL,
              FileManager.default.fileExists(atPath: modelDir.appendingPathComponent("packed_experts/layout.json").path),
              (1...2048).contains(maxTokens), messages.last?["role"] == "user",
              messages.count <= 64,
              messages.allSatisfy({ ["system","user","assistant"].contains($0["role"] ?? "") && $0["content"] != nil }),
              messages.reduce(0, { $0 + ($1["content"]?.utf8.count ?? 0) }) <= 16384
        else { throw Failure.invalidInput }
        let control = GenerationCancellation()
        // An independent stream consumer drains cooperative cancellation before
        // returning the lease. Simply cancelling AsyncStream can return early.
        return try await withTaskCancellationHandler(operation: {
            let worker = Task.detached(priority: .userInitiated) { () throws -> String in
                guard !control.isCancelled else { throw CancellationError() }
                try checkHeat(ProcessInfo.processInfo.thermalState)
                // A critical event during tokenizer/Metal setup must also prevent
                // prefill. Keep draining Swiftlet before releasing the compute lease.
                let critical = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .global())
                critical.setEventHandler { control.cancel() }
                critical.activate()
                defer { critical.cancel() }
                let started = ProcessInfo.processInfo.systemUptime
                let budget = try expertCacheGiB(availableBytes: UInt64(os_proc_available_memory()))
                guard !control.isCancelled else { throw Failure.memory }
                let runtime = try await SwiftletSession(modelDir: modelDir, retainAllLayers: false, cacheBudgetGB: budget)
                guard runtime.usesGPU else { throw Failure.unavailable }
                guard !control.isCancelled else { throw Failure.memory }
                let loadTime = ProcessInfo.processInfo.systemUptime - started
                var lowestAvailable = UInt64(os_proc_available_memory())
                defer {
                    // Counts and sampled headroom only. No prompts, answers or file paths.
                    let m = runtime.lastMetrics
                    let sampledMiB = lowestAvailable / 1_048_576
                    log.debug("Swiftlet initialCacheLimitMiB=\(Int(budget * 1024)) loadSeconds=\(loadTime) modelFirstTokenSeconds=\(m.timeToFirstToken) tokensPerSecond=\(m.tokensPerSecond) generated=\(m.generatedTokens) minSampledHeadroomMiB=\(sampledMiB)")
                }
                let pressure = DispatchSource.makeMemoryPressureSource(eventMask: .warning, queue: .global())
                pressure.setEventHandler { [weak runtime] in runtime?.handleMemoryPressure() }
                pressure.activate()
                defer { pressure.cancel() }
                await onReady()
                guard !control.isCancelled else { throw Failure.memory }
                // Loading and the readiness callback can take several seconds.
                try checkHeat(ProcessInfo.processInfo.thermalState)
                // Swiftlet closes the empty thinking block for Qwen3.6 in
                // freshPromptIds. Never forward a generated control tag.
                var answer = ""
                var options = SwiftletSession.GenerationOptions()
                options.minNew = 0
                var failure: Failure?
                do {
                    for try await delta in runtime.streamChat(messages: messages, maxNew: maxTokens,
                                                           options: options, cancellation: control) {
                        if control.isCancelled { continue }
                        if ProcessInfo.processInfo.thermalState == .critical {
                            failure = .temperature
                            control.cancel()
                            continue
                        }
                        lowestAvailable = min(lowestAvailable, UInt64(os_proc_available_memory()))
                        // Only the new text and the end of the last delta can
                        // introduce a control tag. Retain the overlap even when
                        // the tokenizer splits a tag into several small deltas.
                        let overlap = String(decoding: answer.utf8.suffix(12), as: UTF8.self)
                        let lowered = (overlap + delta).lowercased()
                        answer += delta
                        if ["<think", "</think", "<|", "<tool_call"].contains(where: lowered.contains) {
                            failure = .malformed
                            control.cancel()
                        } else if !lowered.suffix(12).contains("<") {
                            onText(answer)
                        }
                    }
                } catch {
                    if let failure { throw failure }
                    if control.isCancelled { throw Failure.memory }
                    throw error
                }
                if let failure { throw failure }
                if control.isCancelled { throw Failure.memory }
                if runtime.lastMetrics.finishReason == .length { throw Failure.truncated }
                guard runtime.lastMetrics.finishReason == .stop,
                      !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.malformed }
                onText(answer)
                return answer
            }
            let result = await worker.result
            try Task.checkCancellation()
            return try result.get()
        }, onCancel: { control.cancel() })
    }
}
