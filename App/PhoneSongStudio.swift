import Foundation
import OfflineSongRuntime
import SwiftUI
import MusicWorkbenchRuntime

@MainActor enum SongTextAssistant {
    static var readyModels: [SongTextPreparation.Model] {
        PhoneModels.textOptions.filter { PhoneModels.isReady($0.id) }
            .map { .init(id: $0.id, minimumMiB: PhoneModels.minimumMemory(for: $0.id)) }
    }

    static func respond(question: String, rules: String, progress: (String) -> Void) async throws -> String {
        await AgentVoiceDownload.releaseSynthesisResources()
        try Task.checkCancellation()
        let preferred = UserDefaults.standard.string(forKey: AppStorageKeys.phoneModel) ?? "apple"
        return try await SongTextPreparation.run(models: readyModels, preferred: preferred,
            available: { LocalCompute.headroom }) { model in
            progress("Skriver tekstforslag · " + PhoneModels.textModelName(model) + "…")
            do {
                let driver = AgentReplyDriver(provider: .phone, model: model)
                return try await driver.respond(to: question, original: question, instructions: rules,
                    history: [], usesTools: false, showsPartialText: false) { _ in }
            } catch LocalComputeError.lowMemory { throw SongTextPreparation.Failure.memory }
        }
    }
}

