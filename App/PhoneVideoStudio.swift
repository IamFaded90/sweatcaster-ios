import AVFoundation
import AVKit
import Combine
import CoreMedia
import CryptoKit
import MediaGenerationKit
import OfflineSongRuntime
import OfflineVideoRuntime
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A real temporal diffusion model. This does not animate a single still or call a PC.
@MainActor final class PhoneVideoStudio: ObservableObject {
    /// Persisted context for the latest kept result. `seed` is the value the
    /// engine actually ran with; older files without the key decode as nil.
    struct Settings: Codable, Equatable, Sendable {
        var seed: Int64?
        var steps = 24
        var guidance = 6
        var portrait = false
        var compact = false
        var width: Int { portrait ? short : long }
        var height: Int { portrait ? long : short }
        private var long: Int { compact ? 384 : 512 }
        private var short: Int { compact ? 256 : 320 }
        func valid(fast: Bool) -> Bool {
            (8...40).contains(steps) && (1...10).contains(guidance)
                && (seed.map { $0 > 0 && (fast || $0 <= Int64(UInt32.max)) } ?? true)
        }
    }
    struct ResultContext: Codable {
        let filename, prompt: String
        let seed: Int64?
        var engineID: String?
        var frames: Int?
        var settings: Settings?
    }
    @Published private(set) var recipe: ResultContext?
    private static func recipeFile(_ file: URL) -> URL {
        contextStore.root.appendingPathComponent(file.lastPathComponent + ".json")
    }
    static func recipeFor(_ file: URL) -> ResultContext? {
        guard file.deletingLastPathComponent().standardizedFileURL.path == publicOutput.standardizedFileURL.path,
              UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil else { return nil }
        for url in [recipeFile(file), resultContext] {
            if let value = try? contextStore.read(ResultContext.self, from: url),
               value.filename == file.lastPathComponent, case .success = PhoneVideoPrompt.validate(value.prompt) { return value }
        }
        return nil
    }
    static func duplicateRecipe(from source: URL, to copy: URL) throws {
        guard let item = recipeFor(source),
              copy.deletingLastPathComponent().standardizedFileURL.path == publicOutput.standardizedFileURL.path,
              UUID(uuidString: copy.deletingPathExtension().lastPathComponent) != nil else { return }
        let clone = ResultContext(filename: copy.lastPathComponent, prompt: item.prompt,
                                  seed: item.seed, engineID: item.engineID, frames: item.frames, settings: item.settings)
        try contextStore.write(clone, to: recipeFile(copy))
    }

    static func forgetRecipe(_ file: URL) {
        try? contextStore.delete(recipeFile(file))
        if let latest = try? contextStore.read(ResultContext.self, from: resultContext), latest.filename == file.lastPathComponent {
            try? contextStore.delete(resultContext)
        }
    }

    typealias Engine = PhoneVideoModelStorage.Model
    private enum Interruption { case manual, background, memoryPressure, thermalPressure }
    static let shared = PhoneVideoStudio()
    static let model = PhoneVideoModelStorage.wanModel
    static let files = PhoneVideoModelStorage.wanFiles
    @Published private(set) var busy = false
    @Published private(set) var ready = false
    @Published private(set) var modelStorage = PhoneVideoModelStorage.Inventory()
    @Published private(set) var status = ""
    @Published private(set) var fraction: Double?
    @Published private(set) var result: URL?
    @Published private(set) var resultPrompt: String?
    @Published private(set) var resultSeed: Int64?
    @Published private(set) var notice: String?
    @Published private(set) var started: Date?
    @Published private(set) var engine: Engine
    @Published private(set) var needsRepair = false
    @Published private(set) var stopping = false
    @Published var length = PhoneVideoLength.twoSeconds
    @Published private(set) var memory = PhoneVideoMemory()
    private var task: Task<Void, Never>?
    private var memoryWatch: Task<Void, Never>?
    private var pressureWatch: DispatchSourceMemoryPressure?
    private var interruption: Interruption?
    private var operation = UUID()
    private var discarded = false
    private let persistResult: Bool
    private static let lastResultKey = "studio.video.lastLocalResult"
    private static let engineKey = "studio.video.localEngine"
    fileprivate static var fastWanRoot: URL { URL.documentsDirectory.resolvingSymlinksInPath().appending(path: "Models/FastWan13B", directoryHint: .isDirectory) }
    fileprivate static var referenceProbeRoot: URL {
        URL.applicationSupportDirectory.resolvingSymlinksInPath().appending(path: "Models/WanReferenceVideo", directoryHint: .isDirectory)
    }
    static let publicOutput = URL.documentsDirectory.appending(path: "GeneratedVideos", directoryHint: .isDirectory)
    private static let contextStore = LocalFileStore(
        root: URL.applicationSupportDirectory.appending(path: "FadedAI/StudioVideo", directoryHint: .isDirectory),
        maximumBytes: 16_384)
    private static var resultContext: URL { contextStore.root.appending(path: "last-result.json") }
    private var outputDirectory: URL {
        persistResult ? Self.publicOutput : URL.temporaryDirectory.appending(path: "PrivateVideoRenders", directoryHint: .isDirectory)
    }

    init(persistResult: Bool = true) {
        self.persistResult = persistResult
        let preferred = UserDefaults.standard.string(forKey: Self.engineKey).flatMap(Engine.init(rawValue:)) ?? .wan
        engine = preferred == .fastWan && !OfflineVideoRuntime.available ? .wan : preferred
        if persistResult, let name = UserDefaults.standard.string(forKey: Self.lastResultKey),
           name.hasSuffix(".mp4"), UUID(uuidString: String(name.dropLast(4))) != nil {
            let file = Self.publicOutput.appendingPathComponent(name)
            if let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true, let size = values.fileSize, size > 0 {
                result = file
                if let saved = Self.recipeFor(file) {
                    resultPrompt = try? PhoneVideoPrompt.validate(saved.prompt).get()
                    resultSeed = saved.seed; recipe = saved
                }
            } else {
                UserDefaults.standard.removeObject(forKey: Self.lastResultKey)
            }
        }
        refresh()
    }

    func selectEngine(_ requested: Engine) {
        guard !busy, requested != engine, requested == .wan || OfflineVideoRuntime.available else { return }
        engine = requested
        if persistResult { UserDefaults.standard.set(requested.rawValue, forKey: Self.engineKey) }
        status = ""; notice = nil; needsRepair = false
        refresh()
    }

    func refresh() {
        if let result, !FileManager.default.fileExists(atPath: result.path) { clearResult() }
        modelStorage = (try? PhoneVideoModelStorage.inventory(engine, at: Self.modelLocations)) ?? .init()
        ready = Self.isInstalled(engine)
    }

    static func isInstalled(_ engine: Engine) -> Bool {
        if engine == .fastWan {
            return OfflineVideoRuntime.available && OfflineVideoRuntime.installed(at: Self.fastWanRoot)
        }
        return MediaGenerationEnvironment.default.externalUrls.contains { root in
            Self.files.allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
        } && (try? MediaGenerationEnvironment.default.resolveModel(Self.model, offline: true))?.isDownloaded == true
    }

    fileprivate static var modelLocations: PhoneVideoModelStorage.Locations {
        .init(containers: [URL.documentsDirectory, URL.applicationSupportDirectory],
              wan: ModelDiskStorage.allowedImageRoots(MediaGenerationEnvironment.default.externalUrls),
              fastWan: fastWanRoot, reference: referenceProbeRoot,
              protectedWanFiles: Set(StudioImageModel.allCases.flatMap { $0.downloadFiles.map(\.name) }))
    }

    func deleteModel(_ selected: Engine) {
        removeModelFiles(title: selected.title) { try PhoneVideoModelStorage.remove(selected, at: Self.modelLocations) }
    }

