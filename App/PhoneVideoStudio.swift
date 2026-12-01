import AVFoundation
import AVKit
import CryptoKit
import MediaGenerationKit
import OfflineSongRuntime
import OfflineVideoRuntime
import SwiftUI

/// A real temporal diffusion model. This does not animate a single still or call a PC.
@MainActor final class PhoneVideoStudio: ObservableObject {
    enum Engine: String, CaseIterable, Identifiable {
        case wan, fastWan
        var id: String { rawValue }
        var title: String { self == .wan ? "Wan 2.1" : "FastWan · eksperiment" }
    }
    static let shared = PhoneVideoStudio()
    static let model = "wan_v2.1_1.3b_480p_q8p.ckpt"
    static let files = [model, "umt5_xxl_encoder_q8p.ckpt", "wan_v2.1_video_vae_f16.ckpt"]
    @Published private(set) var busy = false
    @Published private(set) var ready = false
    @Published private(set) var status = ""
    @Published private(set) var fraction: Double?
    @Published private(set) var result: URL?
    @Published private(set) var notice: String?
    @Published private(set) var started: Date?
    @Published var engine: Engine = .wan {
        didSet { UserDefaults.standard.set(engine.rawValue, forKey: Self.engineKey) }
    }
    @Published private(set) var memory = PhoneVideoMemory()
    private var task: Task<Void, Never>?
    private var memoryWatch: Task<Void, Never>?
    private var pressureWatch: DispatchSourceMemoryPressure?
    private var memoryStopped = false
    private var operation = UUID()
    private var discarded = false
    private let persistResult: Bool
    private static let lastResultKey = "studio.video.lastLocalResult"
    private static let engineKey = "studio.video.localEngine"
    private static var fastWanRoot: URL { URL.documentsDirectory.appending(path: "Models/FastWan13B", directoryHint: .isDirectory) }

