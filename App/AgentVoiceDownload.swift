import SwiftUI
import CryptoKit
import OfflineVoiceRuntime
import FadedAISpeakerRuntime
import FadedAICloneRuntime

struct DownloadedAgentVoice: Identifiable, Equatable {
    let code: String
    static let presets = ["F1","F2","F3","F4","F5","M1","M2","M3","M4","M5"].map(Self.init(code:))
    static var all: [Self] { presets + ((try? ClonedVoice.Store().list()) ?? []).filter { $0.previewApproved && ClonedVoice.Store().ready($0.id) }.map { Self(code: "clone." + $0.id.uuidString.lowercased()) } }
    @MainActor static var playable: [Self] { playable(in: "da-DK") }
    var cloneID: UUID? { code.hasPrefix("clone.") ? UUID(uuidString: String(code.dropFirst(6))) : nil }
    var engine: NativeVoicePack? {
        guard code.hasPrefix("native."), let part = code.split(separator: ".").dropFirst().first else { return nil }
        return NativeVoicePack(rawValue: String(part))
    }
    var speaker: String { String(code.split(separator: ".", maxSplits: 2).last ?? "") }
    var fixedLanguage: String? {
        switch engine {
        case .phonon, .pocket: "en-US"
        case .plapre: "da-DK"
        default: nil
        }
    }
    var isAutomatic: Bool { ["voice.auto", "voice.fast", "voice.natural"].contains(code) }
    var id: String {
        if isAutomatic || engine != nil { return code }
        return cloneID.map { "chatterbox-" + $0.uuidString.lowercased() } ?? ("supertonic3-" + code)
    }
    var name: String {
        if isAutomatic { return code == "voice.fast" ? "Hurtigst" : code == "voice.natural" ? "Mest naturlig" : "Auto · iPhone" }
        if engine == .phonon && speaker.hasPrefix("en_us_") { return "Phonon · " + String(speaker.dropFirst(6)) + " (USA)" }
        if let engine { return engine.name + " · " + speaker.replacingOccurrences(of: "_", with: " ") }
        if let cloneID { return (try? ClonedVoice.Store().list())?.first { $0.id == cloneID }?.name ?? "Egen stemme" }
        return (code.hasPrefix("F") ? "Kvindelig stemme " : "Mandlig stemme ") + String(code.suffix(1))
    }
    var label: String {
        if engine == .plapre { return name + " · dansk" }
        if engine == .phonon { return name + " · amerikansk engelsk" }
        if engine == .pocket { return name + " · engelsk, accent varierer" }
        return name + " · dansk og engelsk på iPhone"
    }
    static func selected(_ id: String) -> Self? {
        let candidate = Self(code: id)
        if candidate.isAutomatic { return candidate }
        if let engine = candidate.engine, engine.voices.contains(candidate.speaker) { return candidate }
        return all.first { $0.id == id }
    }
}

extension DownloadedAgentVoice {
    // The host, film companion and Danish audition use the same local catalogue.
    @MainActor static func playable(in language: String) -> [Self] {
        let local = all.filter { AgentVoiceDownload.available($0) }
        let packs: [NativeVoicePack] = language.hasPrefix("en") ? [.phonon, .pocket, .supertonic] : [.supertonic, .plapre]
        let native = packs.filter { $0.installed && $0.supports(language) }.flatMap { pack in
            pack.voices.map { Self(code: "native." + pack.rawValue + "." + $0) }
        }
        return language.hasPrefix("en") ? native + local : local + native
    }
}

private struct VoicePackAsset: Sendable {
    let path: String
    let bytes: Int64
    let sha256: String
    init(_ path: String, _ bytes: Int64, _ sha256: String) {
        self.path = path; self.bytes = bytes; self.sha256 = sha256
    }
}