    func deleteReferenceModel() {
        removeModelFiles(title: "VACE-prøvens model") { try PhoneVideoModelStorage.removeReference(at: Self.modelLocations) }
    }

    private func removeModelFiles(title: String, remove: () throws -> PhoneVideoModelStorage.Inventory) {
        guard !busy, PhoneVideoModelActivity.canRemove(
            computeBusy: LocalCompute.isRunning || LocalCompute.queuedCount > 0,
            imageDownloadBusy: StudioImageDownloads.shared.transferID != nil) else {
            notice = "Stop den lokale AI-opgave eller modelhentning, og vent til den er afsluttet, før du sletter modellen."
            return
        }
        defer {
            refresh()
            NotificationCenter.default.post(name: PhoneVideoModelStorage.didChange, object: nil)
        }
        do {
            let removed = try remove()
            needsRepair = false
            notice = nil; fraction = nil
            status = "\(title) er slettet fra iPhone. Dine færdige videoer er bevaret."
            if !removed.retained.isEmpty { status += " Fælles modelfiler er bevaret til andre modeller." }
        } catch {
            status = ""
            notice = "Videomodellen kunne ikke slettes helt. " + error.localizedDescription
            AppDiagnostics.record(error)
        }
    }

    func stop() { interrupt(.manual) }
    func stopForBackground() { interrupt(.background) }

    private func interrupt(_ reason: Interruption) {
        guard busy, interruption == nil else { return }
        interruption = reason; stopping = true; fraction = nil
        switch reason {
        case .memoryPressure: status = "iOS melder kritisk RAM-pres · stopper sikkert…"
        case .thermalPressure: status = "iPhone er for varm · stopper sikkert…"
        case .manual, .background: status = "Stopper…"
        }
        task?.cancel()
    }

    private func acceptsUpdate(_ id: UUID) -> Bool {
        operation == id && busy && interruption == nil && !discarded
    }

    func discard() {
        discarded = true
        stop()
        if let result { try? FileManager.default.removeItem(at: result); clearResult() }
    }

