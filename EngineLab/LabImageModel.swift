import Foundation
import CryptoKit
import UIKit
import MediaGenerationKit

enum LabImageModel: String, CaseIterable {
    case flux = "FLUX.2 Klein 4B"
    case sd = "Stable Diffusion 1.5"

    typealias File = (name:String, size:Int64, digest:String)
    var files: [File] {
        switch self {
        case .sd: return [
            ("sd_v1.5_f16.ckpt", 1_721_266_176, "bf867591702e4c5d86cb126a3601d7e494180cce956b8dfaf90e5093d2e7c0f6"),
            ("clip_vit_l14_f16.ckpt", 246_517_760, "809bfd12c8d4b3d79c14e850b99130a70854f6fd8dedcacdf429417c02fa3007"),
            ("vae_ft_mse_840000_f16.ckpt", 167_538_688, "3b35514e11dd2b913e0579089babc1dfbd36589a77044c2e9b8065187e2f4154")
        ]
        case .flux: return [
            ("flux_2_klein_4b_q8p.ckpt", 4_039_196_672, "430ba0f94ee0851a7f95c1383527f931afa6219898a51c5aa8e37979e9e4c86a"),
            ("qwen_3_4b_q8p.ckpt", 4_535_328_768, "a24e3f832917aafe7f6186e6dfb96ab19a4a0729cdf60a875b5da20024333350"),
            ("flux_2_vae_f16.ckpt", 168_534_016, "48369d4b1495aec3df0579591f4bf9c199a73cc288130df2359c4a173c5ae864")
        ]
        }
    }
    var folder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("PrivateImageModels").appendingPathComponent(self == .flux ? "flux" : "sd")
    }
    func present(_ file: File) -> Bool {
        let path = folder.appendingPathComponent(file.name).path
        let actual = try? FileManager.default.attributesOfItem(atPath:path)[.size] as? NSNumber
        return actual?.int64Value == file.size
    }
    var installed: Bool { files.allSatisfy(present) }

    func install(update:@escaping @MainActor (String)->Void) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let missing = files.filter { !present($0) }
        let free = try folder.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let free, free < missing.reduce(Int64(1_000_000_000), { $0 + $1.size }) { throw CocoaError(.fileWriteOutOfSpace) }
        for file in missing {
            try Task.checkCancellation()
            await update("Henter " + file.name)
            var req = URLRequest(url:URL(string:"https://static.libnnc.org/")!.appendingPathComponent(file.name))
            req.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
            let (tmp,response) = try await URLSession.shared.download(for:req)
            defer { try? fm.removeItem(at:tmp) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            await update("Kontrollerer " + file.name)
            let reader = try FileHandle(forReadingFrom:tmp)
            defer { try? reader.close() }
            var hash = SHA256()
            var size:Int64 = 0
            while let chunk = try autoreleasepool(invoking: { try reader.read(upToCount:1_048_576) }), !chunk.isEmpty {
                try Task.checkCancellation()
                hash.update(data:chunk)
                size += Int64(chunk.count)
            }
            guard size == file.size, hash.finalize().map({String(format:"%02x",$0)}).joined() == file.digest else { throw PhoneModelError.invalidBundle }
            let target = folder.appendingPathComponent(file.name)
            if fm.fileExists(atPath:target.path) { _ = try fm.replaceItemAt(target,withItemAt:tmp) }
            else { try fm.moveItem(at:tmp,to:target) }
        }
    }

    @MainActor func render(_ prompt:String, refs:[Data]) async throws -> UIImage {
        guard installed, refs.count <= (self == .flux ? 2 : 1) else { throw PhoneModelError.invalidBundle }
        try await LabVoiceGate.beginInference()
        defer { LabVoiceGate.endInference() }
        GGUFPhoneRuntime.releaseIdleWeights()
        guard LocalCompute.headroom >= UInt64(self == .flux ? 4096 : 2048)*1_048_576 else { throw LocalComputeError.lowMemory }
        guard ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { throw GGUFPhoneRuntime.Failure.thermalPressure }
        let roots = MediaGenerationEnvironment.default.externalUrls
        defer { MediaGenerationEnvironment.default.externalUrls = roots }
        var pipeline = try await MediaGenerationPipeline.fromPretrained(files[0].name,backend:.local(directory:folder.path))
        try Task.checkCancellation()
        pipeline.configuration.width = self == .flux ? 1024 : 512
        pipeline.configuration.height = pipeline.configuration.width
        pipeline.configuration.steps = self == .flux ? 4 : 16
        pipeline.configuration.seed = UInt32.random(in:0...UInt32.max)
        pipeline.configuration.seedMode = .scaleAlike
        pipeline.configuration.sampler = self == .flux ? .dDIMTrailing : .DPMPP2MAYS
        pipeline.configuration.guidanceScale = self == .flux ? 1 : 5
        pipeline.configuration.clipSkip = self == .flux ? 2 : 1
        pipeline.configuration.shift = self == .flux ? 3 : 1
        pipeline.configuration.strength = self == .sd && !refs.isEmpty ? 0.65 : 1
        pipeline.configuration.speedUpWithGuidanceEmbed = self == .flux
        pipeline.configuration.t5TextEncoder = self == .flux
        pipeline.configuration.batchCount = 1
        pipeline.configuration.batchSize = 1
        var inputs:[MediaGenerationPipeline.Input] = []
        if let first = refs.first { inputs.append(MediaGenerationPipeline.data(first)) }
        if refs.count == 2 { inputs.append(MediaGenerationPipeline.data(refs[1]).moodboard()) }
        let result = try await pipeline.generate(prompt:prompt,negativePrompt:"",inputs:inputs)
        try Task.checkCancellation()
        guard let first = result.first else { throw PhoneModelError.emptyResponse }
        return UIImage(first)
    }
}