private enum VoicePackFiles {
    static let revision = "3cadd1ee6394adea1bd021217a0e650ede09a323"
    static let base = URL.applicationSupportDirectory.appendingPathComponent("FadedAI/Supertonic3", isDirectory: true)
    static let installed = base.appendingPathComponent(revision, isDirectory: true)
    static let staging = base.appendingPathComponent("download-" + revision, isDirectory: true)
    static let assets: [VoicePackAsset] = [
        .init("LICENSE", 15007, "0d944a9110fed9a9602d60e0423a272903e7bd21ab060490774efc77c2275e9f"),
        .init("onnx/duration_predictor.onnx", 3700147, "c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db"),
        .init("onnx/text_encoder.onnx", 36416150, "c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff"),
        .init("onnx/tts.json", 8253, "42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09"),
        .init("onnx/unicode_indexer.json", 277676, "9bf7346e43883a81f8645c81224f786d43c5b57f3641f6e7671a7d6c493cb24f"),
        .init("onnx/vector_estimator.onnx", 256534781, "883ac868ea0275ef0e991524dc64f16b3c0376efd7c320af6b53f5b780d7c61c"),
        .init("onnx/vocoder.onnx", 101424195, "085de76dd8e8d5836d6ca66826601f615939218f90e519f70ee8a36ed2a4c4ba"),
        .init("voice_styles/F1.json", 292046, "bbdec6ee00231c2c742ad05483df5334cab3b52fda3ba38e6a07059c4563dbc2"),
        .init("voice_styles/F2.json", 292423, "7c722c6a72707b1a77f035d67f0d1351ba187738e06f7683e8c72b1df3477fc6"),
        .init("voice_styles/F3.json", 290794, "12f6ef2573baa2defa1128069cb59f203e3ab67c92af77b42df8a0e3a2f7c6ab"),
        .init("voice_styles/F4.json", 291808, "c2fa764c1225a76dfc3e2c73e8aa4f70d9ee48793860eb34c295fff01c2e032b"),
        .init("voice_styles/F5.json", 291479, "45966e73316415626cf41a7d1c6f3b4c70dbc1ba2bee5c1978ef0ce33244fc8d"),
        .init("voice_styles/M1.json", 291748, "e35604687f5d23694b8e91593a93eec0e4eca6c0b02bb8ed69139ab2ea6b0a5b"),
        .init("voice_styles/M2.json", 292055, "b76cbf62bac707c710cf0ae5aba5e31eea1a6339a9734bfae33ab98499534a50"),
        .init("voice_styles/M3.json", 290198, "ea1ac35ccb91b0d7ecad533a2fbd0eec10c91513d8951e3b25fbba99954e159b"),
        .init("voice_styles/M4.json", 291522, "ca8eefad4fcd989c9379032ff3e50738adc547eeb5e221b82593a6d7b3bac303"),
        .init("voice_styles/M5.json", 291469, "dd22b92740314321f8ae11c5e87f8dd60d060f15dd3a632b5adf77f471f77af2"),
    ]
    static var total: Int64 { assets.reduce(0) { $0 + $1.bytes } }

    static func ready(in root: URL) -> Bool {
        assets.allSatisfy {
            let file = root.appendingPathComponent($0.path)
            return (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int($0.bytes)
        }
    }

    static func verified(_ file: URL, _ asset: VoicePackAsset) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        var size: Int64 = 0
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            size += Int64(chunk.count)
            guard size <= asset.bytes else { return false }
            hash.update(data: chunk)
        }
        return size == asset.bytes && hash.finalize().map { String(format: "%02x", $0) }.joined() == asset.sha256
    }
}

private final class VoiceDownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let update: @Sendable (Int64) -> Void
    init(update: @escaping @Sendable (Int64) -> Void) { self.update = update }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        update(totalBytesWritten)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

private enum VoicePackInstall {
    static func run(progress: @escaping @Sendable (Int64) -> Void) async throws {
        let fm = FileManager.default
        var base = VoicePackFiles.base
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try base.setResourceValues(flags)
        let staging = VoicePackFiles.staging
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var completed: Int64 = 0
        for asset in VoicePackFiles.assets {
            try Task.checkCancellation()
            let destination = staging.appendingPathComponent(asset.path)
            if fm.fileExists(atPath: destination.path), try VoicePackFiles.verified(destination, asset) {
                completed += asset.bytes
                progress(completed)
                continue
            }
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            let space = try base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            if let available = space.volumeAvailableCapacityForImportantUsage,
               available < asset.bytes + 30_000_000 { throw CocoaError(.fileWriteOutOfSpace) }
            let origin = URL(string: "https://huggingface.co/Supertone/supertonic-3/resolve/")!
            let url = origin.appendingPathComponent(VoicePackFiles.revision).appendingPathComponent(asset.path)
            let already = completed
            let delegate = VoiceDownloadProgress { progress(already + min($0, asset.bytes)) }
            let (file, response) = try await session.download(for: URLRequest(url: url), delegate: delegate)
            defer { try? fm.removeItem(at: file) }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  try VoicePackFiles.verified(file, asset) else { throw URLError(.cannotDecodeContentData) }
            try fm.moveItem(at: file, to: destination)
            completed += asset.bytes
            progress(completed)
        }
        try Task.checkCancellation()
        let installed = VoicePackFiles.installed
        if fm.fileExists(atPath: installed.path) { try fm.removeItem(at: installed) }
        try fm.moveItem(at: staging, to: installed)
    }
}