    func download() {
        download(forcePrepare: false)
    }
    func repair() { download(forcePrepare: true) }
    private func download(forcePrepare: Bool) {
        guard !busy, engine == .wan || OfflineVideoRuntime.available else { return }
        let selectedEngine = engine
        let id = begin("Klargør hentning…")
        task = Task {
            defer { finish(id) }
            do {
                if selectedEngine == .fastWan {
                    try await OfflineVideoRuntime.download(to: Self.fastWanRoot) { message, progress in
                        Task { @MainActor in
                            guard self.acceptsUpdate(id) else { return }
                            self.status = message; self.fraction = progress
                        }
                    }
                    try Task.checkCancellation()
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
                        guard self.acceptsUpdate(id) else { return }
                        switch state {
                        case .resolving: self.status = "Finder videomodellen…"; self.fraction = nil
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
            } catch {
                if Task.isCancelled || error is CancellationError {
                    status = "Hentningen er stoppet. Færdige filer er bevaret."
                } else {
                    status = ""
                    recordModelProblem(error, engine: selectedEngine)
                    notice = "Videomodellen kunne ikke hentes: " + error.localizedDescription
                }
            }
        }
    }

    func generate(prompt: String, length: PhoneVideoLength, using requested: Engine? = nil, settings: Settings = Settings(),
                  completion: (@MainActor (URL?) -> Void)? = nil) {
        let selectedEngine = requested ?? engine
        guard !busy, settings.valid(fast: selectedEngine == .fastWan), Self.isInstalled(selectedEngine), case .success(let text) = PhoneVideoPrompt.validate(prompt)
        else { completion?(nil); return }
        let id = begin("Venter på ledig RAM til video…")
        // One seed per attempt, chosen here so the exact value the engine
        // runs with can be saved with the result and shown afterwards.
        let usedSeed: Int64 = settings.seed ?? (selectedEngine == .fastWan
            ? Int64.random(in: 1...Int64.max) : Int64(UInt32.random(in: 1...UInt32.max)))
        let minimumMiB: UInt64 = selectedEngine == .fastWan ? 6_000 : length.baseWanMinimumMiB
        let label = "Video · \(selectedEngine.title) på iPhone"
        let output = outputDirectory
        watchMemory(id)
        task = Task {
            var generated: URL?
            var committed = false
            defer {
                finish(id)
                completion?(committed && operation == id ? result : nil)
            }
            defer { if !committed, let generated { try? FileManager.default.removeItem(at: generated) } }
            do {
                let url = try await LocalCompute.run(minimumMiB: minimumMiB, label: label, prepare: {
                        await AgentVoiceDownload.releaseSynthesisResources()
                        try await PhoneSongEngine.shared.prepareMemory()
                    }) {
                    try Task.checkCancellation()
                    guard ProcessInfo.processInfo.thermalState != .critical else { throw PhoneVideoError.hot }
                    if selectedEngine == .fastWan {
                        self.sampleMemory(.loading)
                        self.status = "Indlæser FastWan og forstår din beskrivelse…"
                        LocalCompute.beginModelLoad()
                        let clip = try await OfflineVideoRuntime.generate(prompt: text, frames: length.rawValue, models: Self.fastWanRoot,
                            seed: usedSeed) { step, count in
                            Task { @MainActor in
                                guard self.acceptsUpdate(id), self.memory.phase != .exporting,
                                      self.memory.phase != .decoding else { return }
                                LocalCompute.didLoadModel()
                                self.sampleMemory(step == count ? .decoding : .sampling)
                                self.status = step == count ? "Fremkalder video…" : "FastWan · trin \(step) af \(count)"
                                self.fraction = step == count ? nil : Double(step) / Double(max(1, count))
                            }
                        }
                        try Task.checkCancellation()
                        self.sampleMemory(.exporting); self.status = "Gemmer video på iPhone…"; self.fraction = nil
                        let export = Task.detached(priority: .userInitiated) { try await PhoneVideoExport.write(clip, length: length, root: output) }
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
                    let images = try await self.renderFrames(prompt: text, frames: length.rawValue, root: root, operation: id, seed: UInt32(usedSeed), settings: settings)
                    try Task.checkCancellation()
                    self.sampleMemory(.exporting)
                    self.status = "Gemmer video på iPhone…"; self.fraction = nil
                    let export = Task.detached(priority: .userInitiated) { try await PhoneVideoExport.write(images, length: length, root: output, width: settings.width, height: settings.height) }
                    let exported = try await withTaskCancellationHandler { try await export.value } onCancel: { export.cancel() }
                    // Own the file before LocalCompute performs its final cancellation
                    // check. A stop at this boundary must not leave an orphaned MP4.
                    generated = exported
                    return exported
                }
                try Task.checkCancellation()
                if !persistResult, let previous = result { try? FileManager.default.removeItem(at: previous) }
                resultPrompt = text
                resultSeed = usedSeed
                let context = ResultContext(filename: url.lastPathComponent, prompt: text, seed: usedSeed,
                                            engineID: selectedEngine.rawValue, frames: length.rawValue, settings: settings)
                recipe = context
                result = url
                committed = true
                if persistResult {
                    UserDefaults.standard.set(url.lastPathComponent, forKey: Self.lastResultKey)
                    do {
                        try Self.contextStore.write(context, to: Self.recipeFile(url))
                        try Self.contextStore.write(context, to: Self.resultContext)
                    } catch { AppDiagnostics.record(error) }
                    // Same completion notification as the clip track (kind
                    // "video"), with a fixed title and no prompt or result
                    // content. Private sessions never persist a result
                    // (persistResult == false), so they never reach this.
                    Task { await JobNotifications.shared.completed(kind: "video", server: "phone",
                                                                   id: url.lastPathComponent, title: "Din video er klar") }
                }
                let dimensions = selectedEngine == .fastWan ? "\(OfflineVideoRuntime.width) × \(OfflineVideoRuntime.height)" : "\(settings.width) × \(settings.height)"
                status = "Klar · \(length.title) · \(PhoneVideoLength.framesPerSecond) fps · \(dimensions) · uden PC"
            } catch {
                if Task.isCancelled || error is CancellationError {
                    status = switch interruption {
                    case .memoryPressure: "Videoen blev stoppet af kritisk RAM-pres. Modellen er bevaret."
                    case .thermalPressure: "Videoen blev stoppet, fordi iPhone blev for varm. Lad den køle af, og prøv igen."
                    case .background: "Videoen blev stoppet, da appen gik i baggrunden. Beskrivelsen er stadig her."
                    default: "Videoforsøget er stoppet. Modellen er bevaret."
                    }
                } else {
                    status = ""
                    recordModelProblem(error, engine: selectedEngine)
                    if case .lowMemory? = error as? LocalComputeError {
                        let failure = LocalCompute.lastMemoryFailure
                        let available = failure?.label == label ? failure?.availableMiB : nil
                        let headroom = available.map { " Der var \($0) MiB til rådighed, og motoren krævede mindst \(minimumMiB) MiB." } ?? ""
                        let canTryShorter = selectedEngine == .wan && length == .threeSeconds
                            && (available ?? 0) >= PhoneVideoLength.twoSeconds.baseWanMinimumMiB
                        let retry = canTryShorter ? " Prøv 2 sekunder." : " Prøv igen, når der er mere RAM til rådighed."
                        notice = "Videoen kunne ikke starte med den ledige RAM." + headroom + retry + " Modellen er bevaret."
                    } else {
                        AppDiagnostics.record(error)
                        notice = "Video kunne ikke laves på iPhone: " + error.localizedDescription
                    }
                }
            }
        }
    }

    fileprivate func runReferenceProbe(prompt: String, photos: [Data], length: WanReferenceVideoProbe.Length) {
        guard !busy, WanReferenceVideoProbe.available, (1...2).contains(photos.count),
              case .success(let text) = PhoneVideoPrompt.validate(prompt),
              text.utf8.count <= WanReferenceVideoProbe.promptByteLimit else { return }
        let id = begin("Venter på ledig RAM til referencevideo…")
        let label = "Video · VACE-prøve"
        watchMemory(id)
        task = Task {
            defer { finish(id) }
            var generated: URL?
            defer { if let generated { try? FileManager.default.removeItem(at: generated) } }
            do {
                let ready = try await LocalCompute.run(minimumMiB: length.minimumHeadroomMiB,
                    label: label, prepare: {
                        await AgentVoiceDownload.releaseSynthesisResources()
                        try await PhoneSongEngine.shared.prepareMemory()
                    }) {
                    guard ProcessInfo.processInfo.thermalState != .critical else { throw PhoneVideoError.hot }
                    let frames = try photos.map(PhoneReferencePhoto.makeRaster)
                    self.sampleMemory(.loading)
                    self.status = "Kontrollerer de lokale modelfiler…"
                    LocalCompute.beginModelLoad()
                    let clip = try await WanReferenceVideoProbe.render(start: frames[0],
                        end: frames.count == 2 ? frames[1] : nil, prompt: text, length: length, seed: 7,
                        onRenderStart: {
                            Task { @MainActor in
                                guard self.acceptsUpdate(id), self.memory.phase == .loading else { return }
                                self.sampleMemory(.sampling)
                                self.status = "Genererer \(length.frameCount) videobilleder på iPhone…"
                            }
                        },
                        modelFolder: Self.referenceProbeRoot, sharedModelFolder: Self.fastWanRoot)
                    LocalCompute.didLoadModel()
                    try Task.checkCancellation()
                    self.sampleMemory(.exporting)
                    self.status = "Gemmer prøven på iPhone…"
                    let output = self.outputDirectory
                    let export = Task.detached(priority: .userInitiated) {
                        try await PhoneVideoExport.writeProbe(clip, length: length, root: output)
                    }
                    let file = try await withTaskCancellationHandler { try await export.value } onCancel: { export.cancel() }
                    generated = file
                    return file
                }
                try Task.checkCancellation()
                if let previous = result { try? FileManager.default.removeItem(at: previous) }
                result = ready
                recipe = nil; resultSeed = nil
                resultPrompt = text
                generated = nil
                status = "Prøve færdig · \(length.frameCount) billeder · 128 × 128 · uden PC"
            } catch {
                status = ""
                if Task.isCancelled || error is CancellationError {
                    notice = switch interruption {
                    case .memoryPressure: "iPhone meldte kritisk RAM-pres. Videoprøven blev stoppet."
                    case .thermalPressure: "iPhone blev for varm til at fortsætte videoprøven."
                    case .background: "Videoprøven blev stoppet, da appen gik i baggrunden."
                    default: "Videoprøven blev stoppet. Modelfilerne er bevaret."
                    }
                } else if case .lowMemory? = error as? LocalComputeError {
                    let failure = LocalCompute.lastMemoryFailure
                    if failure?.label == label, let available = failure?.availableMiB {
                        notice = "Videoprøven kræver \(length.minimumHeadroomMiB) MiB. Der var \(available) MiB ledig."
                    } else {
                        notice = "Videoprøven kunne ikke starte med den ledige RAM."
                    }
                } else {
                    AppDiagnostics.record(error)
                    notice = "Videoprøven kunne ikke gennemføres. " + error.localizedDescription
                }
            }
        }
    }

    private func recordModelProblem(_ error: Error, engine: Engine) {
        guard engine == .fastWan, let failure = error as? PhoneVideoFailure else { return }
        switch failure {
        case .missing, .invalidModel: needsRepair = true
        default: break
        }
    }

    /// Fresh environment + zero retained weights cache, inside LocalCompute's
    /// exclusive slot. SDK globals are restored on success, error and cancellation.
    /// Do not keep this pipeline alive during MP4 export.
    private func renderFrames(prompt: String, frames: Int, root: URL, operation id: UUID, seed: UInt32, settings: Settings) async throws -> [MediaGenerationPipeline.Result] {
        let priorCache = MediaGenerationEnvironment.default.maxTotalWeightsCacheSize
        MediaGenerationEnvironment.default.maxTotalWeightsCacheSize = 0
        defer { MediaGenerationEnvironment.default.maxTotalWeightsCacheSize = priorCache }
        sampleMemory(.loading)
        LocalCompute.beginModelLoad()
        var pipeline = try await MediaGenerationPipeline.fromPretrained(Self.model, backend: .local(directory: root.path))
        LocalCompute.didLoadModel()
        try Task.checkCancellation()
        pipeline.configuration.width = settings.width
        pipeline.configuration.height = settings.height
        pipeline.configuration.numFrames = frames
        pipeline.configuration.fps = Int(PhoneVideoLength.framesPerSecond)
        pipeline.configuration.steps = settings.steps
        pipeline.configuration.guidanceScale = .init(settings.guidance)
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
        pipeline.configuration.seed = seed
        pipeline.configuration.tiledDecoding = true
        pipeline.configuration.decodingTileWidth = 256
        pipeline.configuration.decodingTileHeight = 256
        pipeline.configuration.decodingTileOverlap = 64
        return try await pipeline.generate(prompt: prompt,
            negativePrompt: "blurry, noise, flickering, distorted, watermark, subtitles") { state in
            Task { @MainActor in
                guard self.acceptsUpdate(id), self.memory.phase != .exporting else { return }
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
        sampleMemory(.preparation)
        memoryWatch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.acceptsUpdate(id) else { return }
                self.sampleMemory()
                if ProcessInfo.processInfo.thermalState == .critical {
                    self.interrupt(.thermalPressure)
                    return
                }
            }
        }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .main)
        pressure.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self, self.acceptsUpdate(id) else { return }
                self.interrupt(.memoryPressure)
            }
        }
        pressureWatch = pressure
        pressure.resume()
    }