@MainActor final class PhoneSongStudio: ObservableObject {
    static let shared = PhoneSongStudio()
    static let root = URL.applicationSupportDirectory.appending(path: "FadedAI/OfflineSongs", directoryHint: .isDirectory)
    @Published private(set) var installed = PhoneSongEngine.installed(at: root)
    @Published private(set) var busy = false
    @Published private(set) var showingSongStatus = false
    @Published private(set) var progress = ""
    @Published private(set) var downloadFraction: Double?
    @Published private(set) var downloadSize = ""
    @Published var notice: String?
    @Published private(set) var songs: [SongJob] = []
    @Published private(set) var referenceReady = false
    @Published private(set) var referenceBusy = false
    @Published private(set) var referenceProgress = ""
    @Published private(set) var deletingModel = false
    @Published private(set) var deletingReferenceModel = false
    private var operation: Task<Void, Never>?
    private var downloadID: UUID?
    private var referenceOperation: Task<Void, Never>?
    private var referenceDownloadID: UUID?
    private var generationID: UUID?
    private let journal = URL.applicationSupportDirectory.appending(path: "FadedAI/Songs/local-jobs.json")
    private init() {
        PhoneSongEngine.cleanupReferenceScratch()
        if let data = try? Data(contentsOf: journal), let values = try? JSONDecoder().decode([SongJob].self, from: data) {
            songs = values
        }
        let existing = Set(songs.map(\.id))
        let recovered = SongLibrary().recoverPhoneSongs().filter { !existing.contains($0.id) }
        if !recovered.isEmpty {
            songs.insert(contentsOf: recovered, at: 0)
            try? persist()
        }
        for job in songs where !MusicLibrary.shared.saved.downloads.contains(where: { $0.id == SongLibrary.trackID(job.id) }) {
            MusicLibrary.shared.addGenerated(.init(id: SongLibrary.trackID(job.id), title: job.title,
                                                   artist: "Skabt i FadedAI", duration: job.seconds))
        }
    }
    func download() {
        guard !busy, !referenceBusy else { return }
        showingSongStatus = false
        busy = true; notice = nil; progress = "Gør modelhentningen klar…"
        let id = UUID(); downloadID = id; downloadFraction = 0; downloadSize = ""
        operation = Task {
            defer {
                busy = false; installed = PhoneSongEngine.installed(at: Self.root)
                downloadID = nil; downloadFraction = nil; downloadSize = ""
                operation = nil
            }
            do {
                try FileManager.default.createDirectory(at: Self.root.deletingLastPathComponent(), withIntermediateDirectories: true)
                let space = try Self.root.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                let required = PhoneSongEngine.requiredSpace(at: Self.root)
                guard (space.volumeAvailableCapacityForImportantUsage ?? 0) > required else {
                    notice = String(format: "ACE-Step skal bruge cirka %.1f GB ledig plads til de manglende filer og arbejdet.", Double(required) / 1e9); return
                }
                try await PhoneSongEngine.shared.download(to: Self.root) { value in
                    Task { @MainActor in
                        guard self.downloadID == id else { return }
                        self.progress = value.message
                        self.downloadFraction = value.fraction
                        self.downloadSize = value.byteSummary
                    }
                }
                try Task.checkCancellation()
                notice = "Sangmodellen er hentet. Den første prøve skal køres på denne iPhone."
            } catch {
                if Task.isCancelled || error is CancellationError {
                    notice = "Hentningen er stoppet. Færdige modelfiler er bevaret."
                } else {
                    let detail = (error as? URLError)?.code == .timedOut
                        ? "Der kom ingen data fra modelserveren i 30 sekunder."
                        : error.localizedDescription
                    notice = "Hentningen kunne ikke afsluttes. " + detail +
                        " Tryk Hent igen for at fortsætte; færdige filer bevares."
                }
            }
        }
    }
    func cancel() {
        guard busy, !deletingModel else { return }
        operation?.cancel()
        notice = "Stopper ved næste sikre trin…"
    }
    func refreshReferenceModel() async {
        switch await PhoneSongReferenceModels.shared.status(at: Self.root) {
        case .ready: referenceReady = true
        case .notInstalled: referenceReady = false
        case .preparing: break
        }
    }
    func downloadReferenceModel() {
        guard !busy, !referenceBusy, installed else { return }
        showingSongStatus = false
        referenceBusy = true; notice = nil; referenceProgress = "Gør lydreferencen klar…"
        let id = UUID(); referenceDownloadID = id
        referenceOperation = Task {
            defer {
                referenceDownloadID = nil
                referenceBusy = false
                referenceOperation = nil
            }
            do {
                try await PhoneSongReferenceModels.shared.prepare(at: Self.root) { value in
                    Task { @MainActor in
                        guard self.referenceDownloadID == id else { return }
                        self.referenceProgress = value
                    }
                }
                try Task.checkCancellation()
                await refreshReferenceModel()
                try Task.checkCancellation()
                notice = "Lydreferencens modeldele er klargjort. Første prøve skal køres på denne iPhone."
            } catch {
                if Task.isCancelled || error is CancellationError {
                    notice = "Hentningen blev stoppet. Færdige dele bevares til næste forsøg."
                    // The final version may have completed just before Stop.
                    // Refresh from an independent task, not the cancelled one.
                    Task { await self.refreshReferenceModel() }
                } else {
                    notice = (error as? LocalizedError)?.errorDescription ?? "Lydreferencens modeldele kunne ikke klargøres."
                }
            }
        }
    }
    func cancelReferenceModel() {
        guard referenceBusy, !deletingReferenceModel else { return }
        referenceOperation?.cancel()
        referenceProgress = "Stopper ved næste sikre trin…"
    }
    func removeReferenceModel() {
        guard !busy, !referenceBusy else { return }
        showingSongStatus = false
        referenceBusy = true; deletingReferenceModel = true
        referenceOperation = Task {
            defer { referenceBusy = false; deletingReferenceModel = false; referenceOperation = nil }
            do {
                try await PhoneSongReferenceModels.shared.remove(at: Self.root)
                await refreshReferenceModel()
                notice = "Modeldelene til lydreference er fjernet. Sangmodellen er bevaret."
            } catch { notice = (error as? LocalizedError)?.errorDescription ?? "Modeldelene kunne ikke slettes." }
        }
    }
    func removeModel() {
        guard !busy, !referenceBusy else { return }
        showingSongStatus = false
        busy = true; deletingModel = true
        operation = Task {
            defer { busy = false; deletingModel = false; operation = nil }
            do { try await PhoneSongEngine.shared.removeModel(at: Self.root); installed = false; referenceReady = false }
            catch { notice = "Modellen kunne ikke slettes." }
        }
    }
    func create(_ draft: SongDraft, musicReference: URL? = nil, voiceReference: URL? = nil, styleReference: URL? = nil) {
        // The PC draft stores bounded WAV bytes. iPhone references are file
        // URLs instead, so validation must reflect the selected phone files.
        var validated = draft
        validated.source = musicReference.map { _ in Data([0]) }
        validated.voice = voiceReference.map { _ in Data([0]) }
        validated.styleReference = styleReference.map { _ in Data([0]) }
        guard !busy, !referenceBusy else { notice = "Vent, til den igangværende sang eller modelklargøring er færdig."; return }
        showingSongStatus = true
        guard installed else { notice = "Hent først sangmodellen på iPhone."; return }
        guard validated.problem == nil else { notice = validated.problem; return }
        guard (musicReference == nil && voiceReference == nil && styleReference == nil) || referenceReady else {
            notice = "Hent først modeldelene til lydreference på iPhone."; return
        }
        busy = true; notice = nil; progress = "Gør klar på iPhone…"
        let attempt = UUID(); generationID = attempt
        operation = Task {
            defer { generationID = nil; progress = ""; busy = false; operation = nil }
            do {
                MusicPlayer.shared.pause()
                await AgentVoiceDownload.releaseSynthesisResources()
                try Task.checkCancellation()
                let style = draft.enhancePrompt ? SongPrompt.expanded(draft.prompt, instrumental: draft.instrumental) : draft.prompt
                let remixFolder = FileManager.default.temporaryDirectory.appendingPathComponent("song-remix-" + attempt.uuidString, isDirectory: true)
                defer { try? FileManager.default.removeItem(at: remixFolder) }
                var originalVocal: URL?
                var remixSource = musicReference
                if draft.keepsRecordedVocal, let musicReference {
                    let prepared = try await SongVocalRemix.prepare(musicReference, seconds: draft.seconds, in: remixFolder) { self.progress = $0 }
                    originalVocal = prepared.vocal; remixSource = prepared.backing
                }
                let engineStyle = draft.keepsRecordedVocal
                    ? String(style.prefix(1_250)) + ", instrumental accompaniment only, no vocals, preserve the source tempo, key, chord changes and timing"
                    : style
                let input = PhoneSongInput(id: draft.id, style: engineStyle, lyrics: draft.keepsRecordedVocal ? "" : draft.lyrics,
                    seconds: draft.seconds, instrumental: draft.instrumental || draft.keepsRecordedVocal,
                    enhancePrompt: draft.enhancePrompt, language: draft.language,
                    referenceAudio: draft.mode == .remix ? (styleReference ?? voiceReference) : (voiceReference ?? musicReference),
                    remixAudio: draft.mode == .remix ? remixSource : nil,
                    coverStrength: draft.effectiveCoverStrength)
                let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("song-" + draft.id.uuidString + ".wav")
                defer { try? FileManager.default.removeItem(at: scratch) }
                let duration = try await LocalCompute.run(minimumMiB: 3_800, label: "Sang · ACE-Step", prepare: {
                    self.progress = "Frigiver plads til sangmotoren…"
                    await AgentVoiceDownload.releaseSynthesisResources()
                    try await PhoneSongEngine.shared.prepareMemory()
                }) {
                    try await PhoneSongEngine.shared.generate(input, models: Self.root, output: scratch) { value in
                        Task { @MainActor in
                            guard self.generationID == attempt else { return }
                            self.progress = value
                        }
                    }
                }
                try Task.checkCancellation()
                if let originalVocal {
                    progress = "Lægger originalens vokal over det nye remix…"
                    let mixed = remixFolder.appendingPathComponent("finished.wav")
                    try await WorkbenchAudio.mix(files: ["vocals": originalVocal, "backing": scratch],
                        gains: ["vocals": 1, "backing": 0.7], bass: 0, warmth: 0, reverb: 0,
                        compress: false, seconds: draft.seconds, to: mixed) { _ in }
                    try Task.checkCancellation()
                    _ = try FileManager.default.replaceItemAt(scratch, withItemAt: mixed)
                }
                progress = "Kontrollerer lydfil og længde…"
                try await AssistantMediaCheck.media(at: scratch, expectedDuration: draft.seconds)
                try Task.checkCancellation()
                let job = SongJob(id: draft.id, title: draft.title, prompt: style, lyrics: draft.lyrics, favorite: draft.favorite,
                    mode: draft.mode, seconds: duration, instrumental: draft.instrumental, state: "completed",
                    notice: "Lavet på denne iPhone · \(Int(duration)) sek.", created: Date.now.timeIntervalSince1970)
                progress = "Gemmer sangen på iPhone…"
                var track = try SongLibrary().saveFile(scratch, job: job)
                if draft.mode == .remix, let musicReference {
                    do { try await SongLibrary().preserveRemixOriginal(for: job.id, from: musicReference) }
                    catch { if !Task.isCancelled { AppDiagnostics.record(error) } }
                }
                track.artwork = try? SongCover.save(title: job.title, id: job.id)
                MusicLibrary.shared.addGenerated(track)
                songs.removeAll { $0.id == job.id }; songs.insert(job, at: 0)
                do {
                    try persist()
                    notice = job.notice
                } catch {
                    notice = "Sangen er gemt, men sanglisten kunne ikke gemmes. Prøv igen senere."
                }
                progress = ""
            } catch is CancellationError { notice = "Forsøget blev stoppet. Kladden og dine færdige sange er bevaret." }
            catch {
                AppDiagnostics.record(error)
                notice = Self.failureMessage(error)
            }
        }
    }
    /// A local audio failure must never suggest that a remote chat job exists.
    static func failureMessage(_ error: Error) -> String {
        if let local = error as? LocalComputeError {
            switch local {
            case .lowMemory: return "Sangen kunne ikke starte: iPhone har for lidt ledig RAM lige nu. Stop andre lokale AI-opgaver, og prøv igen. Du skal ikke hente sangmodellen igen."
            case .busy: return "iPhone arbejder på en anden AI-opgave. Vent, til den er færdig, og prøv sangen igen."
            }
        }
        return SongAudioFailure.message(error)
    }
    func remove(_ job: SongJob) {
        guard !busy else { return }
        MusicLibrary.shared.deleteDownload(.init(id: SongLibrary.trackID(job.id), title: job.title, artist: "Skabt i FadedAI"))
        guard !SongLibrary().containsStoredFiles(job.id) else {
            notice = "Sangen kunne ikke slettes. Prøv igen."
            return
        }
        songs.removeAll { $0.id == job.id }
        do { try persist() } catch { notice = "Sanglisten kunne ikke gemmes." }
    }
    func registerLocalEdit(_ job: SongJob) throws {
        guard job.state == "completed", !songs.contains(where: { $0.id == job.id }) else { return }
        songs.insert(job, at: 0)
        do { try persist() }
        catch { songs.removeAll { $0.id == job.id }; throw error }
    }
    private func persist() throws {
        try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(songs).write(to: journal, options: [.atomic, .completeFileProtection])
    }
    static func changePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            PhoneSongEngine.resume()
        case .inactive:
            PhoneSongEngine.suspend()
            if shared.generationID != nil { shared.cancel() }
        case .background:
            PhoneSongEngine.suspend()
            shared.cancel()
            shared.cancelReferenceModel()
        @unknown default:
            PhoneSongEngine.suspend()
            if shared.generationID != nil { shared.cancel() }
        }
    }
}