private actor LocalVoiceSynthesis {
    static let shared = LocalVoiceSynthesis()
    private var model: SupertonicVoice?
    private var idleRelease: Task<Void, Never>?
    func unload() {
        idleRelease?.cancel()
        idleRelease = nil
        model = nil
    }
    private func releaseAfterPlayback() {
        idleRelease?.cancel()
        idleRelease = Task {
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            unload()
        }
    }
    func audio(_ text: String, voice: DownloadedAgentVoice, language: String, rate: Double) throws -> Data {
        try Task.checkCancellation()
        guard VoicePackFiles.ready(in: VoicePackFiles.installed) else { throw CocoaError(.fileReadNoSuchFile) }
        idleRelease?.cancel()
        defer { releaseAfterPlayback() }
        if model == nil { model = try SupertonicVoice(directory: VoicePackFiles.installed) }
        guard let model else { throw CocoaError(.fileReadCorruptFile) }
        return try model.render(text, style: voice.code, language: language.hasPrefix("en") ? "en" : "da", rate: rate)
    }
}

@MainActor final class AgentVoiceDownload: ObservableObject {
    static let shared = AgentVoiceDownload()
    @Published private(set) var installed = VoicePackFiles.ready(in: VoicePackFiles.installed)
    @Published private(set) var partial = FileManager.default.fileExists(atPath: VoicePackFiles.staging.path)
    @Published private(set) var progress: Double?
    @Published private(set) var message: String?
    private var task: Task<Void, Never>?
    private var legacyReaders = 0
    var installedVoiceCount: Int {
        let original = installed ? DownloadedAgentVoice.presets.count : 0
        return NativeVoicePack.allCases.filter { $0.installed }.reduce(original) { $0 + $1.voices.count }
    }
    @Published private(set) var installing: NativeVoicePack?
    @Published private(set) var nativeProgress = 0.0
    @Published private(set) var nativeNotice: String?
    @Published private(set) var activePacks = [NativeVoicePack: Int]()
    private var installTask: Task<Void, Never>?
    private var installID = UUID()