    func deleteResult() {
        guard !busy, let result else { return }
        do {
            try FileManager.default.removeItem(at: result)
            clearResult()
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            clearResult()
        } catch {
            notice = "Videoen kunne ikke slettes: " + error.localizedDescription
        }
    }

    private func clearResult() {
        if persistResult, let result { Self.forgetRecipe(result) }
        result = nil; resultPrompt = nil; resultSeed = nil; recipe = nil
        if persistResult {
            UserDefaults.standard.removeObject(forKey: Self.lastResultKey)
            do { try Self.contextStore.delete(Self.resultContext) }
            catch { AppDiagnostics.record(error) }
        }
    }
    private func begin(_ message: String) -> UUID {
        memory = PhoneVideoMemory(); interruption = nil; stopping = false; needsRepair = false
        operation = UUID(); discarded = false; busy = true; notice = nil; fraction = nil; started = Date(); status = message
        PhoneVideoModelActivity.begin(operation)
        return operation
    }
    private func finish(_ id: UUID) {
        guard operation == id else { return }
        PhoneVideoModelActivity.finish(id)
        if memoryWatch != nil {
            sampleMemory()
            // Same numeric-only readings for public and private jobs; no prompt or path.
            AppDiagnostics.recordVideoResources(memory)
        }
        memoryWatch?.cancel(); memoryWatch = nil
        pressureWatch?.cancel(); pressureWatch = nil
        busy = false; stopping = false; fraction = nil; task = nil
        if discarded, let result { try? FileManager.default.removeItem(at: result); clearResult() }
        refresh()
    }
}

private enum PhoneVideoError: LocalizedError {
    case missing, frames, export, invalidVideo, hot
    var errorDescription: String? {
        switch self {
        case .missing: "Modelfiler mangler. Tryk Hent videomodel for at fuldføre dem."
        case .frames: "Motoren returnerede en ufuldstændig billedsekvens. Prøv at lave klippet igen."
        case .export: "Videofilen kunne ikke skrives. Kontrollér ledig lagerplads."
        case .invalidVideo: "Den gemte fil havde ikke den forventede længde eller et læsbart videospor. Prøv at lave klippet igen."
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

enum PhoneVideoExport {
    /// The pinned SDK splits temporal results into one CPU tensor per frame.
    /// Encode each actual frame, never duplicate the first image as a video.
    static func write(_ frames: [MediaGenerationPipeline.Result], length: PhoneVideoLength, root: URL, width: Int = 512, height: Int = 320) async throws -> URL {
        guard frames.count == length.rawValue, let first = frames.first,
              first.width == width, first.height == height,
              frames.allSatisfy({ $0.width == first.width && $0.height == first.height &&
                  $0.tensor.shape.count == 4 && $0.tensor.shape[0] == 1 &&
                  $0.tensor.shape[1] == first.height && $0.tensor.shape[2] == first.width &&
                  $0.tensor.shape[3] == 3 }) else { throw PhoneVideoError.frames }
        return try await write(width: first.width, height: first.height, frameCount: length.rawValue, root: root,
                               acceptsDuration: length.acceptsExportDuration) { index, output, stride in
            let frame = frames[index]
            return frame.tensor.withUnsafeBytes { bytes in
                PhoneVideoPixels.copyRGB(bytes.bindMemory(to: type(of: frame.tensor[0, 0, 0, 0])),
                    width: first.width, height: first.height, to: output, bytesPerRow: stride)
            }
        }
    }
    static func write(_ clip: PhoneVideoClip, length: PhoneVideoLength, root: URL) async throws -> URL {
        guard clip.isComplete(expectedFrames: length.rawValue) else { throw PhoneVideoError.frames }
        return try await writeRGB(clip, root: root, acceptsDuration: length.acceptsExportDuration)
    }

    static func writeProbe(_ clip: PhoneVideoClip, length: WanReferenceVideoProbe.Length, root: URL) async throws -> URL {
        guard length.matches(clip) else { throw PhoneVideoError.frames }
        return try await writeRGB(clip, root: root, acceptsDuration: length.acceptsDuration)
    }

    private static func writeRGB(_ clip: PhoneVideoClip, root: URL,
                                 acceptsDuration: (Double) -> Bool) async throws -> URL {
        try await write(width: clip.width, height: clip.height, frameCount: clip.frames.count,
                        frameRate: Int32(clip.fps), root: root,
                        acceptsDuration: acceptsDuration) { index, output, stride in
            clip.frames[index].withUnsafeBytes { bytes in
                PhoneVideoPixels.copyRGB8(bytes.bindMemory(to: UInt8.self), width: clip.width, height: clip.height,
                                         to: output, bytesPerRow: stride)
            }
        }
    }
    static func write(width: Int, height: Int, frameCount: Int,
                              frameRate: Int32 = PhoneVideoLength.framesPerSecond,
                              root: URL,
                              acceptsDuration: (Double) -> Bool,
                              fill: (Int, UnsafeMutableRawBufferPointer, Int) throws -> Bool) async throws -> URL {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(UUID().uuidString + ".mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        var completed = false
        defer {
            if !completed {
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: url)
            }
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000,
                                               AVVideoExpectedSourceFrameRateKey: Int(frameRate)]
        ])
        // One frame is an exact number of ticks on both MP4 timelines.
        input.mediaTimeScale = frameRate * 100
        writer.movieTimeScale = input.mediaTimeScale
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
        var source = PhoneVideoFrameCheck(width: width, height: height, frameCount: frameCount, frameRate: frameRate)
        for index in 0..<frameCount {
            try Task.checkCancellation()
            let deadline = ContinuousClock.now.advanced(by: .seconds(30))
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < deadline else { throw writer.error ?? PhoneVideoError.export }
                try await Task.sleep(for: .milliseconds(20))
            }
            try autoreleasepool {
                guard let pool = adaptor.pixelBufferPool else { throw PhoneVideoError.export }
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { throw PhoneVideoError.export }
                let time = CMTime(value: Int64(index), timescale: frameRate)
                do {
                    guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw PhoneVideoError.export }
                    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
                    guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw PhoneVideoError.export }
                    let output = UnsafeMutableRawBufferPointer(start: base, count: CVPixelBufferGetDataSize(buffer))
                    let stride = CVPixelBufferGetBytesPerRow(buffer)
                    guard try fill(index, output, stride) else { throw PhoneVideoError.frames }
                    try source.append(UnsafeRawBufferPointer(output), bytesPerRow: stride, presentationTime: time.seconds)
                }
                guard adaptor.append(buffer, withPresentationTime: time) else { throw writer.error ?? PhoneVideoError.export }
            }
        }
        try source.finish()
        writer.endSession(atSourceTime: CMTime(value: Int64(frameCount), timescale: frameRate))
        input.markAsFinished()
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? PhoneVideoError.export }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let duration = try await asset.load(.duration)
        let playable = try await asset.load(.isPlayable)
        guard playable, acceptsDuration(duration.seconds),
              let track = try await asset.loadTracks(withMediaType: .video).first else { throw PhoneVideoError.invalidVideo }
        let size = try await track.load(.naturalSize)
        guard size.width == CGFloat(width), size.height == CGFloat(height) else { throw PhoneVideoError.invalidVideo }
        try checkDecodedFrames(of: asset, track: track, width: width, height: height,
                               expected: frameCount, frameRate: frameRate)
        try Task.checkCancellation()
        completed = true
        return url
    }

    private static func checkDecodedFrames(of asset: AVAsset, track: AVAssetTrack, width: Int, height: Int,
                                           expected: Int, frameRate: Int32) throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw PhoneVideoError.invalidVideo }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? PhoneVideoError.invalidVideo }
        defer { if reader.status == .reading { reader.cancelReading() } }

        var decoded = PhoneVideoFrameCheck(width: width, height: height, frameCount: expected, frameRate: frameRate)
        while true {
            try Task.checkCancellation()
            let read = try autoreleasepool { () throws -> Bool in
                guard let sample = output.copyNextSampleBuffer() else { return false }
                let invalid = PhoneVideoFrameCheck.Problem.unreadable(decoded.count + 1)
                guard CMSampleBufferGetNumSamples(sample) == 1,
                      let buffer = CMSampleBufferGetImageBuffer(sample),
                      CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
                      CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height,
                      CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw invalid }
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw invalid }
                let pixels = UnsafeRawBufferPointer(start: base, count: CVPixelBufferGetDataSize(buffer))
                try decoded.append(pixels, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                   presentationTime: CMSampleBufferGetPresentationTimeStamp(sample).seconds)
                return true
            }
            if !read { break }
        }
        guard reader.status == .completed else { throw reader.error ?? PhoneVideoError.invalidVideo }
        try decoded.finish()
    }
}