@MainActor private enum SongVocalRemix {
    static func prepare(_ source: URL, seconds: Double, in folder: URL,
                        progress: @escaping (String) -> Void) async throws -> (vocal: URL, backing: URL) {
        let root = URL.applicationSupportDirectory.appending(path: "FadedAI/MusicWorkbench", directoryHint: .isDirectory)
        StemSeparator.configure(root.appendingPathComponent("Models"))
        let cache = StemCache(root: root.appendingPathComponent("Remix"))
        // Only owned immutable imports have reusable identity. Other callers
        // receive a fresh key, so a replaced external file can never reuse old audio.
        let name = source.deletingPathExtension().lastPathComponent
        let owned = source.deletingLastPathComponent().standardizedFileURL == SongReferenceAudio.phoneDirectory.standardizedFileURL
        let sourceID = owned && name.hasPrefix("ace-reference-") ? UUID(uuidString: String(name.dropFirst(14))) : nil
        let key = try StemCacheKey(source: sourceID ?? UUID(), start: 0, seconds: seconds, quality: .high)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stems: [String: URL]
        if let saved = cache.files(for: key) {
            progress("Genbruger originalens gemte lydspor…"); stems = saved
        } else {
            if !StemSeparator.installed(.high) {
                progress("Henter vokaladskillelse i høj kvalitet · ca. 333 MB…")
                try await StemSeparator.download(.high) { _ in }
            }
            let excerpt = folder.appendingPathComponent("excerpt.wav")
            _ = try await WorkbenchAudio.excerpt(source, start: 0, seconds: seconds, to: excerpt)
            let separated = try await LocalCompute.run(minimumMiB: StemQuality.high.minimumMiB, label: "Vokal til remix · Demucs", prepare: {
                await AgentVoiceDownload.releaseSynthesisResources()
            }) {
                progress("Isolerer originalens vokal · høj kvalitet…")
                return try await StemSeparator.separate(excerpt, into: folder, quality: .high) { _ in }
            }
            let saving = Task.detached { try cache.commit(separated, for: key) }
            stems = try await withTaskCancellationHandler { try await saving.value } onCancel: { saving.cancel() }
        }
        try Task.checkCancellation()
        guard let vocal = stems["vocals"] else { throw WorkbenchError.renderFailed }
        let backing = folder.appendingPathComponent("backing.wav")
        progress("Forbereder originalens instrumenter til den nye stil…")
        try await WorkbenchAudio.mix(files: stems.filter { $0.key != "vocals" }, gains: [:],
            bass: 0, warmth: 0, reverb: 0, compress: false, seconds: seconds, to: backing) { _ in }
        return (vocal, backing)
    }
}