    func install(_ pack: NativeVoicePack) {
        guard installing == nil, activePacks[pack] == nil else { return }
        installing = pack
        nativeProgress = 0
        nativeNotice = nil
        let id = UUID()
        installID = id
        installTask = Task {
            defer { installing = nil; installTask = nil }
            do {
                try await NativeSpeech.shared.install(pack) { progress in
                    Task { @MainActor in
                        if self.installID == id { self.nativeProgress = progress }
                    }
                }
                nativeNotice = pack.name + " er klar på iPhone."
            } catch {
                nativeNotice = Task.isCancelled ? "Hentning stoppet. Du kan fortsætte eller slette filerne." :
                    "Pakken kunne ikke hentes og kontrolleres. Tjek plads og internet, og prøv igen."
            }
        }
    }
    func stopInstall() { installTask?.cancel() }
    func remove(_ pack: NativeVoicePack) {
        guard installing == nil, activePacks[pack] == nil else { return }
        installing = pack
        Task {
            defer { installing = nil }
            do {
                try await NativeSpeech.shared.remove(pack)
                nativeNotice = pack.name + " er slettet fra denne iPhone."
            } catch { nativeNotice = "Kunne ikke slette pakken. Stop oplæsningen og prøv igen." }
        }
    }
    func download() {
        guard task == nil, !installed else { return }
        progress = 0
        message = nil
        task = Task {
            do {
                try await VoicePackInstall.run { bytes in
                    Task { @MainActor in
                        guard let current = self.progress else { return }
                        self.progress = max(current, min(1, Double(bytes) / Double(VoicePackFiles.total)))
                    }
                }
            } catch {
                let cancelled = Task.isCancelled
                let noSpace = (error as NSError).domain == NSCocoaErrorDomain &&
                    (error as NSError).code == CocoaError.fileWriteOutOfSpace.rawValue
                message = cancelled ? "Hentningen er sat på pause." : noSpace ? "Frigør plads på telefonen, og prøv igen." :
                    "Hentningen blev afbrudt. Tryk Hent igen for at fortsætte."
            }
            installed = VoicePackFiles.ready(in: VoicePackFiles.installed)
            partial = FileManager.default.fileExists(atPath: VoicePackFiles.staging.path)
            progress = nil
            task = nil
        }
    }
    func cancel() { task?.cancel() }
    func remove() {
        guard task == nil else { return }
        guard legacyReaders == 0 else {
            message = "Stemmen er i brug. Stop oplæsningen først."
            return
        }
        do {
            if FileManager.default.fileExists(atPath: VoicePackFiles.base.path) {
                try FileManager.default.removeItem(at: VoicePackFiles.base)
            }
            installed = false
            partial = false
            message = nil
            Task { await LocalVoiceSynthesis.shared.unload() }
        } catch { message = "Stemmepakken kunne ikke slettes. Prøv igen." }
    }
    static func audio(_ text: String, voice: DownloadedAgentVoice, language: String, rate: Double) async throws -> Data {
        let chunks = stream(text, voice: voice, language: language, rate: rate, live: false)
        for try await data in chunks { return data }
        throw NativeSpeech.Failure.audio
    }
    static func available(_ voice: DownloadedAgentVoice) -> Bool {
        if let engine = voice.engine { return engine.installed }
        if voice.isAutomatic { return shared.installed || NativeVoicePack.allCases.contains(where: { $0.installed }) }
        if let id = voice.cloneID { return ClonedVoiceManager.shared.installed && ClonedVoice.Store().ready(id) }
        return shared.installed
    }
    static func ready(selection: String) -> Bool {
        if let voice = DownloadedAgentVoice.selected(selection) { return available(voice) }
        return shared.installedVoiceCount > 0
    }
    static func releaseSynthesisResources() async {
        // The actor finishes any active synthesis before releasing its cached sessions.
        await LocalVoiceSynthesis.shared.unload()
        await CloneVoiceEngine.shared.unload()
        await NativeSpeech.shared.release()
    }
}

extension AgentVoiceDownload {
    /// S22(3) (selvgennemgang): de tre agent-opslag nedenfor var tre næsten
    /// identiske løkker over samme liste. Nu én privat hjælper med et
    /// prædikat over den valgte stemme; de offentlige navne og deres
    /// betydning er uændrede.
    private static func agents(matching predicate: (DownloadedAgentVoice) -> Bool) -> [String] {
        VillageBot.list(from: MigratedAppData.shared.villageBots).compactMap { bot in
            let identifier = AgentVoiceSelection.identifier(for: bot)
            guard let voice = DownloadedAgentVoice.selected(identifier), predicate(voice) else { return nil }
            return bot.name
        }
    }

    /// Runde C (14F): agenter, hvis faste stemmevalg bruger en bestemt pakke,
    /// så en sletning kan vise præcis, hvem den påvirker, før den bekræftes.
    static func agentsAffected(by pack: NativeVoicePack) -> [String] {
        agents { $0.engine == pack }
    }

    /// Agenter med et fast valg fra den oprindelige Supertonic-pakke.
    static func agentsAffectedBySupertonicRemoval() -> [String] {
        agents { $0.engine == nil && $0.cloneID == nil && !$0.isAutomatic }
    }

    /// Agenter på Auto: de skifter automatisk til en anden klar pakke.
    static func agentsUsingAutomaticVoice() -> [String] {
        agents { $0.isAutomatic }
    }
}

struct DownloadedVoiceOptions: View {
    let selection: String
    @ObservedObject private var pack = AgentVoiceDownload.shared
    @ObservedObject private var own = ClonedVoiceManager.shared
    var body: some View {
        ForEach(DownloadedAgentVoice.all.filter { AgentVoiceDownload.available($0) }) { voice in Text(voice.label).tag(voice.id) }
        ForEach(NativeVoicePack.allCases.filter { $0.installed }) { engine in
            Section(engine.name) {
                ForEach(engine.voices, id: \.self) { speaker in
                    let item = DownloadedAgentVoice(code: "native." + engine.rawValue + "." + speaker)
                    Text(item.label).tag(item.id)
                }
            }
        }
        if pack.installed || NativeVoicePack.allCases.contains(where: { $0.installed }) {
            ForEach(["voice.auto","voice.fast","voice.natural"], id: \.self) { key in
                Text(DownloadedAgentVoice(code: key).name).tag(key)
            }
        }
        if let voice = DownloadedAgentVoice.selected(selection), !AgentVoiceDownload.available(voice) { Text(voice.name + " · hent modellen igen").tag(voice.id) }
    }
}

