import Foundation
#if canImport(Demucs)
import Demucs
#elseif os(iOS) && !targetEnvironment(simulator)
#error("iPhone builds must include the Demucs runtime. Unset FADEDAI_INTEL_SIMULATOR_TESTS.")
#endif

public enum WorkbenchError: LocalizedError {
    case unavailable, invalidAudio, renderFailed
    public var errorDescription: String? {
        switch self {
        case .unavailable: "Demucs skal prøves på en rigtig iPhone; denne simulator understøttes ikke."
        case .invalidAudio: "Vælg et gyldigt lyduddrag på højst tre minutter."
        case .renderFailed: "Lydbehandlingen kunne ikke færdiggøres. Originalen er bevaret."
        }
    }
}

public enum StemSeparator {
    public static var supported: Bool {
        #if canImport(Demucs)
        true
        #else
        false
        #endif
    }
    public static func configure(_ directory: URL) {
        #if canImport(Demucs)
        DemucsEngine.configureCacheDirectory(directory)
        #endif
    }
    public static var installed: Bool {
        #if canImport(Demucs)
        DemucsEngine.isDownloaded(.fourStem)
        #else
        false
        #endif
    }
    public static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        #if canImport(Demucs)
        try await DemucsEngine.download(.fourStem) { progress($0.fraction) }
        #else
        throw WorkbenchError.unavailable
        #endif
    }
    public static func removeModel() {
        #if canImport(Demucs)
        _ = DemucsEngine.deleteDownload(.fourStem)
        #endif
    }
    /// Decode a bounded excerpt, run the real model, write each stem and release the engine on every exit.
    public static func separate(_ source: URL, into directory: URL,
                                progress: @escaping @Sendable (Double) -> Void) async throws -> [String: URL] {
        #if canImport(Demucs)
        let engine = DemucsEngine()
        do {
            let pcm = try await WorkbenchAudio.channels(source)
            try Task.checkCancellation()
            _ = try await engine.load(.fourStem)
            try Task.checkCancellation()
            let stems = try await engine.separate(left: pcm.0, right: pcm.1, sampleRate: 44_100) { progress($0.fraction) }
            await engine.unload()
            try Task.checkCancellation()
            var files: [String: URL] = [:]
            for stem in stems {
                let file = directory.appendingPathComponent(stem.kind.rawValue + ".wav")
                try await WorkbenchAudio.writeChannels(stem.left, stem.right, to: file)
                files[stem.kind.rawValue] = file
            }
            guard Set(files.keys) == Set(["vocals", "drums", "bass", "other"]) else { throw WorkbenchError.renderFailed }
            return files
        } catch { await engine.unload(); throw error }
        #else
        throw WorkbenchError.unavailable
        #endif
    }
}