    init(persistResult: Bool = true) {
        self.persistResult = persistResult
        engine = UserDefaults.standard.string(forKey: Self.engineKey).flatMap(Engine.init(rawValue:)) ?? .wan
        if persistResult, let name = UserDefaults.standard.string(forKey: Self.lastResultKey),
           name.hasSuffix(".mp4"), UUID(uuidString: String(name.dropLast(4))) != nil {
            let file = URL.documentsDirectory.appending(path: "GeneratedVideos").appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: file.path) { result = file }
        }
        refresh()
    }

    func refresh() {
        if engine == .fastWan {
            ready = OfflineVideoRuntime.available && OfflineVideoRuntime.installed(at: Self.fastWanRoot)
            return
        }
        ready = MediaGenerationEnvironment.default.externalUrls.contains { root in
            Self.files.allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
        } && (try? MediaGenerationEnvironment.default.resolveModel(Self.model, offline: true))?.isDownloaded == true
    }

    func stop() { status = "Stopper…"; task?.cancel() }
    func discard() {
        discarded = true
        task?.cancel()
        if let result { try? FileManager.default.removeItem(at: result); self.result = nil }
    }

    func download() {
        download(forcePrepare: false)
    }
    func repair() { download(forcePrepare: true) }
    private func download(forcePrepare: Bool) {
        guard !busy else { return }
        let id = begin("Klargør hentning…")
        task = Task {
            defer { finish(id) }
            do {
                if self.engine == .fastWan {
                    try await OfflineVideoRuntime.download(to: Self.fastWanRoot) { message, progress in
                        Task { @MainActor in
                            guard self.operation == id, self.busy else { return }
                            self.status = message; self.fraction = progress
                        }
                    }
                    self.status = "Klargør FastWan til iPhone · første gang kan tage ekstra tid…"; self.fraction = nil
                    try await LocalCompute.run(minimumMiB: 3_000, label: "Klargør FastWan", prepare: {
                        await AgentVoiceDownload.releaseSynthesisResources()
                        try await PhoneSongEngine.shared.prepareMemory()
                    }) { try await OfflineVideoRuntime.prepare(at: Self.fastWanRoot, force: forcePrepare) }
                    try Task.checkCancellation()
                    refresh(); status = "FastWan er hentet og klargjort på iPhone."
                    return
                }
                _ = try await MediaGenerationEnvironment.default.ensure(Self.model) { state in
                    Task { @MainActor in
                        guard self.operation == id, self.busy else { return }
                        switch state {
                        case .resolving: self.status = "Finder videomodellen…"
                        case .verifying(_, let index, let count):
                            self.status = "Kontrollerer fil \(index) af \(count)…"; self.fraction = nil
                        case .downloading(_, let index, let count, let written, let expected):
                            self.status = "Henter fil \(index) af \(count) · \(ByteCountFormatter.string(fromByteCount: written, countStyle: .file))"
                            self.fraction = expected > 0 ? Double(written) / Double(expected) : nil
                        }
                    }
                }
                try Task.checkCancellation()
                refresh()
                status = "Videomodellen er klar på iPhone."
            } catch is CancellationError {
                status = "Hentningen er stoppet. Færdige filer er bevaret."
            } catch { notice = "Videomodellen kunne ikke hentes: " + error.localizedDescription }
        }
    }

    func generate(prompt: String, frames: Int) {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, ready, (1...1_000).contains(text.count), [33, 49].contains(frames) else { return }
        let id = begin("Venter på ledig RAM til video…")
        let selectedEngine = engine
        watchMemory(id)
        task = Task {
            defer { finish(id) }
            var generated: URL?
            do {
                let url = try await LocalCompute.run(minimumMiB: selectedEngine == .fastWan ? 6_000 : (frames == 33 ? 5_500 : 5_800),
                    label: "Video · Wan på iPhone", prepare: {
                        await AgentVoiceDownload.releaseSynthesisResources()
                        try await PhoneSongEngine.shared.prepareMemory()
                    }) {
                    try Task.checkCancellation()
                    guard ProcessInfo.processInfo.thermalState != .critical else { throw PhoneVideoError.hot }
                    if selectedEngine == .fastWan {
                        self.sampleMemory(.loading)
                        self.status = "Indlæser FastWan og forstår din beskrivelse…"
                        LocalCompute.beginModelLoad()
                        let clip = try await OfflineVideoRuntime.generate(prompt: text, frames: frames, models: Self.fastWanRoot,
                            seed: Int64.random(in: 1...Int64.max)) { step, count in
                            Task { @MainActor in
                                guard self.operation == id, self.busy, !self.memoryStopped, self.memory.phase != .exporting else { return }
                                LocalCompute.didLoadModel()
                                self.sampleMemory(step == count ? .decoding : .sampling)
                                self.status = step == count ? "Fremkalder video…" : "FastWan · trin \(step) af \(count)"
                                self.fraction = step == count ? nil : Double(step) / Double(max(1, count))
                            }
                        }
                        try Task.checkCancellation()
                        self.sampleMemory(.exporting); self.status = "Gemmer video på iPhone…"; self.fraction = nil
                        let export = Task.detached(priority: .userInitiated) { try await PhoneVideoExport.write(clip, expectedFrames: frames) }
                        let exported = try await withTaskCancellationHandler { try await export.value } onCancel: { export.cancel() }
                        generated = exported
                        return exported
                    }
                    let roots = MediaGenerationEnvironment.default.externalUrls
                    defer { MediaGenerationEnvironment.default.externalUrls = roots }
                    guard let root = roots.first(where: { root in Self.files.allSatisfy {
                        FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
                    } }) else { throw PhoneVideoError.missing }
                    // SDK `offline` only controls catalog resolution, not missing-file
                    // downloads. Verify the pinned files ourselves before starting it.
                    self.status = "Kontrollerer de lokale videofiler…"
                    let verification = Task.detached { try PhoneVideoFiles.verify(root) }
                    try await withTaskCancellationHandler { try await verification.value } onCancel: { verification.cancel() }
                    // This call owns the entire pipeline lifetime. Only CPU frame
                    // tensors escape it; model/preloader/cache ownership ends here.
                    let images = try await self.renderFrames(prompt: text, frames: frames, root: root, operation: id)
                    try Task.checkCancellation()
                    self.sampleMemory(.exporting)
                    self.status = "Gemmer video på iPhone…"; self.fraction = nil
                    let export = Task.detached(priority: .userInitiated) { try await PhoneVideoExport.write(images, expectedFrames: frames) }
                    let exported = try await withTaskCancellationHandler { try await export.value } onCancel: { export.cancel() }
                    // Own the file before LocalCompute performs its final cancellation
                    // check. A stop at this boundary must not leave an orphaned MP4.
                    generated = exported
                    return exported
                }
                try Task.checkCancellation()
                result = url
                if persistResult { UserDefaults.standard.set(url.lastPathComponent, forKey: Self.lastResultKey) }
                let dimensions = selectedEngine == .fastWan ? "\(OfflineVideoRuntime.width) × \(OfflineVideoRuntime.height)" : "512 × 320"
                status = "Klar · \(frames) billeder · 16 fps · \(dimensions) · uden PC"
            } catch is CancellationError {
                if let generated { try? FileManager.default.removeItem(at: generated) }
                status = memoryStopped
                    ? "Videoen blev stoppet, fordi iOS meldte kritisk hukommelsespres. Modellen er bevaret. Prøv igen, når der er mere ledig RAM."
                    : "Videoforsøget er stoppet. Modellen er bevaret."
            }
            catch LocalComputeError.lowMemory { notice = "Video kunne ikke starte med den ledige RAM. Stop andre lokale AI-opgaver, og prøv igen. Videomodellen skal ikke hentes igen." }
            catch { AppDiagnostics.record(error); notice = "Video kunne ikke laves på iPhone: " + error.localizedDescription }
        }
    }

    /// Fresh environment + zero retained weights cache, inside LocalCompute's
    /// exclusive slot. SDK globals are restored on success, error and cancellation.
    /// Do not keep this pipeline alive during MP4 export.
    private func renderFrames(prompt: String, frames: Int, root: URL, operation id: UUID) async throws -> [MediaGenerationPipeline.Result] {
        let priorCache = MediaGenerationEnvironment.default.maxTotalWeightsCacheSize
        MediaGenerationEnvironment.default.maxTotalWeightsCacheSize = 0
        defer { MediaGenerationEnvironment.default.maxTotalWeightsCacheSize = priorCache }
        sampleMemory(.loading)
        LocalCompute.beginModelLoad()
        var pipeline = try await MediaGenerationPipeline.fromPretrained(Self.model, backend: .local(directory: root.path))
        LocalCompute.didLoadModel()
        try Task.checkCancellation()
        pipeline.configuration.width = 512
        pipeline.configuration.height = 320
        pipeline.configuration.numFrames = frames
        pipeline.configuration.fps = 16
        pipeline.configuration.steps = 24
        pipeline.configuration.guidanceScale = 6
        pipeline.configuration.shift = 6
        pipeline.configuration.sampler = .dPMPP2MTrailing
        pipeline.configuration.batchSize = 1
        pipeline.configuration.batchCount = 1
        pipeline.configuration.hiresFix = false
        pipeline.configuration.loras = []
        pipeline.configuration.controls = []
        pipeline.configuration.refinerModel = nil
        pipeline.configuration.upscaler = nil
        pipeline.configuration.faceRestoration = nil
        pipeline.configuration.seed = UInt32.random(in: 1...UInt32.max)
        pipeline.configuration.tiledDecoding = true
        pipeline.configuration.decodingTileWidth = 256
        pipeline.configuration.decodingTileHeight = 256
        pipeline.configuration.decodingTileOverlap = 64
        return try await pipeline.generate(prompt: prompt,
            negativePrompt: "blurry, noise, flickering, distorted, watermark, subtitles") { state in
            Task { @MainActor in
                guard self.operation == id, self.busy, !self.memoryStopped,
                      self.memory.phase != .exporting else { return }
                switch state {
                case .encodingText:
                    guard [.loading, .text].contains(self.memory.phase) else { return }
                    self.sampleMemory(.text)
                    self.status = "Forstår din beskrivelse…"; self.fraction = nil
                case .generating(let step, let count):
                    guard [.loading, .text, .sampling].contains(self.memory.phase) else { return }
                    self.sampleMemory(.sampling)
                    self.status = "Skaber bevægelse · trin \(step) af \(count)"
                    self.fraction = Double(step) / Double(max(1, count))
                case .decoding:
                    self.sampleMemory(.decoding)
                    self.status = "Fremkalder videobilleder…"; self.fraction = nil
                default: break
                }
            }
        }
    }

    private func sampleMemory(_ phase: PhoneVideoMemory.Phase? = nil) {
        memory.record(phase: phase, availableBytes: LocalCompute.headroom,
                      footprintBytes: LocalCompute.footprint(), elapsed: Date().timeIntervalSince(started ?? .now))
    }

    private func watchMemory(_ id: UUID) {
        memory = PhoneVideoMemory(); memoryStopped = false
        sampleMemory(.preparation)
        memoryWatch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.busy, self.operation == id else { return }
                self.sampleMemory()
            }
        }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .main)
        pressure.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self, self.busy, self.operation == id else { return }
                self.memoryStopped = true
                self.status = "iOS melder kritisk RAM-pres · stopper sikkert…"
                self.task?.cancel()
            }
        }
        pressureWatch = pressure
        pressure.resume()
    }

    func deleteResult() {
        guard !busy, let result else { return }
        do {
            try FileManager.default.removeItem(at: result); self.result = nil
            if persistResult { UserDefaults.standard.removeObject(forKey: Self.lastResultKey) }
        }
        catch { notice = "Videoen kunne ikke slettes: " + error.localizedDescription }
    }
    private func begin(_ message: String) -> UUID {
        memory = PhoneVideoMemory(); memoryStopped = false
        operation = UUID(); discarded = false; busy = true; notice = nil; fraction = nil; started = Date(); status = message
        return operation
    }
    private func finish(_ id: UUID) {
        guard operation == id else { return }
        if memoryWatch != nil {
            sampleMemory()
            // Same numeric-only readings for public and private jobs; no prompt or path.
            AppDiagnostics.recordVideoResources(memory)
        }
        memoryWatch?.cancel(); memoryWatch = nil
        pressureWatch?.cancel(); pressureWatch = nil
        busy = false; fraction = nil; task = nil
        if discarded, let result { try? FileManager.default.removeItem(at: result); self.result = nil }
        refresh()
    }
}