struct AgentVoicePackSection: View {
    let selected: String
    let previewing: String?
    let choose: (String) -> Void
    let preview: (DownloadedAgentVoice) -> Void
    let stop: () -> Void
    let createVoice: () -> Void
    @ObservedObject private var pack = AgentVoiceDownload.shared
    var language = "da-DK"
    @State private var confirmRemoval = false

    var body: some View {
        OwnVoiceSection(selected: selected, previewing: previewing, choose: choose, preview: preview,
                        stop: stop, createVoice: createVoice)
        Section("Flere stemmer på iPhone") {
            NavigationLink {
                PhoneVoiceCenter(selected: selected, choose: choose, language: language)
            } label: {
                HStack(spacing: 12) {
                    if let image = MuseTool.headphones.artwork {
                        image.resizable().scaledToFill().frame(width: 72, height: 66)
                            .clipShape(RoundedRectangle(cornerRadius: 13)).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sammenlign stemmer").font(.headline)
                        Text("Hør forskellen, og hent flere").font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(minHeight: 52)
            }
            DisclosureGroup("10 stemmer · dansk og engelsk") {
                supertonicRows
            }
        }.museRowSurface()
        .confirmationDialog("Slet stemmepakken fra denne iPhone?", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("Slet stemmepakken", role: .destructive) { stop(); pack.remove() }
            Button("Annuller", role: .cancel) {}
        } message: {
            let affected = AgentVoiceDownload.agentsAffectedBySupertonicRemoval()
            Text(affected.isEmpty
                 ? "Agenter med en stemme fra pakken kan bruge den igen, når du henter pakken. Dine egne stemmer, samtaler og andre pakker bevares."
                 : "Stemmen bruges af \(affected.joined(separator: ", ")). De skal vælge en anden stemme eller hente pakken igen. Dine egne stemmer, samtaler og andre pakker bevares.")
        }
    }

    @ViewBuilder private var supertonicRows: some View {
            if pack.installed {
                ForEach(DownloadedAgentVoice.presets) { voice in
                    HStack {
                        Button { choose(voice.id) } label: {
                            HStack {
                                Text(voice.name)
                                Spacer()
                                if selected == voice.id { Image(systemName: "checkmark.circle.fill") }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected == voice.id ? .isSelected : [])
                        Button { preview(voice) } label: {
                            Image(systemName: previewing == voice.id ? "stop.circle" : "play.circle")
                                .font(.title2).frame(width: 48, height: 48)
                        }.buttonStyle(.borderless).accessibilityLabel("Hør " + voice.name)
                    }
                }
            } else if let progress = pack.progress {
                // QoL 03.3: dansk status med procent i stedet for kun en
                // teknisk fremdriftsbjælke.
                ProgressView("Henter stemme … \(Int((progress * 100).rounded())) %", value: progress)
                Button("Sæt på pause", systemImage: "pause") { pack.cancel() }
            } else {
                Text("Kræver ca. \(ByteCountFormatter.string(fromByteCount: VoicePackFiles.total + 30_000_000, countStyle: .file)) ledig plads under hentningen.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button(pack.partial ? "Fortsæt hentning" : "Hent 10 stemmer · 401 MB", systemImage: "arrow.down.circle") { pack.download() }
            }
            if let message = pack.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            if (pack.partial || pack.installed) && pack.progress == nil {
                Button("Slet stemmepakken", role: .destructive) { confirmRemoval = true }
            }
            Link("Supertonic 3 · model og licens", destination: URL(string: "https://huggingface.co/Supertone/supertonic-3")!)
                .font(.footnote)
    }
}

// Automatic mode never leaves the phone. A pinned speaker is never substituted.
enum PhoneVoiceRoute {
    static func choose(_ voice: DownloadedAgentVoice, language: String, available: Set<NativeVoicePack>,
                       original: Bool, freeMiB: UInt64) throws -> DownloadedAgentVoice {
        guard voice.isAutomatic else {
            if let engine = voice.engine {
                guard engine.supports(language) else { throw NativeSpeech.Failure.language }
                guard available.contains(engine) else { throw NativeSpeech.Failure.unavailable }
                guard freeMiB >= minimum(engine) else { throw LocalComputeError.lowMemory }
            }
            return voice
        }
        // Pocket presets and multilingual styles do not declare a US accent.
        // Leave them available for manual auditions only when reading English.
        if SpeechRegion.preferred(language) == "en-US" {
            guard available.contains(.phonon), NativeVoicePack.phonon.voices.contains("en_us_Zoey") else {
                throw NativeSpeech.Failure.americanVoice
            }
            guard freeMiB >= minimum(.phonon) else { throw LocalComputeError.lowMemory }
            return DownloadedAgentVoice(code: "native.phonon.en_us_Zoey")
        }
        let order: [NativeVoicePack] = voice.code == "voice.natural" ? [.plapre, .supertonic] : [.supertonic, .plapre]
        let candidates = order.filter { $0.supports(language) && available.contains($0) }
        if let pack = candidates.first(where: { freeMiB >= minimum($0) }) {
            let code: String
            switch pack {
            case .pocket, .phonon: throw NativeSpeech.Failure.language
            case .plapre: code = "ida"
            case .supertonic: code = "F1"
            }
            return DownloadedAgentVoice(code: "native." + pack.rawValue + "." + code)
        }
        if language.hasPrefix("da") && original && freeMiB >= 750 { return DownloadedAgentVoice(code: "F1") }
        if !candidates.isEmpty || original { throw LocalComputeError.lowMemory }
        throw NativeSpeech.Failure.unavailable
    }
    // Provisional headroom thresholds, not measured peak RSS.
    private static func minimum(_ pack: NativeVoicePack) -> UInt64 {
        switch pack {
        case .plapre: 1500
        case .supertonic: 600
        case .phonon, .pocket: 550
        }
    }
}

extension AgentVoiceDownload {
    static func stream(_ text: String, voice: DownloadedAgentVoice, language: String, rate: Double,
                       live: Bool = true) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { channel in
            let operation = Task { @MainActor in
                do {
                    try Task.checkCancellation()
                    let locale = language == "auto" ? LocalSpeechVoice.detectedReplyLanguage(text) ?? "da-DK" : language
                    let selected = try PhoneVoiceRoute.choose(voice, language: locale,
                        available: Set(NativeVoicePack.allCases.filter { $0.installed && shared.installing != $0 }),
                        original: shared.installed, freeMiB: LocalCompute.headroom / 1_048_576)
                    if let engine = selected.engine {
                        guard shared.installing != engine else { throw NativeSpeech.Failure.busy }
                        shared.activePacks[engine, default: 0] += 1
                        defer {
                            let remaining = (shared.activePacks[engine] ?? 1) - 1
                            shared.activePacks[engine] = remaining > 0 ? remaining : nil
                        }
                        await LocalVoiceSynthesis.shared.unload()
                        try await NativeSpeech.shared.render(text, pack: engine, speaker: selected.speaker,
                            language: locale, rate: live ? 1 : rate, streaming: live) { data in
                                channel.yield(data)
                            }
                    } else if let id = selected.cloneID {
                        await NativeSpeech.shared.release()
                        let audio = try await ClonedVoiceManager.audio(text, id: id, language: locale)
                        try Task.checkCancellation()
                        channel.yield(audio)
                    } else {
                        shared.legacyReaders += 1
                        defer { shared.legacyReaders -= 1 }
                        await NativeSpeech.shared.release()
                        let audio = try await LocalVoiceSynthesis.shared.audio(text, voice: selected,
                            language: locale, rate: live && voice.isAutomatic ? 1 : rate)
                        try Task.checkCancellation()
                        channel.yield(audio)
                    }
                    channel.finish()
                } catch { channel.finish(throwing: error) }
            }
            channel.onTermination = { _ in operation.cancel() }
        }
    }
}

@MainActor private struct PhoneVoiceCenter: View {
    let selected: String
    let choose: (String) -> Void
    @State var language: String
    @ObservedObject private var catalog = AgentVoiceDownload.shared
    @StateObject private var player = ChristelPlayer()
    @State private var removing: NativeVoicePack?
    @State private var a = ""
    @State private var b = ""
    @State private var current = ""
    @State private var sample = ""
    @State private var times: [String: Int] = [:]
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var phase

    private var line: String {
        if !sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return String(sample.prefix(220)) }
        // Samme prøvetekst som alle andre stemmeprøver i appen (03B).
        return LocalSpeechVoice.previewSentence(language: language)
    }
    private var voices: [DownloadedAgentVoice] {
        DownloadedAgentVoice.playable(in: language)
    }
    var body: some View {
        let ready = voices
        Form {
            Section {
                Picker("Sprog", selection: $language) {
                    Text("Dansk").tag("da-DK")
                    Text("Engelsk (USA)").tag("en-US")
                }.pickerStyle(.segmented)
                if language == "en-US" {
                    Text("Auto bruger Zoey fra Phonon. Du kan vælge andre accenter manuelt.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let voice = DownloadedAgentVoice.selected(selected) {
                    Label(voice.name, systemImage: "checkmark.circle.fill")
                }
                Text("Prøver afspilles på iPhone. Tryk Vælg for at skifte stemme.")
                    .font(.footnote).foregroundStyle(.secondary)
            }.museRowSurface()
            if !ready.isEmpty {
                Section("Sammenlign samme tekst") {
                    TextField("Din egen testtekst (valgfri)", text: $sample, axis: .vertical)
                        .lineLimit(2...4)
                    if sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("“\(line)”").font(.callout.italic()).foregroundStyle(.secondary)
                    }
                    comparison("A", $a, ready)
                    comparison("B", $b, ready)
                    if let notice = player.notice { Text(notice).font(.footnote) }
                }.museRowSurface()
            }
            Section("Stemmevalg på iPhone") {
                ForEach(["voice.auto","voice.fast","voice.natural"], id: \.self) { key in
                    let voice = DownloadedAgentVoice(code: key)
                    Button { player.stop(); choose(key) } label: {
                        HStack {
                            MuseControlLabel(title: voice.name, icon: key == "voice.auto" ? "iphone" : key == "voice.fast" ? "clock" : "leaf")
                            Image(systemName: key == selected ? "checkmark.circle.fill" : "circle")
                                .font(.title2).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(MusePress()).accessibilityAddTraits(key == selected ? .isSelected : [])
                    .disabled(language == "en-US" ? !NativeVoicePack.phonon.installed :
                        !catalog.installed && !NativeVoicePack.allCases.contains { $0.installed && $0.supports(language) })
                }
                Text(language == "en-US"
                     ? "Alle tre valg kræver Phonon. Vælg egne optagelser manuelt."
                     : "Hurtigst foretrækker Supertonic. Mest naturlig foretrækker Plapre. Vælg egne optagelser manuelt.")
                    .font(.footnote).foregroundStyle(.secondary)
            }.museRowSurface()
            if let message = catalog.nativeNotice { Text(message).font(.callout) }
            let packs: [NativeVoicePack] = language == "en-US" ? [.phonon, .pocket, .supertonic, .plapre] : NativeVoicePack.allCases
            ForEach(packs) { pack in
                packRow(pack)
            }
        }.musePageSurface()
        .navigationTitle("Stemmecenter")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: ready.map(\.id), initial: true) { _, ids in
            if !ids.contains(a) { a = ids.contains(selected) ? selected : (ids.first ?? "") }
            if !ids.contains(b) || b == a {
                let first = DownloadedAgentVoice.selected(a)
                let american = ready.first { $0.engine == .phonon && $0.id != a }
                b = american?.id ?? ready.first { $0.engine != first?.engine }?.id ?? ids.first(where: { $0 != a }) ?? a
            }
        }
        .onChange(of: language) { _, _ in player.stop(); sample = ""; times = [:] }
        .onChange(of: sample) { _, _ in player.stop(); times = [:] }
        .onChange(of: phase) { _, next in if next != .active { player.stop() } }
        .onChange(of: player.playing) { _, playing in
            if playing, let ms = player.timing.firstMilliseconds { times[current] = ms }
        }
        .onDisappear { player.stop() }
        .confirmationDialog("Slet \(removing?.name ?? "stemmepakken")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible,
            presenting: removing) { pack in
                Button("Slet fra iPhone", role: .destructive) { player.stop(); catalog.remove(pack) }
                Button("Annuller", role: .cancel) {}
            } message: { pack in
                Text(removalMessage(pack))
            }
    }

    private func comparison(_ side: String, _ id: Binding<String>, _ voices: [DownloadedAgentVoice]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Stemme " + side, selection: id) {
                ForEach(voices) { Text($0.name).tag($0.id) }
            }.pickerStyle(.navigationLink)
            if let voice = voices.first(where: { $0.id == id.wrappedValue }) {
                let active = current == voice.id && (player.playing || player.loading)
                let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    Button {
                        player.stop()
                        if active { return }
                        current = voice.id
                        player.playDownloaded(text: line, voice: voice, agentID: nil, language: language, quickStart: true)
                    } label: {
                        MuseControlLabel(title: active ? "Stop" : "Hør " + side, icon: side == "A" ? "headphones" : "waveform.path")
                    }.buttonStyle(MusePress()).accessibilityLabel((active ? "Stop " : "Hør ") + voice.name)
                    Button(selected == voice.id ? "Valgt" : "Vælg " + side) { player.stop(); choose(voice.id) }
                        .buttonStyle(.bordered).frame(minHeight: 44).disabled(selected == voice.id)
                }
                if active && player.loading { ProgressView("Gør stemmen klar…") }
                if let ms = times[voice.id] {
                    Text("Første lyd efter \(ms) ms").font(.caption.monospacedDigit()).accessibilityLabel("Første lyd efter \(ms) millisekunder")
                }
            }
        }
    }