/// Respect the orientation reported by the player. The maximum bounds portrait
/// footage, while a wide movie needs only the space occupied by its picture.
@MainActor struct StudioFittedVideo: View {
    let player: AVPlayer
    @State private var ratio: CGFloat = 16.0 / 9.0

    var body: some View {
        VideoPlayer(player: player)
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxHeight: 420)
            .onReceive(player.publisher(for: \.currentItem)
                .map { item -> AnyPublisher<CGSize, Never> in
                    guard let item else { return Just(CGSize.zero).eraseToAnyPublisher() }
                    return item.publisher(for: \.presentationSize).eraseToAnyPublisher()
                }
                .switchToLatest()
                .removeDuplicates()
                .receive(on: RunLoop.main)) { size in
                    guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
                    let measured = size.width / size.height
                    if measured.isFinite, measured > 0, measured != ratio { ratio = measured }
                }
    }
}

@MainActor struct PhoneVideoPanel: View {
    @State private var advanced = PhoneVideoStudio.Settings()
    @State private var seedInput = ""
    @State private var restored = false
    private let initialRecipe: PhoneVideoStudio.ResultContext?
    private var selectedSettings: PhoneVideoStudio.Settings? {
        var value = advanced
        let text = seedInput.trimmingCharacters(in: .whitespacesAndNewlines)
        value.seed = Int64(text)
        if !text.isEmpty && value.seed == nil { return nil }
        return value.valid(fast: studio.engine == .fastWan) ? value : nil
    }
    private func restore(_ item: PhoneVideoStudio.ResultContext, start: Bool) {
        guard !studio.busy, let id = item.engineID, let engine = PhoneVideoStudio.Engine(rawValue: id),
              let frames = item.frames, let length = PhoneVideoLength(rawValue: frames), let seed = item.seed else { return }
        var config = item.settings ?? .init()
        config.seed = seed
        guard config.valid(fast: engine == .fastWan) else { return }
        studio.selectEngine(engine)
        guard studio.engine == engine else { return }
        advanced = config; seedInput = String(seed); studio.length = length
        prompt = item.prompt
        if start { studio.generate(prompt: item.prompt, length: length, using: engine, settings: config) }
    }
    private var advancedControls: some View {
        DisclosureGroup("Avanceret") {
            TextField("Seed · tilfældig", text: $seedInput).keyboardType(.numberPad)
                .textFieldStyle(.fadedTask)
            if selectedSettings == nil { Text("Vælg et positivt heltal inden for motorens grænse.").font(.caption) }
            if studio.engine == .wan {
                Picker("Format", selection: $advanced.portrait) {
                    Text("Bred").tag(false); Text("Høj").tag(true)
                }.pickerStyle(.segmented)
                Toggle("Kompakt · " + String(advanced.width) + " × " + String(advanced.height), isOn: $advanced.compact)
                Stepper("Trin · " + String(advanced.steps), value: $advanced.steps, in: 8...40)
                Stepper("Promptstyrke · " + String(advanced.guidance), value: $advanced.guidance, in: 1...10)
            } else {
                Text("FastWan har fast format og faste trin.").font(.caption)
            }
        }.disabled(studio.busy)
        .onAppear {
            if !restored, let item = initialRecipe { restored = true; restore(item, start: false) }
        }
    }
    @Binding var prompt: String
    let privateSession: Bool
    private let pcAvailable: Bool
    private let pcPhotoModesLocked: Bool
    private let openPCPhotoMode: ((Int) -> Void)?
    @StateObject private var studio: PhoneVideoStudio
    @State private var showReferenceProbe = false
    @State private var showPhotoTools = false
    @State private var showModelControls = false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @State private var modelToDelete: PhoneVideoStudio.Engine?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.fadedPalette) private var palette
    @State private var deletionTarget: URL?
    @State private var player: AVPlayer?
    @State private var previewRatio: CGFloat = 16.0 / 10.0
    @State private var previewIssue: String?
    @State private var wakeID = UUID()
    init(prompt: Binding<String>, initialRecipe: PhoneVideoStudio.ResultContext? = nil, privateSession: Bool = false, pcAvailable: Bool = false,
         pcPhotoModesLocked: Bool = false, openPCPhotoMode: ((Int) -> Void)? = nil) {
        self.initialRecipe = initialRecipe
        _prompt = prompt; self.privateSession = privateSession
        self.pcAvailable = pcAvailable
        self.pcPhotoModesLocked = pcPhotoModesLocked
        self.openPCPhotoMode = openPCPhotoMode
        _studio = StateObject(wrappedValue: privateSession ? PhoneVideoStudio(persistResult: false) : .shared)
    }
    private var promptProblem: String? {
        guard case .failure(let problem) = PhoneVideoPrompt.validate(prompt) else { return nil }
        return problem.localizedDescription
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            if palette.theme == .faded, let result = studio.result {
                videoPreview(result)
            }
            if studio.busy { activeVideoJob }
            generationCard
            if !privateSession, let result = studio.result {
                if let player {
                    StudioVideoCameraButton(source: result, aspectRatio: previewRatio, beforeOpen: { player.pause() })
                        .id(result)
                        .disabled(studio.busy)
                    StudioClipTransferButton(url: result, title: "Video fra iPhone", onPause: { player.pause() })
                        .id(result.absoluteString)
                        .disabled(studio.busy)
                }
                VideoVisualQualityReview(url: result, prompt: studio.resultPrompt,
                                         onSeek: seekToReviewFrame, onApplyPrompt: { prompt = $0 })
                    .id(result)
                    .disabled(studio.busy)
            }
        }
        .onAppear { studio.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: PhoneVideoModelStorage.didChange)) { _ in studio.refresh() }
        .confirmationDialog("Slet videomodel fra iPhone?", isPresented: Binding(
            get: { modelToDelete != nil }, set: { if !$0 { modelToDelete = nil } }),
            titleVisibility: .visible, presenting: modelToDelete) { model in
            Button("Slet \(model.title)", role: .destructive) { studio.deleteModel(model) }
            Button("Annuller", role: .cancel) { }
        } message: { model in
            Text("\(model.title) fjernes fra hele appen på denne iPhone. Du kan hente den igen. Dine videoer og modelfiler, som andre modeller bruger, bevares.")
        }
        .sheet(isPresented: $showReferenceProbe) { PhoneVideoReferenceProbePanel(prompt: prompt) }
        .task(id: studio.result) { await updatePreview(studio.result) }
        .onChange(of: studio.busy, initial: true) { ChatScreenWake.hold(wakeID, whileReplying: studio.busy && scenePhase == .active) }
        .onDisappear {
            // The result URL lives in the studio. Its .task recreates the
            // preview on return, so GPU/decoder buffers can be released now.
            releasePreview()
            ChatScreenWake.hold(wakeID, whileReplying: false)
            if privateSession { studio.discard() }
        }
        .onChange(of: scenePhase) {
            ChatScreenWake.hold(wakeID, whileReplying: studio.busy && scenePhase == .active)
            if scenePhase != .active { player?.pause() }
            if scenePhase == .background { studio.stopForBackground() }
        }
    }

    private func releasePreview() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private func updatePreview(_ file: URL?) async {
        guard !Task.isCancelled, studio.result == file else { return }
        releasePreview()
        previewIssue = nil
        guard let file else { return }
        do {
            let asset = AVURLAsset(url: file)
            guard try await asset.load(.isPlayable),
                  let track = try await asset.loadTracks(withMediaType: .video).first else { throw PhoneVideoError.invalidVideo }
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let frame = CGRect(origin: .zero, size: size).applying(transform)
            guard frame.width.isFinite, frame.height.isFinite, frame.width > 0, frame.height > 0 else { throw PhoneVideoError.invalidVideo }
            guard !Task.isCancelled, studio.result == file else { return }
            previewRatio = frame.width / frame.height
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        } catch {
            guard !Task.isCancelled, studio.result == file else { return }
            previewIssue = "Videoen kan ikke vises på denne iPhone. Lav klippet igen, eller slet filen herfra."
        }
    }

    private func seekToReviewFrame(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        player?.pause()
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    @ViewBuilder private func videoPreview(_ result: URL) -> some View {
        FadedSectionLabel(studio.busy ? "Sidste video" : "Din video")
        if let player {
            VideoPlayer(player: player).aspectRatio(previewRatio, contentMode: .fit).frame(maxHeight: 420)
                .clipShape(RoundedRectangle(cornerRadius: FadedRadius.medium))
            StudioFrameTimeline(file: result, player: player).id(result)
        } else if let previewIssue { FadedDetailText(previewIssue) }
        else { ProgressView("Åbner videoen…") }
        if let seed = studio.resultSeed {
            Text("Seed: \(seed)").font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
            if let item = studio.recipe, let raw = item.engineID, let engine = PhoneVideoStudio.Engine(rawValue: raw),
               PhoneVideoStudio.isInstalled(engine), item.filename == result.lastPathComponent {
                Button("Kør igen med samme seed", systemImage: "repeat") { restore(item, start: true) }
                    .disabled(studio.busy)
            }
        }
        ShareLink(item: result) { Label("Del video", systemImage: "square.and.arrow.up") }
            .frame(minHeight: 44)
    }

    private var activeVideoJob: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "movieclapper.fill").font(.title2).foregroundStyle(palette.cyan)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(studio.status).font(.subheadline.weight(.semibold))
                    if let progress = studio.fraction, progress.isFinite, (0...1).contains(progress) {
                        ProgressView(value: progress).tint(palette.cyan)
                            .accessibilityLabel("Aktuelt trin")
                    } else { ProgressView().accessibilityLabel("Arbejder") }
                    if let started = studio.started {
                        Text(started, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            FadedDetailText("Bliv i appen. Skærmen holdes vågen under arbejdet.")
            FadedSecondaryButton(studio.stopping ? "Stopper…" : "Stop", icon: "stop.circle", action: studio.stop)
                .disabled(studio.stopping)
            if !studio.memory.readings.isEmpty {
                DisclosureGroup("Hukommelse") {
                    Text("\(studio.memory.phase.title) · RAM-råderum \(studio.memory.availableMiB) MiB")
                        .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                }
            }
        }.padding(FadedSpacing.m)
            .fadedGlassSurface(radius: FadedRadius.medium, tint: palette.raised)
    }

    private var generationCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                if palette.theme == .faded && studio.result == nil && !studio.busy,
                   let art = MuseBoardPhoto.coast {
                    MuseThumbnail(image: art, height: 112)
                }
                FadedSectionLabel("Ny video på iPhone")
                if !privateSession && (openPCPhotoMode != nil || WanReferenceVideoProbe.available) {
                    photoTools
                }
                TextField("Hvad skal der ske i videoen?", text: $prompt, axis: .vertical)
                    .lineLimit(2...6).textFieldStyle(.fadedTask).disabled(studio.busy)
                VideoPromptTranslator(text: $prompt).disabled(studio.busy)
                advancedControls
                Label("Tekst til video · uden lyd", systemImage: "speaker.slash")
                    .font(.caption).foregroundStyle(palette.secondary)
                if !privateSession {
                    DisclosureGroup("Forbedr beskrivelsen") {
                        StudioVideoPromptCoach(prompt: $prompt, photoCount: 0, rendering: studio.busy)
                    }
                }
                StudioCameraPresetPicker(prompt: $prompt, disabled: studio.busy)
                Picker("Kliplængde", selection: $studio.length) {
                    ForEach(PhoneVideoLength.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 44, alignment: .leading)
                .disabled(studio.busy)
                if studio.ready {
                    DisclosureGroup(isExpanded: $showModelControls) {
                        modelSetup
                    } label: { Label(studio.engine.title + " · iPhone", systemImage: "cpu") }
                } else {
                    modelSetup
                }
                if !studio.busy && studio.ready {
                    Button("Lav video på iPhone", systemImage: "play.fill") { if let settings = selectedSettings { studio.generate(prompt: prompt, length: studio.length, settings: settings) } }
                        .buttonStyle(FadedButtonStyle(kind: .primary))
                        .disabled(promptProblem != nil || selectedSettings == nil)
                    if let promptProblem { FadedDetailText(promptProblem) }
                }
                if !studio.busy, !studio.status.isEmpty { FadedDetailText(studio.status) }
                if let notice = studio.notice { FadedToast(notice, tone: .info) }
                if studio.engine == .fastWan, studio.needsRepair, !studio.busy {
                    FadedSecondaryButton("Kontrollér og reparér FastWan", icon: "arrow.triangle.2.circlepath", action: studio.repair)
                }
                if let result = studio.result {
                    if palette.theme != .faded { videoPreview(result) }
                    Button("Slet video på iPhone", systemImage: "trash", role: .destructive) { deletionTarget = result }
                        .frame(minHeight: 44).disabled(studio.busy)
                        .confirmationDialog("Slet video på iPhone?", isPresented: Binding(
                            get: { deletionTarget != nil }, set: { if !$0 { deletionTarget = nil } }),
                            titleVisibility: .visible, presenting: deletionTarget) { url in
                            Button("Slet video", role: .destructive) {
                                guard !studio.busy, studio.result == url else { return }
                                player?.pause()
                                studio.deleteResult()
                            }
                        } message: { _ in
                            Text("Kun den viste video i FadedAI slettes. Modeller og kopier gemt i Fotos, Filer eller Klip bevares.")
                        }
                }
            }
        }
    }

    private var photoTools: some View {
        VStack(alignment: .leading, spacing: 10) {
            MusicPictureButton(title: showPhotoTools ? "Luk billedvalg" : "Video fra billeder",
                               art: .camera, symbol: "video", height: 128) {
                showPhotoTools.toggle()
            }
            if showPhotoTools {
                if let openPCPhotoMode {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                        MusicPictureButton(title: "Ét foto · PC", art: .photo, symbol: "photo", height: 104) {
                            openPCPhotoMode(1)
                        }
                        MusicPictureButton(title: "Start og slut · PC", art: .dawn, symbol: "photo.on.rectangle", height: 104) {
                            openPCPhotoMode(2)
                        }
                    }.disabled(pcPhotoModesLocked)
                    if !pcAvailable { Label("Forbind PC’en for at bruge billedvalgene.", systemImage: "desktopcomputer")
                        .font(.caption).foregroundStyle(palette.secondary) }
                }
                if WanReferenceVideoProbe.available {
                    FadedSecondaryButton("Test referencevideo på iPhone", icon: "photo.on.rectangle.angled") {
                        showReferenceProbe = true
                    }
                }
            }
        }
        .disabled(studio.busy)
        .animation(reducedMotion || calmMotion ? nil : .easeInOut(duration: 0.18), value: showPhotoTools)
    }

    private var modelSetup: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if OfflineVideoRuntime.available {
                Picker("Videomodel", selection: Binding(get: { studio.engine }, set: studio.selectEngine)) {
                    ForEach(PhoneVideoStudio.Engine.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu).frame(minHeight: 44, alignment: .leading).disabled(studio.busy)
            } else {
                Text(studio.engine.title).font(.subheadline.weight(.semibold))
            }
            if studio.engine == .fastWan {
                FadedDetailText("FastWan er et forsøg. Vælg Wan 2.1, hvis klippet får tydelige artefakter eller bevægelsen rammer skævt.")
            }
            FadedBadge(studio.ready ? "Gemt på iPhone" : "Kræver modelhentning", tone: studio.ready ? .success : .info)
            if !studio.modelStorage.removable.isEmpty {
                Button(role: .destructive) { modelToDelete = studio.engine } label: {
                    Label("Slet videomodel · \(ByteCountFormatter.string(fromByteCount: studio.modelStorage.bytes, countStyle: .file))",
                          systemImage: "trash")
                        .frame(minHeight: 44, alignment: .leading)
                }
                .disabled(studio.busy)
                FadedDetailText("Dine færdige videoer bevares. Vælg derefter en anden model ovenfor og tryk Hent videomodel.")
            }
            if !studio.modelStorage.retained.isEmpty {
                FadedDetailText("\(ByteCountFormatter.string(fromByteCount: studio.modelStorage.retainedBytes, countStyle: .file)) er fælles filer til andre modeller og bliver bevaret.")
            }
            if !studio.ready && !studio.busy && !studio.needsRepair {
                FadedDetailText(studio.engine == .fastWan
                    ? "Ca. 9,7 GB at hente. Første klargøring bruger op til ca. 21 GB ledig lagerplads."
                    : "Modelfilerne fylder flere GB på iPhone. Bliv i appen under hentning.")
                Button("Hent videomodel", systemImage: "arrow.down.circle", action: studio.download)
                    .buttonStyle(FadedButtonStyle(kind: .primary))
            }
            DisclosureGroup("Om videomodellen") {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    FadedDetailText("Hentede modeller kan bruges på tværs af appen.")
                    FadedDetailText(WanReferenceVideoProbe.available
                        ? "En kort referenceprøve kan afprøves på iPhone. Brug PC’en til længere klip."
                        : "Referencebilleder kræver PC-motoren. Hastighed og ledig RAM afhænger af din iPhone.")
                    if let url = URL(string: studio.engine == .wan ? "https://huggingface.co/Wan-AI/Wan2.1-T2V-1.3B"
                                     : "https://huggingface.co/FastVideo/FastWan2.1-T2V-1.3B-Diffusers") {
                        Link("Model og licens", destination: url).frame(minHeight: 44)
                    }
                }.padding(.top, FadedSpacing.s)
            }
        }
    }
}