private enum PhoneVideoError: LocalizedError {
    case missing, frames, export, hot
    var errorDescription: String? {
        switch self {
        case .missing: "Modelfiler mangler. Tryk Hent videomodel for at fuldføre dem."
        case .frames: "Motoren returnerede ikke den forventede billedsekvens. Der er ikke gemt en stillestående video."
        case .export: "Videofilen kunne ikke skrives. Kontrollér ledig lagerplads."
        case .hot: "Telefonen er for varm. Lad den køle af, og prøv igen."
        }
    }
}

private enum PhoneVideoFiles {
    // Hashes from the pinned Draw Things model catalog. Generation never fetches a model.
    static let hashes = [
        "wan_v2.1_1.3b_480p_q8p.ckpt": "2aa588d0c001d190e8a3a6b176835e89c97800479b8fe5d1837fe4514f9bf805",
        "umt5_xxl_encoder_q8p.ckpt": "72ef62d22c09a3b764ac9e6fe0100f4029619fb3ff8ccec3432e509487b29831",
        "wan_v2.1_video_vae_f16.ckpt": "4c518b128b3c1f2ea164aa46269d8875b4be3661d1fc0fba2709d03fa94e418b"
    ]
    static func verify(_ root: URL) throws {
        for (name, expected) in hashes {
            try Task.checkCancellation()
            let file = root.appendingPathComponent(name)
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var hash = SHA256()
            while true {
                try Task.checkCancellation()
                let data = try autoreleasepool { try handle.read(upToCount: 1_048_576) ?? Data() }
                if data.isEmpty { break }
                hash.update(data: data)
            }
            guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == expected else {
                // Only an invalid file belonging to this pinned model is removed.
                // The download button can then repair it; no background redownload.
                try handle.close()
                try FileManager.default.removeItem(at: file)
                throw PhoneVideoError.missing
            }
        }
    }
}