    /// Hvad sletningen rammer, og hvad der bevares — inklusive navnene på de
    /// agenter, hvis faste stemmevalg bruger pakken (14D/14F).
    private func removalMessage(_ pack: NativeVoicePack) -> String {
        var message = "Kun denne motors lokale filer og delvise hentninger fjernes. Optagelser og andre pakker bevares."
        let affected = AgentVoiceDownload.agentsAffected(by: pack)
        if !affected.isEmpty {
            message += " Stemmen bruges af \(affected.joined(separator: ", ")). De skal vælge en anden stemme eller hente pakken igen."
        }
        if pack == .phonon {
            let automatic = AgentVoiceDownload.agentsUsingAutomaticVoice()
            if !automatic.isEmpty {
                message += " Auto på amerikansk engelsk bruger også denne pakke (fx \(automatic.first!))."
            }
        }
        return message
    }

    private func packRow(_ pack: NativeVoicePack) -> some View {
        Section(pack.name) {
            let languages = pack == .supertonic ? "Dansk og engelsk" : pack == .plapre ? "Dansk" : pack == .phonon ? "Engelsk (USA)" : "Engelsk"
            Text("\(languages) · \(pack.voices.count) stemmer · ca. \(pack.megabytes) MB")
            Text(detail(pack)).font(.footnote).foregroundStyle(.secondary)
            if catalog.installing == pack {
                // QoL 03.3: samme danske procentstatus som for Supertonic.
                ProgressView("Henter stemme … \(Int((catalog.nativeProgress * 100).rounded())) %", value: catalog.nativeProgress)
                Button("Stop hentning") { catalog.stopInstall() }
            } else {
                if pack.installed {
                    Label(pack.supports(language) ? "Klar til sammenligning" : "Skift sprog for at lytte", systemImage: "checkmark.circle")
                } else {
                    if pack.hasFiles { Text("Færdige filer genbruges. En afbrudt fil hentes forfra.").font(.caption) }
                    Button {
                        catalog.install(pack)
                    } label: {
                        MuseControlLabel(title: pack.hasFiles ? "Fortsæt hentning" : "Hent på iPhone", icon: "arrow.down.circle")
                    }.buttonStyle(MusePress()).disabled(catalog.installing != nil)
                }
                if pack.hasFiles {
                    Button(pack.installed ? "Slet pakke" : "Slet delvis hentning", role: .destructive) {
                        removing = pack
                    }.disabled(catalog.installing != nil || catalog.activePacks[pack] != nil || player.playing || player.loading)
                }
            }
            if let source = pack.source { Link("Model og licens", destination: source).font(.footnote) }
        }.museRowSurface()
    }
    private func detail(_ pack: NativeVoicePack) -> String {
        switch pack {
        case .supertonic: "Til hverdag på begge sprog. Core ML kan bruge Neural Engine. Den oprindelige pakke styres på den forrige side."
        case .plapre: "Dansk specialist fra Syv. Bruger CPU og kan tage længere tid ved første start. Eksperimentel."
        case .pocket: "Til korte engelske svar. Lyd i små bidder undervejs."
        case .phonon: "Amerikansk engelsk med bl.a. Zoey, Easton og Harper. Kun USA-profiler vises."
        }
    }
}
