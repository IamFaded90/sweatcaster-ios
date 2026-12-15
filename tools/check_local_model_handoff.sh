#!/bin/sh
# Use a read-only /src mount and temporary working files. The scheduler,
# reservation policy and weight owner are production Swift. Darwin warning,
# headroom, thermal state, native model and media releases are fixtures.
set -eu
check_dir=$(mktemp -d /tmp/faded-handoff.XXXXXX)
cd "$check_dir"
trap 'rm -f -- Main.swift check; rmdir "$check_dir"' EXIT
cat > Main.swift <<'SWIFT'
import Foundation
enum UIApplication { static let didReceiveMemoryWarningNotification = Notification.Name("memoryWarning") }
extension Notification.Name {
    static let NSProcessInfoPowerStateDidChange = Self("power")
    static let localModelLoadState = Self("load")
    static let localModelReloaded = Self("reloaded")
}
extension ProcessInfo {
    enum Thermal { case nominal, serious, critical }
    var thermalState: Thermal { .nominal }
    var isLowPowerModeEnabled: Bool { false }
    static let thermalStateDidChangeNotification = Notification.Name("heat")
}
enum AgentVoiceDownload {
    @MainActor static var releases = 0
    @MainActor static func releaseSynthesisResources() async { precondition(LocalCompute.isRunning); releases += 1 }
}
actor PhoneSongEngine {
    static let shared = PhoneSongEngine()
    private(set) var releases = 0
    func prepareMemory() throws { releases += 1 }
}
struct GGUFPhoneModel: Sendable { var memoryEstimateMiB: UInt64 }
enum GGUFPhoneRuntime {
    final class Sample: Sendable {}
    static let key = PhoneWeightIdentity(url: URL(fileURLWithPath:"/x/Qwen3.5-9B-UD-IQ3_XXS.gguf"),bytes:4_016_235_744,volume:0,inode:0,modified:Date())!
    static let cache = PhoneWeightCache<Sample>()
    static func releaseIdleWeights() { cache.clear() }
    static func minimumMiB(for model: GGUFPhoneModel?, cold: UInt64) -> UInt64 {
        cache.minimumMiB(for:model != nil ? key:nil,cold:cold,available:LocalCompute.headroom)
    }
}
enum AppDiagnostics {
    static func recordLowMemory(requiredMiB:UInt64, availableBytes:UInt64, footprintBytes:UInt64?) {}
}
func os_proc_available_memory()->UInt64 { 2_500 * 1_048_576 }
SWIFT
sed -n '/^enum LocalComputeError:/p' /src/App/RuntimeSupport.swift >> Main.swift
sed -n '/^@MainActor enum LocalCompute {/,/^    nonisolated static func footprint()/p' /src/App/RuntimeSupport.swift >> Main.swift
echo 'return nil } }' >> Main.swift
sed -n '/^struct PhoneWeightIdentity:/,/^enum GGUFPhoneRuntime {/p' /src/App/GGUFPhoneRuntime.swift | sed '$d' >> Main.swift
cat >> Main.swift <<'SWIFT'
@main struct Test {
    @MainActor static func main() async throws {
        typealias Runtime = GGUFPhoneRuntime
        let key = Runtime.key
        let cache = Runtime.cache
        let file = GGUFPhoneModel(memoryEstimateMiB:key.coldMiB)
        // Cold request cannot start under pressure.
        do {
            try await LocalCompute.run(minimumMiB:key.coldMiB,reuseGGUF:file) { () -> Void in fatalError("unexpected model start") }
            fatalError()
        } catch LocalComputeError.lowMemory { print("cold budget: PASS") }
        precondition(!LocalCompute.isRunning)
        cache.store(Runtime.Sample(),after:cache.take(for:key,available:.max),available:.max)
        let warm = try await LocalCompute.run(minimumMiB:key.coldMiB,reuseGGUF:file,prepare:LocalCompute.prepareForHeavyModel) {
            let item = cache.take(for:key,available:LocalCompute.headroom)
            guard let w = item.weights else { return false }
            cache.store(w,after:item,available:.max)
            return true
        }
        let count = await PhoneSongEngine.shared.releases
        precondition(warm && count==1 && AgentVoiceDownload.releases==1)
        print("warm reserve and prepare in-slot: PASS")
        do {
            try await LocalCompute.run(minimumMiB:key.coldMiB,reuseGGUF:file,prepare:{
                NotificationCenter.default.post(name:UIApplication.didReceiveMemoryWarningNotification, object:nil)
            }) { () -> Void in fatalError("unexpected model start") }
            fatalError()
        } catch LocalComputeError.lowMemory { print("memory warning during handover: PASS") }
        precondition(LocalCompute.lastMemoryFailure?.requiredMiB == key.coldMiB)
        cache.store(Runtime.Sample(),after:cache.take(for:key,available:.max),available:.max)
        do {
            try await LocalCompute.run(minimumMiB:1234,prepare:{
                precondition(cache.estimateMiB(for:key,cold:key.coldMiB,available:.max)==key.coldMiB)
                LocalCompute.stopAll()
            }) { () -> Void in fatalError("unexpected model start") }
            fatalError()
        } catch is CancellationError { print("eviction before media + stop during handover: PASS") }
        precondition(!LocalCompute.isRunning && LocalCompute.queuedCount==0)
        try await LocalCompute.releaseIdleModels()
        precondition(!LocalCompute.isRunning && AgentVoiceDownload.releases==2)
        print("recovery: PASS")
    }
}
SWIFT
swiftc -swift-version 5 -parse-as-library Main.swift /src/App/PhoneMemoryBudget.swift /src/App/LocalComputeQueue.swift -o check
./check