private enum PhoneVideoExport {
    /// The pinned SDK splits temporal results into one CPU tensor per frame.
    /// Encode each actual frame, never duplicate the first image as a video.
    static func write(_ frames: [MediaGenerationPipeline.Result], expectedFrames: Int) async throws -> URL {
        guard frames.count == expectedFrames, let first = frames.first,
              first.width == 512, first.height == 320,
              frames.allSatisfy({ $0.width == first.width && $0.height == first.height && $0.tensor.shape.count == 4 && $0.tensor.shape[0] == 1 && $0.tensor.shape[3] == 3 }) else { throw PhoneVideoError.frames }
        return try await write(width: first.width, height: first.height, count: frames.count) { index, output, stride in
            let frame = frames[index]
            return frame.tensor.withUnsafeBytes { bytes in
                PhoneVideoPixels.copyRGB(bytes.bindMemory(to: type(of: frame.tensor[0, 0, 0, 0])),
                    width: first.width, height: first.height, to: output, bytesPerRow: stride)
            }
        }
    }
    static func write(_ clip: PhoneVideoClip, expectedFrames: Int) async throws -> URL {
        guard clip.isComplete(expectedFrames: expectedFrames) else { throw PhoneVideoError.frames }
        return try await write(width: clip.width, height: clip.height, count: clip.frames.count) { index, output, stride in
            clip.frames[index].withUnsafeBytes { bytes in
                PhoneVideoPixels.copyRGB8(bytes.bindMemory(to: UInt8.self), width: clip.width, height: clip.height,
                                         to: output, bytesPerRow: stride)
            }
        }
    }
    private static func write(width: Int, height: Int, count: Int,
                              fill: (Int, UnsafeMutableRawBufferPointer, Int) throws -> Bool) async throws -> URL {
        let root = URL.documentsDirectory.appending(path: "GeneratedVideos", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(UUID().uuidString + ".mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        var completed = false
        defer {
            if !completed { writer.cancelWriting(); try? FileManager.default.removeItem(at: url) }
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000]
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        guard writer.canAdd(input) else { throw PhoneVideoError.export }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? PhoneVideoError.export }
        writer.startSession(atSourceTime: .zero)
        for index in 0..<count {
            try Task.checkCancellation()
            let deadline = Date().addingTimeInterval(30)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, Date() < deadline else { throw writer.error ?? PhoneVideoError.export }
                try await Task.sleep(for: .milliseconds(20))
            }
            try autoreleasepool {
                guard let pool = adaptor.pixelBufferPool else { throw PhoneVideoError.export }
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { throw PhoneVideoError.export }
                guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw PhoneVideoError.export }
                defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
                let output = UnsafeMutableRawBufferPointer(start: CVPixelBufferGetBaseAddress(buffer), count: CVPixelBufferGetDataSize(buffer))
                let copied = try fill(index, output, CVPixelBufferGetBytesPerRow(buffer))
                guard copied else { throw PhoneVideoError.frames }
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 16)) else { throw writer.error ?? PhoneVideoError.export }
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? PhoneVideoError.export }
        try Task.checkCancellation()
        completed = true
        return url
    }
}

