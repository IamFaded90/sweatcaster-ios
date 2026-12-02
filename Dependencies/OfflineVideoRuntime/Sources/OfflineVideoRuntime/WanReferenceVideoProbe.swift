import Foundation
#if canImport(FastWanNative)
import FastWanNative
#endif
#if os(iOS)
import os
#endif

/// A small, opt-in device probe. The public video studio uses its existing engines.
public enum WanReferenceVideoProbe {
    public static let canvasSize = 128
    public static let framesPerSecond = 16
    public static let promptByteLimit = 4_000
    public static let modelFilename = "wan2.1-vace-1.3b-Q4_K.gguf"
    static let modelBytes = 1_232_115_872
    static let modelSHA256 = "584825e9a39ae5309de57bcf5377f3abcd323ca8cedec2a3211d5a5866080e11"
    static let frameBytes = canvasSize * canvasSize * 3

    public enum Length: Int, CaseIterable, Identifiable, Sendable {
        case quick = 5
        case twoSeconds = 33

        public var id: Int { rawValue }
        public var frameCount: Int { rawValue }
        // The longer iPhone probe keeps extra RAM in reserve until measured on-device.
        public var minimumHeadroomMiB: UInt64 { self == .quick ? 5_200 : 5_500 }

        public func matches(_ clip: PhoneVideoClip) -> Bool {
            clip.width == canvasSize && clip.height == canvasSize && clip.fps == framesPerSecond &&
                clip.frames.count == frameCount && clip.frames.allSatisfy { $0.count == frameBytes }
        }

        public func acceptsDuration(_ seconds: TimeInterval) -> Bool {
            let rate = Double(framesPerSecond)
            let expected = Double(frameCount) / rate
            return seconds.isFinite && abs(seconds - expected) <= 1 / rate + 0.001
        }
    }

    public static var available: Bool {
        #if canImport(FastWanNative) && os(iOS) && !targetEnvironment(simulator)
        fw_vace_probe_version() == 2
        #else
        false
        #endif
    }

    public enum Failure: LocalizedError {
        case unavailable, invalidInput, invalidModel, lowMemory, invalidOutput, space
        case native(String)

        public var errorDescription: String? {
            switch self {
            case .unavailable: "Denne installation indeholder ikke VACE-prøven."
            case .invalidInput: "Vælg et startbillede og eventuelt et slutbillede i 128 × 128 RGB."
            case .invalidModel: "En af VACE-prøvens modelfiler mangler eller matcher ikke den testede version."
            case .lowMemory: "Der er for lidt ledig arbejdshukommelse til VACE-prøven."
            case .invalidOutput: "VACE-prøven returnerede en ufuldstændig billedsekvens."
            case .space: "Der er for lidt ledig lagerplads til videomodellerne."
            case .native(let message): message
            }
        }
    }

    static func canRender(start: Data, end: Data?, prompt: String) -> Bool {
        start.count == frameBytes && (end == nil || end?.count == frameBytes) &&
            !prompt.isEmpty && prompt.utf8.count <= promptByteLimit && !prompt.utf8.contains(0)
    }

    public static func hasTransformer(in root: URL) -> Bool {
        fileIsPresent(root.appendingPathComponent(modelFilename), bytes: modelBytes)
    }

    public static func hasSharedModels(in root: URL) -> Bool {
        FastWanAssets.files.dropFirst().allSatisfy {
            fileIsPresent(root.appendingPathComponent($0.name), bytes: Int($0.bytes))
        }
    }

    public static func downloadSharedModels(to root: URL,
        progress: @Sendable @escaping (String, Double?) -> Void) async throws {
        guard available else { throw Failure.unavailable }
        try await VideoAssetTransfer.shared.download(to: root, sharedOnly: true, progress: progress)
    }

