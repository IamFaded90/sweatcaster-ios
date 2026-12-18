import ChatterboxCoreML
public typealias LabDanishWeight = RoestWeight
import CoreML
import Foundation
import PerthCoreML

public enum CloneRuntime {
    public static func modelDirectory(root: URL, turbo: Bool = false) -> URL {
        ModelRepository.downloadDirectory(hfHome: root, repoId: turbo ? ModelRepository.defaultRepoId : ModelRepository.defaultMultilingualRepoId)
    }
    public static func watermarkDirectory(root: URL) -> URL {
        ModelRepository.downloadDirectory(hfHome: root, repoId: ModelRepository.perthRepoId)
    }
    /// Explicit installation only. Normal synthesis never calls the Hub.
    public static func download(root: URL, turbo: Bool = false, progress: @escaping @Sendable (Double) -> Void) async throws -> [String: Int] {
        let packs = [(turbo ? ModelRepository.defaultRepoId : ModelRepository.defaultMultilingualRepoId, turbo ? ModelRepository.Variant.turbo.runtimeGlobs : ModelRepository.Variant.multilingual.runtimeGlobs),
                     (ModelRepository.perthRepoId, ModelRepository.perthGlobs)]
        var installed: [String: Int] = [:]
        for (index, (repo, globs)) in packs.enumerated() {
            try Task.checkCancellation()
            guard let remote = await ModelRepository.remoteManifest(repoId: repo), !remote.isEmpty else { throw URLError(.cannotLoadFromNetwork) }
            // Validate remote filenames before either disk inspection or the SDK transfer.
            guard remote.keys.allSatisfy({ path in
                !path.isEmpty && path.utf8.count <= 1024 && path.rangeOfCharacter(from: .controlCharacters) == nil &&
                !path.contains("\\") && !path.contains(":") &&
                path.split(separator: "/", omittingEmptySubsequences: false)
                    .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
            }) else { throw URLError(.cannotParseResponse) }
            let expected = remote.filter { path, size in size > 0 && globs.contains { glob in
                if let star = glob.firstIndex(of: "*") { return path.hasPrefix(String(glob[..<star])) }
                return path == glob
            } }
            guard !expected.isEmpty, expected.count <= 1_000 else { throw URLError(.cannotParseResponse) }
            // Resolve the existing root first. On iOS /var is a symlink, and
            // a new model file may not exist yet when disk space is checked.
            let resolvedRoot = root.resolvingSymlinksInPath()
            let target = ModelRepository.downloadDirectory(hfHome: resolvedRoot, repoId: repo)
            let prefix = resolvedRoot.path + "/"
            let needed = try expected.reduce(Int64(0)) { total, entry in
                guard target.appendingPathComponent(entry.key).resolvingSymlinksInPath().path.hasPrefix(prefix)
                    else { throw URLError(.cannotParseResponse) }
                let size = (try? target.appendingPathComponent(entry.key).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let (next, overflow) = total.addingReportingOverflow(Int64(size == entry.value ? 0 : entry.value))
                guard !overflow, next <= Int64.max - 128_000_000 else { throw URLError(.cannotParseResponse) }
                return next
            }
            let available = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
            if let available, available < needed + 128_000_000 { throw CocoaError(.fileWriteOutOfSpace) }
            let result = try await ModelRepository.download(repoId: repo, hfHome: root, matching: globs, manifest: remote) { fraction in
                progress(index == 0 ? min(0.96, fraction * 0.96) : 0.96 + min(0.04, fraction * 0.04))
            }
            try Task.checkCancellation()
            guard result.stillStale.isEmpty, !result.isPartiallyApplied else { throw URLError(.cannotDecodeContentData) }
            for (path, size) in expected {
                let url = result.directory.appendingPathComponent(path).resolvingSymlinksInPath()
                guard url.path.hasPrefix(prefix), (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == size else { throw URLError(.cannotDecodeContentData) }
                installed[String(url.path.dropFirst(prefix.count))] = size
            }
        }
        try Task.checkCancellation()
        progress(1); return installed
    }
}

/// Serial ownership of synthesis; model unloading never removes saved voices.
public actor CloneVoiceEngine {
    public static let shared = CloneVoiceEngine()
    private var model: ChatterboxCoreMLModel?
    private var cachedDirectory: URL?
    private var idle: Task<Void, Never>?
    public func unload() { idle?.cancel(); idle = nil; model = nil; cachedDirectory = nil }
    public func clone(reference: URL, root: URL, output: URL) async throws {
        unload(); try Task.checkCancellation()
        let cloner = try await VoiceCloner(modelDirectory: CloneRuntime.modelDirectory(root: root))
        try Task.checkCancellation(); try cloner.cloneVoice(from: reference, to: output)
        try Task.checkCancellation()
    }
    public func samples(text: String, voice: URL, root: URL, language: String, style: String? = nil) async throws -> [Float] {
        try Task.checkCancellation(); idle?.cancel()
        let roest = language == "da" ? RoestWeight(rawValue:style ?? "") : nil
        let turbo = (style == "Turbo" && language == "en") || roest == .small
        let directory = CloneRuntime.modelDirectory(root: root, turbo: turbo)
        let identity = roest?.file ?? directory
        if model == nil || cachedDirectory != identity {
            model = nil; cachedDirectory = nil
            // Load an installed watermark directly: no automatic network fallback.
            let mark = try PerthWatermarker(modelDirectory: CloneRuntime.watermarkDirectory(root: root), computeUnits: .cpuAndNeuralEngine)
            model = try await ChatterboxCoreMLModel.load(from: directory, roest: roest?.file, watermarker: PerthWatermark(watermarker: mark))
            cachedDirectory = identity
        }
        guard let model, model.loadedVariant == (turbo ? .turbo : .multilingual) else { throw URLError(.cannotDecodeContentData) }
        defer { idle = Task { do { try await Task.sleep(for: .seconds(15)) } catch { return }; unload() } }
        let options: GenerationOptions
        switch style {
        case "Turbo" where turbo, "Røst 350M": options = GenerationOptions(maxTokens:700)
        case "Rolig": options = .multilingual(language: language, exaggeration: 0.5, cfgWeight: 0.35, maxTokens: 700)
        case "Livlig": options = .multilingual(language: language, exaggeration: 1.6, cfgWeight: 0.5, maxTokens: 700)
        default: options = .multilingual(language: language, maxTokens: 700)
        }
        var samples: [Float] = []
        for try await chunk in model.generateStream(text, voice: voice, options: options) {
            try Task.checkCancellation()
            guard samples.count + chunk.samples.count <= 24_000 * 180 else { throw URLError(.dataLengthExceedsMaximum) }
            samples.append(contentsOf: chunk.samples)
        }
        return samples
    }
}