private enum PhoneReferencePhoto {
    static func makeRaster(_ data: Data) throws -> Data {
        let side = WanReferenceVideoProbe.canvasSize
        let size = CGFloat(side)
        guard let image = UIImage(data: data)?.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw WanReferenceVideoProbe.Failure.invalidInput }
        let scale = min(size / CGFloat(image.width), size / CGFloat(image.height))
        let width = CGFloat(image.width) * scale
        let height = CGFloat(image.height) * scale
        let frame = CGRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height)
        var storage = Data(count: side * side * 4)
        let drew = storage.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> Bool in
            let format = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: space, bitmapInfo: format) else { return false }
            context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            context.interpolationQuality = .high
            context.draw(image, in: frame)
            return true
        }
        guard drew else { throw WanReferenceVideoProbe.Failure.invalidInput }
        var rgb = Data(capacity: side * side * 3)
        for offset in stride(from: 0, to: storage.count, by: 4) {
            rgb.append(contentsOf: storage[offset..<(offset + 3)])
        }
        return rgb
    }
}

@MainActor private struct PhoneVideoReferenceProbePanel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.fadedPalette) private var palette
    @StateObject private var studio = PhoneVideoStudio(persistResult: false)
    @State private var prompt: String
    @State private var length = WanReferenceVideoProbe.Length.quick
    @State private var photos: [PhotosPickerItem] = []
    @State private var loaded: [PhotosPickerItem] = []
    @State private var references: [Data] = []
    @State private var choosingModel = false
    @State private var modelPresent = false
    @State private var sharedPresent = false
    @State private var modelStorage = PhoneVideoModelStorage.Inventory()
    @State private var deletingModel = false
    @State private var setupTask: Task<Void, Never>?
    @State private var setupID = UUID()
    @State private var setupStatus = ""
    @State private var setupProgress: Double?
    @State private var issue: String?
    @State private var player: AVPlayer?
    @State private var wakeID = UUID()

    init(prompt: String) { _prompt = State(initialValue: prompt) }

    private var busy: Bool { setupTask != nil || studio.busy }
    private var startProblem: String? {
        if !modelPresent { return "Importér VACE-modellen for at starte." }
        if !sharedPresent { return "Hent de fælles modelfiler for at starte." }
        if loaded != photos { return "Billederne klargøres stadig." }
        if references.isEmpty { return "Vælg et startbillede." }
        switch PhoneVideoPrompt.validate(prompt) {
        case .failure(let problem): return problem.localizedDescription
        case .success(let text):
            return text.utf8.count > WanReferenceVideoProbe.promptByteLimit ? "Forkort beskrivelsen." : nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                FadedCard {
                    VStack(alignment: .leading, spacing: FadedSpacing.m) {
                        FadedDetailText("Prøv motoren med ét eller to billeder. Start med den korte prøve for at måle, hvordan din iPhone klarer det.")
                        modelSetup
                        referencePicker
                        TextField("Hvad skal bevæge sig?", text: $prompt, axis: .vertical)
                            .lineLimit(2...5).textFieldStyle(.fadedTask).disabled(busy)
                        Picker("Prøvens længde", selection: $length) {
                            Text("Kort · 0,3 sek.").tag(WanReferenceVideoProbe.Length.quick)
                            Text("2 sek.").tag(WanReferenceVideoProbe.Length.twoSeconds)
                        }
                        .pickerStyle(.segmented).frame(minHeight: 44).disabled(busy)
                        probeAction
                        lastProbeMeasurements
                        if let issue { FadedToast(issue, tone: .info) }
                        if let notice = studio.notice { FadedToast(notice, tone: .info) }
                        if let player, let result = studio.result {
                            VideoPlayer(player: player).aspectRatio(1, contentMode: .fit).frame(maxHeight: 300)
                            StudioFrameTimeline(file: result, player: player).id(result)
                            ShareLink(item: result) { Label("Gem eller del prøven", systemImage: "square.and.arrow.up") }
                                .frame(minHeight: 44)
                            Button("Slet videoprøven", systemImage: "trash", role: .destructive) {
                                player.pause(); studio.deleteResult()
                            }.frame(minHeight: 44).disabled(busy)
                        }
                    }
                }
                .padding(FadedSpacing.m)
            }
            .background { FadedBackground() }
            .foregroundStyle(palette.text)
            .navigationTitle("Referencevideo · prøve")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
        .fileImporter(isPresented: $choosingModel, allowedContentTypes: [.data], onCompletion: importModel)
        .onAppear(perform: refreshModels)
        .onReceive(NotificationCenter.default.publisher(for: PhoneVideoModelStorage.didChange)) { _ in refreshModels() }
        .confirmationDialog("Slet VACE-prøvens model?", isPresented: $deletingModel, titleVisibility: .visible) {
            Button("Slet referencevideomodellen", role: .destructive) {
                studio.deleteReferenceModel(); refreshModels(); issue = studio.status.isEmpty ? nil : studio.status
            }
        } message: { Text("Modellen fjernes fra iPhone. Færdige videoer og filer, som FastWan bruger, bevares. Din originale fil i Filer ændres ikke.") }
        .task(id: photos) { await loadPhotos(photos) }
        .onChange(of: studio.result) { player = studio.result.map { AVPlayer(url: $0) } }
        .onChange(of: studio.busy) { ChatScreenWake.hold(wakeID, whileReplying: studio.busy && scenePhase == .active) }
        .onChange(of: scenePhase) {
            if scenePhase != .active { player?.pause() }
            if scenePhase == .background { studio.stopForBackground() }
            ChatScreenWake.hold(wakeID, whileReplying: studio.busy && scenePhase == .active)
        }
        .onDisappear {
            setupTask?.cancel()
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
            studio.discard()
            ChatScreenWake.hold(wakeID, whileReplying: false)
        }
    }

    @ViewBuilder private var referencePicker: some View {
        PhotosPicker(selection: $photos, maxSelectionCount: 2, selectionBehavior: .ordered, matching: .images) {
            Label(photos.isEmpty ? "Vælg startbillede" : "Skift billeder", systemImage: "photo.on.rectangle")
                .font(.headline).foregroundStyle(.white).padding(12)
                .frame(maxWidth: .infinity, minHeight: photos.isEmpty ? 110 : 52, alignment: .bottomLeading)
                .background {
                    Color.black.overlay {
                        if let art = MuseTool.photo.artwork {
                            art.resizable().scaledToFill()
                        }
                    }.overlay(LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.85)],
                                              startPoint: .top, endPoint: .bottom))
                }
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(MusePress()).disabled(busy)
        Text("Billede 2 er valgfrit og bliver slutbilledet.").font(.caption).foregroundStyle(palette.secondary)
        if loaded != photos {
            ProgressView("Klargør billeder…")
        } else if !references.isEmpty {
            HStack {
                ForEach(references.indices, id: \.self) { i in
                    if let image = UIImage(data: references[i]) {
                        VStack {
                            Image(uiImage: image).resizable().scaledToFit().frame(height: 76)
                                .accessibilityHidden(true)
                            Text(i == 0 ? "Start" : "Slut").font(.caption)
                        }
                    }
                }
            }
            if references.count == 2 {
                Button("Byt start og slut", systemImage: "arrow.left.arrow.right") { references.swapAt(0, 1) }
                    .frame(minHeight: 44).disabled(busy)
            }
        }
    }

    @ViewBuilder private var probeAction: some View {
        if studio.busy {
            ProgressView(studio.status)
            if let started = studio.started {
                Text(started, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
            }
            if !studio.memory.readings.isEmpty {
                Text("RAM-råderum \(studio.memory.availableMiB) MiB")
                    .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
            }
            FadedSecondaryButton("Stop prøve", icon: "stop.circle", action: studio.stop).disabled(studio.stopping)
        } else {
            Button("Lav videoprøve", systemImage: "film") {
                player?.pause()
                studio.runReferenceProbe(prompt: prompt, photos: references, length: length)
            }
            .buttonStyle(FadedButtonStyle(kind: .primary))
            .disabled(busy || startProblem != nil)
            if !busy, issue == nil, loaded == photos, let startProblem {
                FadedDetailText(startProblem)
            }
            if !studio.status.isEmpty { FadedDetailText(studio.status) }
        }
    }

    @ViewBuilder private var lastProbeMeasurements: some View {
        let memory = studio.memory
        if !busy, !memory.readings.isEmpty {
            DisclosureGroup("Målinger fra seneste forsøg") {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    FadedDetailText("Køretid · \(memory.elapsedSeconds) sek.")
                    if let peak = memory.readings.values.compactMap(\.highestFootprintMiB).max() {
                        FadedDetailText("Højeste målte RAM-forbrug · \(peak) MiB")
                    }
                    if let headroom = memory.readings.values.map(\.lowestAvailableMiB).min() {
                        FadedDetailText("Mindste målte RAM-råderum · \(headroom) MiB")
                    }
                    ShareLink(item: memory.summary) {
                        Label("Del målinger", systemImage: "square.and.arrow.up")
                    }
                    .frame(minHeight: 44)
                }
                .padding(.top, FadedSpacing.s)
            }
        }
    }

    private var modelSetup: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if !modelPresent {
                FadedDetailText("Vælg \(WanReferenceVideoProbe.modelFilename) fra Filer · 1,23 GB.")
            }
            FadedSecondaryButton(modelPresent ? "Skift VACE-model fra Filer" : "Importér VACE-model fra Filer",
                                 icon: "arrow.down.doc") { choosingModel = true }
                .disabled(busy)
            FadedSecondaryButton(sharedPresent ? "Kontrollér fælles modelfiler" : "Hent fælles modelfiler · ca. 3,8 GB",
                                 icon: "arrow.down.circle") { downloadShared() }
                .disabled(busy)
            if setupTask != nil {
                ProgressView(value: setupProgress) { Text(setupStatus) }
                FadedSecondaryButton("Stop klargøring", icon: "stop.circle") { setupTask?.cancel() }
            }
            if !modelStorage.removable.isEmpty {
                Button("Slet referencevideomodel · \(ByteCountFormatter.string(fromByteCount: modelStorage.bytes, countStyle: .file))",
                       systemImage: "trash", role: .destructive) { deletingModel = true }
                    .frame(minHeight: 44).disabled(busy)
            }
        }
    }

    private func refreshModels() {
        modelPresent = WanReferenceVideoProbe.hasTransformer(in: PhoneVideoStudio.referenceProbeRoot)
        sharedPresent = WanReferenceVideoProbe.hasSharedModels(in: PhoneVideoStudio.fastWanRoot)
        modelStorage = (try? PhoneVideoModelStorage.referenceInventory(at: PhoneVideoStudio.modelLocations)) ?? .init()
    }

    private func importModel(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            beginSetup("Kopierer og kontrollerer VACE-modellen…") { _ in
                try await WanReferenceVideoProbe.importTransformer(url, to: PhoneVideoStudio.referenceProbeRoot)
            }
        case .failure(let error):
            issue = "VACE-modellen kunne ikke importeres. " + error.localizedDescription
        }
    }

    private func downloadShared() {
        beginSetup("Finder fælles modelfiler…") { id in
            try await WanReferenceVideoProbe.downloadSharedModels(to: PhoneVideoStudio.fastWanRoot) { message, progress in
                Task { @MainActor in
                    guard setupID == id, setupTask != nil else { return }
                    setupStatus = message
                    setupProgress = progress
                }
            }
        }
    }

    private func beginSetup(_ label: String, work: @escaping @MainActor (UUID) async throws -> Void) {
        guard !busy else { return }
        let id = UUID()
        setupID = id
        PhoneVideoModelActivity.begin(id)
        setupStatus = label
        setupProgress = nil
        issue = nil
        setupTask = Task {
            defer { PhoneVideoModelActivity.finish(id); setupTask = nil; refreshModels() }
            do { try await work(id) }
            catch { if !Task.isCancelled { issue = "Opsætningen kunne ikke gennemføres. " + error.localizedDescription } }
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        guard items == photos, !Task.isCancelled else { return }
        issue = nil
        references = []
        do {
            var data: [Data] = []
            for item in items {
                guard let photo = try await item.loadTransferable(type: StudioPhotoInput.self) else {
                    throw WanReferenceVideoProbe.Failure.invalidInput
                }
                data.append(photo.data)
            }
            try Task.checkCancellation()
            guard items == photos else { return }
            references = data
            loaded = items
        } catch {
            guard items == photos, !Task.isCancelled else { return }
            loaded = items
            issue = "Et af billederne kunne ikke åbnes. Vælg billederne igen."
        }
    }
}