@MainActor struct PhoneVideoPanel: View {
    @Binding var prompt: String
    let privateSession: Bool
    @StateObject private var studio: PhoneVideoStudio
    @Environment(\.scenePhase) private var scenePhase
    @State private var frames = 33
    @State private var player: AVPlayer?
    @State private var wakeID = UUID()
    init(prompt: Binding<String>, privateSession: Bool = false) {
        _prompt = prompt; self.privateSession = privateSession
        _studio = StateObject(wrappedValue: privateSession ? PhoneVideoStudio(persistResult: false) : .shared)
    }
    var body: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("AI-video på iPhone", systemImage: "iphone").font(.headline)
                if OfflineVideoRuntime.available {
                    Picker("Videomotor", selection: $studio.engine) {
                        ForEach(PhoneVideoStudio.Engine.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.menu).disabled(studio.busy)
                }
                FadedDetailText(studio.engine.title + " · kort video fra din beskrivelse · uden PC efter hentning. Start med 2 sekunder. Hastighed og ledig RAM afhænger af telefonen. Uden lyd.")
                Link("Model og licens", destination: URL(string: studio.engine == .wan
                    ? "https://huggingface.co/Wan-AI/Wan2.1-T2V-1.3B"
                    : "https://huggingface.co/FastVideo/FastWan2.1-T2V-1.3B-Diffusers")!)
                if !studio.ready {
                    Button("Hent videomodel", systemImage: "arrow.down.circle", action: studio.download).disabled(studio.busy)
                    FadedDetailText(studio.engine == .fastWan
                        ? "FastWan henter ca. 9,7 GB og klargør en komprimeret model på telefonen. Første klargøring kræver op til ca. 21 GB ledig lagerplads. Eksperimentel motor; hastighed og kvalitet skal afprøves på din iPhone."
                        : "Modellen og dens tekstencoder fylder flere GB. Færdige filer genbruges på tværs af appen. Bliv i appen under hentning.")
                }
                TextField("Hvad skal bevæge sig? Beskriv én tydelig handling.", text: $prompt, axis: .vertical).lineLimit(3...6).disabled(studio.busy)
                FadedDetailText("Beskriv motiv, én handling og kameraet. Engelsk giver typisk modellen bedre betingelser. Denne iPhone-model laver video fra tekst; referencebilleder bruger PC-motoren.")
                Picker("Længde", selection: $frames) {
                    Text("2 sekunder · første prøve").tag(33)
                    Text("3 sekunder").tag(49)
                }.disabled(studio.busy)
                if studio.busy {
                    ProgressView(value: studio.fraction) { Text(studio.status) }
                    if !studio.memory.readings.isEmpty {
                        Text("\(studio.memory.phase.title) · RAM-råderum \(studio.memory.availableMiB) MiB")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    FadedDetailText("Bliv i appen, mens videoen laves. Skærmen holdes vågen her.")
                    if let started = studio.started { Text(started, style: .relative).font(.caption).foregroundStyle(.secondary) }
                    Button("Stop", systemImage: "stop.circle", action: studio.stop)
                } else {
                    FadedPrimaryButton("Lav video på iPhone", icon: "film") { studio.generate(prompt: prompt, frames: frames) }
                        .disabled(!studio.ready || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || prompt.count > 1_000)
                    if !studio.status.isEmpty { FadedDetailText(studio.status) }
                }
                if let notice = studio.notice { FadedToast(notice, tone: .info) }
                if studio.engine == .fastWan, studio.notice != nil, !studio.busy {
                    Button("Kontrollér og reparer FastWan", systemImage: "arrow.triangle.2.circlepath", action: studio.repair)
                }
                if let result = studio.result {
                    if let player { VideoPlayer(player: player).aspectRatio(16.0 / 10.0, contentMode: .fit) }
                    ShareLink(item: result) { Label("Gem eller del video", systemImage: "square.and.arrow.up") }
                    Button("Slet video på iPhone", systemImage: "trash", role: .destructive, action: studio.deleteResult).disabled(studio.busy)
                }
            }
        }
        .onAppear { studio.refresh(); player = studio.result.map { AVPlayer(url: $0) } }
        .onChange(of: studio.engine) { studio.refresh() }
        .onChange(of: studio.result) { player?.pause(); player = studio.result.map { AVPlayer(url: $0) } }
        .onChange(of: studio.busy, initial: true) { ChatScreenWake.hold(wakeID, whileReplying: studio.busy && scenePhase == .active) }
        .onDisappear {
            player?.pause(); ChatScreenWake.hold(wakeID, whileReplying: false)
            if privateSession { studio.discard() }
        }
        .onChange(of: scenePhase) {
            ChatScreenWake.hold(wakeID, whileReplying: studio.busy && scenePhase == .active)
            if scenePhase == .background, studio.busy { studio.stop() }
        }
    }
}
