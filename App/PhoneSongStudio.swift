import AVFAudio
import UIKit
import Foundation
import OfflineSongRuntime
import SwiftUI
import MusicWorkbenchRuntime

@MainActor enum SongTextAssistant {
    static func lyrics(for draft: SongDraft, progress: (String) -> Void) async throws -> String {
        guard draft.shouldWriteLyrics else { return draft.lyrics }
        try Task.checkCancellation()
        progress("Skriver en ny sangtekst på telefonen…")
        let question = "Skriv en ny kort sangtekst på " + (draft.language == "en" ? "engelsk" : "dansk") + " til: " + draft.promptWithMetadata()
        let text = try await respond(question: question,
            rules: "Skriv en original sangtekst med [Verse] og [Chorus]. Kun teksten, højst 2.000 tegn. Ingen kendte sangtekster.",
            progress: progress)
        try Task.checkCancellation()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AssistantJobError.message("Tekstforslaget var tomt. Skriv selv en tekst i Sangstudiet eller vælg Instrumental.")
        }
        return String(text.prefix(6_000))
    }

    /// Et alternativt omkvæd og en alternativ bro, skrevet af samme lokale
    /// tekstmodel som `lyrics(for:)`. Begge dele bærer deres sektionsmarkør,
    /// så de kan sættes direkte ind i en sangtekst med `applyingAlternative`.
    struct AlternativeSections: Equatable {
        let chorus: String
        let bridge: String?
    }

    /// Ask the same smallest ready phone model for one alternative chorus
    /// (and one alternative bridge) for an existing text. Nothing is changed
    /// in the caller's lyrics; the caller decides whether to splice the
    /// result in with `applyingAlternative(_:to:)`.
    static func alternativeChorus(for draft: SongDraft, currentLyrics: String,
                                  progress: (String) -> Void) async throws -> AlternativeSections {
        let existing = currentLyrics.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !existing.isEmpty else {
            throw AssistantJobError.message("Der er ingen sangtekst at bygge et alternativ til endnu. Skriv en tekst først.")
        }
        guard !draft.instrumental else {
            throw AssistantJobError.message("Sangen er instrumental og har ingen sangtekst at lave et alternativ til.")
        }
        try Task.checkCancellation()
        progress("Skriver et alternativt omkvæd på telefonen…")
        let question = "Her er en eksisterende sangtekst:\n" + String(existing.prefix(3_500)) +
            "\n\nSkriv et alternativt omkvæd og en alternativ bro til den. Sangens emne og stil: " + String(draft.prompt.prefix(600))
        let text = try await respond(question: question,
            rules: "Skriv kun to afsnit: først et alternativt omkvæd, der starter med linjen [Chorus], og derefter en alternativ bro, der starter med linjen [Bridge]. Skriv på " + (draft.language == "en" ? "engelsk" : "dansk") + ". Behold sproget og temaet, men skriv nye linjer — gentag ikke den nuværende tekst. Højst 1.200 tegn i alt. Ingen kendte sangtekster.",
            progress: progress)
        try Task.checkCancellation()
        return try parseAlternative(text)
    }

    /// Split a model answer into its chorus and bridge. The model is asked
    /// for the markers, but a missing marker is repaired with the label of
    /// the section that was actually requested — never with invented lines.
    static func parseAlternative(_ text: String) throws -> AlternativeSections {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AssistantJobError.message("Forslaget til omkvæd var tomt. Prøv igen, eller skriv selv et omkvæd i Sangstudiet.")
        }
        var chorusText = trimmed
        var bridgeText: String?
        if let marker = trimmed.range(of: "[Bridge]", options: .caseInsensitive) {
            chorusText = String(trimmed[..<marker.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = String(trimmed[marker.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty { bridgeText = rest }
        }
        guard !chorusText.isEmpty else {
            throw AssistantJobError.message("Forslaget til omkvæd var tomt. Prøv igen, eller skriv selv et omkvæd i Sangstudiet.")
        }
        let chorus = chorusText.hasPrefix("[Chorus]") || chorusText.lowercased().hasPrefix("[chorus]")
            ? chorusText : "[Chorus]\n" + chorusText
        var bridge: String?
        if let bridgeText {
            bridge = bridgeText.hasPrefix("[Bridge]") || bridgeText.lowercased().hasPrefix("[bridge]")
                ? bridgeText : "[Bridge]\n" + bridgeText
        }
        return AlternativeSections(chorus: String(chorus.prefix(2_000)), bridge: bridge.map { String($0.prefix(2_000)) })
    }

    /// Splice an alternative chorus/bridge into a full lyric text. An
    /// existing [Chorus]/[Bridge] section (up to the next [Section] header
    /// or the end) is replaced; a missing chorus is appended, and a missing
    /// bridge is placed just before the last chorus, where a bridge belongs.
    /// All other lines are copied unchanged.
    static func applyingAlternative(_ alternative: AlternativeSections, to currentLyrics: String) -> String {
        var result = replacingSection(named: "Chorus", in: currentLyrics, with: alternative.chorus)
        if let bridge = alternative.bridge {
            if sectionRange(named: "Bridge", in: result) != nil {
                result = replacingSection(named: "Bridge", in: result, with: bridge)
            } else if let lastChorus = allSectionRanges(in: result).last(where: { $0.name.lowercased() == "chorus" }) {
                result.insert(contentsOf: bridge + "\n\n", at: lastChorus.range.lowerBound)
            } else {
                result = result.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + bridge
            }
        }
        return String(result.prefix(6_000))
    }

    private static func allSectionRanges(in lyrics: String) -> [(name: String, range: Range<String.Index>)] {
        var headers: [(name: String, start: String.Index)] = []
        var cursor = lyrics.startIndex
        while cursor < lyrics.endIndex {
            let lineEnd = lyrics[cursor...].firstIndex(of: "\n") ?? lyrics.endIndex
            let line = lyrics[cursor..<lineEnd].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), line.hasSuffix("]"), line.count > 2 {
                headers.append((String(line.dropFirst().dropLast()), cursor))
            }
            cursor = lineEnd == lyrics.endIndex ? lyrics.endIndex : lyrics.index(after: lineEnd)
        }
        return headers.enumerated().map { index, header in
            let end = index + 1 < headers.count ? headers[index + 1].start : lyrics.endIndex
            return (header.name, header.start..<end)
        }
    }

    private static func sectionRange(named name: String, in lyrics: String) -> Range<String.Index>? {
        allSectionRanges(in: lyrics).first { $0.name.lowercased() == name.lowercased() }?.range
    }

    private static func replacingSection(named name: String, in lyrics: String, with replacement: String) -> String {
        let trimmed = lyrics.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = sectionRange(named: name, in: lyrics) else {
            return trimmed.isEmpty ? replacement : trimmed + "\n\n" + replacement
        }
        let before = String(lyrics[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let after = String(lyrics[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return [before, replacement, after].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static var readyModels: [SongTextPreparation.Model] {
        FadedModelRegistry.installedText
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
    @Published private(set) var hasModelFolder = FileManager.default.fileExists(atPath: root.path)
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
    private var render: Task<Void, Error>?
    private var interrupted = false
    private var saving = false
    private var active = UIApplication.shared.applicationState == .active
    private var foregroundWait: CheckedContinuation<Void, Never>?
    private var saveTime: UIBackgroundTaskIdentifier = .invalid

    private func signalForeground() {
        let waiting = foregroundWait
        foregroundWait = nil
        waiting?.resume()
    }

    private func endSaveTime() {
        guard saveTime != .invalid else { return }
        let id = saveTime
        saveTime = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    private func suspendRender() {
        guard let attempt = generationID else { return }
        ChatScreenWake.hold(attempt, whileReplying: false)
        guard !saving, operation?.isCancelled != true else { return }
        interrupted = true
        render?.cancel()
        progress = "På pause. Sangen starter forfra, når du vender tilbage."
    }

    private(set) var generatingSongID: UUID?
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
                hasModelFolder = FileManager.default.fileExists(atPath: Self.root.path)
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
        guard !saving else { return }
        operation?.cancel()
        render?.cancel()
        signalForeground()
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
            defer {
                hasModelFolder = FileManager.default.fileExists(atPath: Self.root.path)
                busy = false; deletingModel = false; operation = nil
            }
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
        if draft.keepsBacking && draft.shouldWriteLyrics { notice = "Tilføj en sangtekst til din musik."; return }
        guard (musicReference == nil && voiceReference == nil && styleReference == nil) || referenceReady else {
            notice = "Hent først modeldelene til lydreference på iPhone."; return
        }
        busy = true; notice = nil; progress = "Gør klar på iPhone…"
        let attempt = UUID(); generationID = attempt; generatingSongID = draft.id
        operation = Task { @MainActor in
            defer {
                ChatScreenWake.hold(attempt, whileReplying: false)
                generationID = nil; generatingSongID = nil; progress = ""; busy = false
                render = nil; operation = nil; saving = false; interrupted = false
            }
            // MLX cannot submit GPU work while suspended. Keep the original inputs
            // in memory and restart only this local render, never a PC submission.
            while !Task.isCancelled {
                if !active {
                    progress = "På pause. Sangen starter forfra, når du vender tilbage."
                    await withCheckedContinuation { foregroundWait = $0 }
                }
                guard !Task.isCancelled else { break }
                guard active else { continue }
                interrupted = false
                ChatScreenWake.hold(attempt, whileReplying: true)
                let worker = Task<Void, Error> { @MainActor in
                    try Task.checkCancellation()
                    try await self.renderSong(draft, attempt: attempt, musicReference: musicReference,
                                              voiceReference: voiceReference, styleReference: styleReference)
                }
                render = worker
                do {
                    try await worker.value
                    return
                } catch {
                    render = nil
                    if Task.isCancelled { break }
                    if interrupted && !saving { continue }
                    AppDiagnostics.record(error)
                    notice = Self.failureMessage(error)
                    return
                }
            }
            notice = "Forsøget blev stoppet. Kladden og dine færdige sange er bevaret."
        }
    }

    private func renderSong(_ draft: SongDraft, attempt: UUID, musicReference: URL?,
                            voiceReference: URL?, styleReference: URL?) async throws {
        MusicPlayer.shared.pause()
        await AgentVoiceDownload.releaseSynthesisResources()
        try Task.checkCancellation()
        let style = draft.enhancePrompt ? SongPrompt.expanded(draft.promptWithMetadata(), instrumental: draft.instrumental) : draft.promptWithMetadata()
        let remixFolder = FileManager.default.temporaryDirectory.appendingPathComponent("song-remix-" + attempt.uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: remixFolder) }
        var originalVocal: URL?
        var remixSource = musicReference
        if draft.keepsRecordedVocal, let musicReference {
            let prepared = try await SongVocalRemix.prepare(musicReference, seconds: draft.seconds, in: remixFolder) { self.progress = $0 }
            originalVocal = prepared.vocal; remixSource = prepared.backing
        }
        let engineStyle: String
        if draft.keepsRecordedVocal {
            engineStyle = String(style.prefix(1_250)) + ", instrumental accompaniment only, no vocals, preserve the source tempo, key, chord changes and timing"
        } else if draft.keepsBacking {
            engineStyle = String(style.prefix(1_250)) + ", sing the supplied lyrics, follow the instrumental tempo, key and phrasing"
        } else {
            engineStyle = style
        }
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
                    guard self.generationID == attempt, !self.interrupted, !self.saving else { return }
                    self.progress = value
                }
            }
        }
        try Task.checkCancellation()
        var finished = scratch
        var balanceNote: String?
        if let originalVocal {
            progress = "Måler vokal, musik og fælles lydniveau…"
            let mixed = remixFolder.appendingPathComponent("finished.wav")
            balanceNote = try await SongVocalRemix.mix(vocal: originalVocal, backing: scratch,
                                                       seconds: draft.seconds, to: mixed)
            try Task.checkCancellation()
            finished = mixed
        } else if draft.keepsBacking {
            guard let musicReference else { throw WorkbenchError.renderFailed }
            let take = try await SongVocalRemix.prepare(scratch, seconds: draft.seconds,
                in: remixFolder, generatedVocalOnly: true) { self.progress = $0 }
            try Task.checkCancellation()
            progress = "Lægger den nye vokal over din egen musik…"
            let backing = try await PhoneSongEngine.importReference(musicReference, into: remixFolder,
                                                                    maximumSeconds: draft.seconds)
            let mixed = remixFolder.appendingPathComponent("finished.wav")
            balanceNote = try await SongVocalRemix.mix(vocal: take.vocal, backing: backing.url,
                                                       seconds: draft.seconds, to: mixed, newVocal: true)
            try Task.checkCancellation()
            finished = mixed
        }
        progress = "Kontrollerer lydfil og længde…"
        let report = try await AssistantMediaCheck.media(at: finished, expectedDuration: draft.seconds)
        try Task.checkCancellation()
        let summary = ["Lavet på denne iPhone · \(Int(duration)) sek.", balanceNote,
                       report.findings.last?.evidence].compactMap { $0 }.joined(separator: "\n")
        var job = SongJob(id: draft.id, title: draft.title, prompt: style, lyrics: draft.lyrics, favorite: draft.favorite,
            mode: draft.mode, seconds: duration, instrumental: draft.instrumental, state: "completed",
            notice: summary, created: Date.now.timeIntervalSince1970)
        job.engineLabel = SongEngineLabel.phone
        if !draft.instrumental, !draft.lyrics.isEmpty,
           AgentWhisper.availableModels(for: draft.language).contains(where: { $0 != .danish }) {
            progress = "Finder sangens tidskoder på iPhone…"
            job.timedLyrics = try? await AudioJournalNative.songLines(originalVocal ?? finished,
                locale: draft.language, duration: duration)
            try Task.checkCancellation()
            if let size = try? JSONEncoder().encode(job).count, size > 100_000 { job.timedLyrics = nil }
        }
        // No retry is allowed once a file may have been committed.
        try Task.checkCancellation()
        saving = true
        saveTime = UIApplication.shared.beginBackgroundTask(withName: "Gem sang") { [weak self] in
            Task { @MainActor in
                guard let self, self.generationID == attempt else { return }
                self.endSaveTime()
            }
        }
        defer { endSaveTime() }
        progress = "Gemmer sangen på iPhone…"
        var track = try SongLibrary().saveFile(finished, job: job)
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
        await JobNotifications.shared.completed(kind: "song", server: "phone",
            id: job.id.uuidString, title: "Din sang er klar på iPhone")
        FadedHaptics.success()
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
    @discardableResult func remove(_ job: SongJob) -> Bool {
        guard !busy, !referenceBusy, songs.contains(job) else { return false }
        MusicLibrary.shared.deleteDownload(.init(id: SongLibrary.trackID(job.id), title: job.title, artist: "Skabt i FadedAI"))
        guard !SongLibrary().containsStoredFiles(job.id) else {
            notice = "Sangen kunne ikke slettes. Prøv igen."
            return false
        }
        do { try SongVersion.Store().remove(job.id) }
        catch { notice = "Sangens versionsnote kunne ikke slettes. Prøv igen."; return false }
        let previous = songs
        songs.removeAll { $0.id == job.id }
        do { try persist(); return true }
        catch { songs = previous; notice = "Sanglisten kunne ikke gemmes. Prøv igen."; return false }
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
        shared.active = phase == .active
        if phase == .active {
            PhoneSongEngine.resume()
            shared.signalForeground()
        } else {
            PhoneSongEngine.suspend()
            shared.suspendRender()
            if phase == .background {
                if shared.generationID == nil { shared.cancel() }
                shared.cancelReferenceModel()
            }
        }
    }
}

@MainActor private enum SongVocalRemix {
    static func mix(vocal: URL, backing: URL, seconds: Double, to output: URL, newVocal: Bool = false) async throws -> String {
        // Demucs runs at 44.1 kHz. Use ACE's bounded, cancellable conversion
        // to match its 48 kHz timeline. Never rewrite a cached vocal stem.
        let aligned = try await PhoneSongEngine.importReference(vocal, into: output.deletingLastPathComponent(),
                                                                 maximumSeconds: seconds)
        defer { try? FileManager.default.removeItem(at: aligned.url) }
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try render(vocal: aligned.url, backing: backing, seconds: seconds, output: output, newVocal: newVocal)
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    nonisolated private static func render(vocal: URL, backing: URL, seconds: Double, output: URL, newVocal: Bool) throws -> String {
        try Task.checkCancellation()
        let voice = try AVAudioFile(forReading: vocal, commonFormat: .pcmFormatFloat32, interleaved: false)
        let music = try AVAudioFile(forReading: backing, commonFormat: .pcmFormatFloat32, interleaved: false)
        let block: AVAudioFrameCount = 4_800
        guard seconds.isFinite, seconds >= 10, seconds <= 180, output != vocal, output != backing else {
            throw SongVocalBalance.Failure.invalid
        }
        let sampleRate: Double = 48_000
        let expectedFrames = AVAudioFramePosition(seconds * sampleRate)
        for track in [voice, music] {
            let format = track.processingFormat
            guard format.sampleRate == sampleRate, format.channelCount == 2, track.length == expectedFrames else {
                throw SongVocalBalance.Failure.invalid
            }
        }
        guard let a = AVAudioPCMBuffer(pcmFormat: voice.processingFormat, frameCapacity: block),
              let b = AVAudioPCMBuffer(pcmFormat: music.processingFormat, frameCapacity: block),
              let disk = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 2, interleaved: true)
        else { throw SongVocalBalance.Failure.invalid }

        // Rewind the same two short local PCM files. Keep only the current
        // stereo buffers and a pair of energy totals per 100 ms in memory.
        typealias Channels = UnsafePointer<UnsafeMutablePointer<Float>>
        func blocks(_ process: (Channels, Channels, Int) throws -> Void) throws {
            voice.framePosition = 0
            music.framePosition = 0
            while music.framePosition < music.length {
                try Task.checkCancellation()
                let count = AVAudioFrameCount(min(AVAudioFramePosition(block), music.length - music.framePosition))
                try voice.read(into: a, frameCount: count)
                try music.read(into: b, frameCount: count)
                guard a.frameLength == count, b.frameLength == count,
                      let v = a.floatChannelData, let m = b.floatChannelData else { throw SongVocalBalance.Failure.invalid }
                try process(v, m, Int(count))
            }
        }

        var windows = [SongVocalBalance.Window]()
        try blocks { voice, music, count in
            var window = SongVocalBalance.Window()
            for channel in 0..<2 {
                for i in 0..<count { window.add(vocal: voice[channel][i], backing: music[channel][i]) }
            }
            windows.append(window)
        }
        let balance = try SongVocalBalance(windows: windows)
        var peak: Float = 0
        try blocks { voice, music, count in
            for channel in 0..<2 {
                for i in 0..<count {
                    peak = max(peak, abs(balance.sum(vocal: voice[channel][i], backing: music[channel][i])))
                }
            }
        }
        let gain = try balance.master(peak: peak)
        let writer = try AVAudioFile(forWriting: output, settings: disk.settings, commonFormat: .pcmFormatFloat32,
                                     interleaved: false)
        try blocks { voice, music, count in
            for channel in 0..<2 {
                for i in 0..<count {
                    music[channel][i] = balance.sum(vocal: voice[channel][i], backing: music[channel][i]) * gain
                }
            }
            try writer.write(from: b)
        }
        guard writer.framePosition == music.length else { throw SongVocalBalance.Failure.invalid }
        return balance.note(master: gain, newVocal: newVocal)
    }

    static func prepare(_ source: URL, seconds: Double, in folder: URL,
                        generatedVocalOnly: Bool = false,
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
        if !generatedVocalOnly, let saved = cache.files(for: key) {
            progress("Genbruger originalens gemte lydspor…"); stems = saved
        } else {
            if !StemSeparator.installed(.high) {
                progress("Henter vokaladskillelse i høj kvalitet · ca. 333 MB…")
                try await StemSeparator.download(.high) { _ in }
            }
            let excerpt = folder.appendingPathComponent("excerpt.wav")
            _ = try await WorkbenchAudio.excerpt(source, start: 0, seconds: seconds, to: excerpt)
            let separated = try await LocalCompute.run(minimumMiB: StemQuality.high.minimumMiB, label: "Vokal til remix · Demucs",
                                                       prepare: LocalCompute.prepareForHeavyModel) {
                progress(generatedVocalOnly ? "Isolerer den nye sangstemme…" : "Isolerer originalens vokal · høj kvalitet…")
                return try await StemSeparator.separate(excerpt, into: folder, quality: .high) { _ in }
            }
            if generatedVocalOnly {
                guard let vocal = separated["vocals"] else { throw WorkbenchError.renderFailed }
                return (vocal, source)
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
