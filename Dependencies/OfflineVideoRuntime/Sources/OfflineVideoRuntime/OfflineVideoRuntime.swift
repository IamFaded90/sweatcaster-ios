import Foundation
#if canImport(FastWanNative)
import FastWanNative
#endif

public enum PhoneVideoFailure: LocalizedError {
    case unavailable, missing, invalidModel, download, space, input, busy, engine(String)
    public var errorDescription: String? {
        switch self {
        case .unavailable: "Den native FastWan-motor er ikke med i denne installation."
        case .missing: "Hent først FastWans modelfiler på telefonen."
        case .invalidModel: "En FastWan-fil kunne ikke valideres. Prøv klargøring igen; gyldige filer bevares."
        case .download: "En videomodelfil blev ikke hentet færdig. Prøv igen."
        case .space: "FastWan skal bruge cirka 21 GB ledig lagerplads under første klargøring."
        case .input: "Vælg en kort beskrivelse og 2 eller 3 sekunders video."
        case .busy: "Videomodellen hentes allerede. Vent på den igangværende hentning."
        case .engine(let message): "FastWan stoppede: " + message
        }
    }
}

public struct PhoneVideoClip: Sendable {
    public let width: Int, height: Int, fps: Int
    public let frames: [Data] // RGB8 raster, exactly width*height*3 bytes each.

    public func isComplete(expectedFrames: Int) -> Bool {
        width == OfflineVideoRuntime.width && height == OfflineVideoRuntime.height && fps == 16
            && [33, 49].contains(expectedFrames) && frames.count == expectedFrames
            && frames.allSatisfy { $0.count == OfflineVideoRuntime.width * OfflineVideoRuntime.height * 3 }
    }
}

public enum OfflineVideoRuntime {
    // The distilled model produced severe artefacts at 256x256 even with its
    // original float weights. Keep its trained spatial resolution.
    public static let width = 848
    public static let height = 480
    public static var available: Bool {
        #if canImport(FastWanNative) && !targetEnvironment(simulator)
        fw_video_port_version() == 1
        #else
        false
        #endif
    }
    public static func installed(at root: URL) -> Bool {
        FastWanAssets.prepared(at: root)
    }
    public static func download(to root: URL, progress: @Sendable @escaping (String, Double?) -> Void) async throws {
        guard available else { throw PhoneVideoFailure.unavailable }
        do {
            try await VideoAssetTransfer.shared.download(to: root, progress: progress)
        } catch {
            try Task.checkCancellation()
            throw error
        }
    }
    public static func prepare(at root: URL, force: Bool = false) async throws {
        guard available else { throw PhoneVideoFailure.unavailable }
        try Task.checkCancellation()
        try await FastWanAssets.verifySources(at: root)
        if !force && FastWanAssets.prepared(at: root) { try await FastWanAssets.verifyPrepared(at: root); return }
        #if canImport(FastWanNative)
        let job = try NativeVideoJob()
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let code = fw_video_prepare(job.pointer, root.appendingPathComponent(FastWanAssets.original).path,
                                        root.appendingPathComponent(FastWanAssets.quantized).path)
            try Task.checkCancellation()
            guard code == 0 else { throw PhoneVideoFailure.engine(String(cString: fw_video_error())) }
            try FastWanAssets.recordPrepared(at: root)
        }
        try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel(); job.cancel() }
        #else
        throw PhoneVideoFailure.unavailable
        #endif
    }
    public static func generate(prompt: String, frames: Int, models root: URL, seed: Int64,
                                progress: @Sendable @escaping (Int, Int) -> Void) async throws -> PhoneVideoClip {
        guard available else { throw PhoneVideoFailure.unavailable }
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              prompt.count <= 1_000, [33, 49].contains(frames) else { throw PhoneVideoFailure.input }
        guard installed(at: root) else { throw PhoneVideoFailure.missing }
        try await FastWanAssets.verifyPrepared(at: root)
        #if canImport(FastWanNative)
        let job = try NativeVideoJob(), reporter = NativeVideoProgress(progress)
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            var clip: UnsafeMutablePointer<fw_video>?
            defer { if let clip { fw_video_free(clip) } }
            let code = withExtendedLifetime(reporter) {
                fw_video_generate(job.pointer, root.appendingPathComponent(FastWanAssets.quantized).path,
                    root.appendingPathComponent(FastWanAssets.textEncoder).path,
                    root.appendingPathComponent(FastWanAssets.vae).path, prompt, Int32(width), Int32(height), Int32(frames), seed,
                    { step, total, context in
                        guard let context else { return }
                        Unmanaged<NativeVideoProgress>.fromOpaque(context).takeUnretainedValue().send(Int(step), Int(total))
                    }, Unmanaged.passUnretained(reporter).toOpaque(), &clip)
            }
            try Task.checkCancellation()
            guard code == 0, let clip else { throw PhoneVideoFailure.engine(String(cString: fw_video_error())) }
            let value = clip.pointee
            guard Int(value.width) == width, Int(value.height) == height, Int(value.count) == frames, value.channels == 3,
                  let pixels = value.pixels else { throw PhoneVideoFailure.engine("Ufuldstændig billedsekvens.") }
            let bytes = width * height * 3
            let data = (0..<frames).map { Data(bytes: pixels.advanced(by: $0 * bytes), count: bytes) }
            return PhoneVideoClip(width: width, height: height, fps: 16, frames: data)
        }
        return try await withTaskCancellationHandler {
            let result = try await worker.value
            try Task.checkCancellation()
            return result
        } onCancel: { worker.cancel(); job.cancel() }
        #else
        throw PhoneVideoFailure.unavailable
        #endif
    }
}

actor VideoAssetTransfer {
    static let shared = VideoAssetTransfer()
    private var busy = false
    func download(to root: URL, sharedOnly: Bool = false,
                  progress: @Sendable @escaping (String, Double?) -> Void) async throws {
        guard !busy else { throw PhoneVideoFailure.busy }
        busy = true; defer { busy = false }
        try await FastWanAssets.download(to: root, sharedOnly: sharedOnly, progress: progress)
    }
}

#if canImport(FastWanNative)
final class NativeVideoJob: @unchecked Sendable {
    let pointer: OpaquePointer
    init() throws {
        guard let pointer = fw_job_create() else { throw PhoneVideoFailure.engine("Ikke nok RAM til at starte.") }
        self.pointer = pointer
    }
    func cancel() { fw_job_cancel(pointer) }
    deinit { fw_job_free(pointer) }
}
private final class NativeVideoProgress: @unchecked Sendable {
    let send: @Sendable (Int, Int) -> Void
    init(_ send: @Sendable @escaping (Int, Int) -> Void) { self.send = send }
}
#endif