    public static func importTransformer(_ source: URL, to root: URL) async throws {
        guard available else { throw Failure.unavailable }
        let worker = Task.detached(priority: .userInitiated) {
            #if os(iOS)
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            #endif
            try Task.checkCancellation()
            guard fileIsPresent(source, bytes: modelBytes) else { throw Failure.invalidModel }
            let manager = FileManager.default
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            #if os(iOS)
            var folder = root
            var resources = URLResourceValues()
            resources.isExcludedFromBackup = true
            try folder.setResourceValues(resources)
            #endif
            let target = root.appendingPathComponent(modelFilename)
            let staging = root.appendingPathComponent(UUID().uuidString + ".pending")
            defer { try? manager.removeItem(at: staging) }
            try manager.copyItem(at: source, to: staging)
            try verify(staging, bytes: modelBytes, hash: modelSHA256)
            try Task.checkCancellation()
            if manager.fileExists(atPath: target.path) {
                _ = try manager.replaceItemAt(target, withItemAt: staging)
            } else {
                try manager.moveItem(at: staging, to: target)
            }
        }
        try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    public static func render(start: Data, end: Data? = nil, prompt: String, length: Length = .quick, seed: Int64,
                              onRenderStart: @escaping @Sendable () -> Void = {},
                              modelFolder: URL, sharedModelFolder: URL) async throws -> PhoneVideoClip {
        guard available else { throw Failure.unavailable }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canRender(start: start, end: end, prompt: text) else { throw Failure.invalidInput }
        #if canImport(FastWanNative) && os(iOS) && !targetEnvironment(simulator)
        let job = try NativeVideoJob()
        let worker = Task.detached(priority: .userInitiated) {
            let transformer = modelFolder.appendingPathComponent(modelFilename)
            try verify(transformer, bytes: modelBytes, hash: modelSHA256)
            for component in FastWanAssets.files.dropFirst() {
                try verify(sharedModelFolder.appendingPathComponent(component.name),
                           bytes: Int(component.bytes), hash: component.sha256)
            }
            try Task.checkCancellation()
            guard UInt64(os_proc_available_memory()) >= length.minimumHeadroomMiB * 1_048_576 else {
                throw Failure.lowMemory
            }

            onRenderStart()
            var result: UnsafeMutablePointer<fw_video>?
            defer { if let result { fw_video_free(result) } }
            let endBytes = end ?? Data()
            let code = start.withUnsafeBytes { source in
                endBytes.withUnsafeBytes { target in
                    fw_vace_probe(job.pointer, transformer.path,
                        sharedModelFolder.appendingPathComponent(FastWanAssets.textEncoder).path,
                        sharedModelFolder.appendingPathComponent(FastWanAssets.vae).path, text,
                        source.bindMemory(to: UInt8.self).baseAddress, source.count,
                        end == nil ? nil : target.bindMemory(to: UInt8.self).baseAddress, target.count,
                        Int32(length.frameCount), seed, &result)
                }
            }
            try Task.checkCancellation()
            guard code == 0, let result else { throw Failure.native(String(cString: fw_video_error())) }
            let clip = result.pointee
            guard clip.width == Int32(canvasSize), clip.height == Int32(canvasSize),
                  clip.count == Int32(length.frameCount), clip.channels == 3, let pixels = clip.pixels else {
                throw Failure.invalidOutput
            }
            let frames = (0..<length.frameCount).map { Data(bytes: pixels.advanced(by: $0 * frameBytes), count: frameBytes) }
            return PhoneVideoClip(width: canvasSize, height: canvasSize, fps: framesPerSecond, frames: frames)
        }
        return try await withTaskCancellationHandler {
            let clip = try await worker.value
            try Task.checkCancellation()
            return clip
        } onCancel: { worker.cancel(); job.cancel() }
        #else
        throw Failure.unavailable
        #endif
    }

    private static func verify(_ url: URL, bytes: Int, hash: String) throws {
        try Task.checkCancellation()
        guard fileIsPresent(url, bytes: bytes), try FastWanAssets.hash(url) == hash else { throw Failure.invalidModel }
    }

    private static func fileIsPresent(_ url: URL, bytes: Int) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        return values?.isRegularFile == true && values?.isSymbolicLink == false && values?.fileSize == bytes
    }
}
