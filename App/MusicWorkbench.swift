import AVFoundation
import MusicWorkbenchRuntime
import CastBrowserFeature
import SwiftUI
import UIKit

@MainActor final class MusicWorkbench: ObservableObject {
    static let shared = MusicWorkbench()
    struct Source: Codable { let folder: UUID; let filename: String; let title: String; let seconds: Double }
    @Published var link = ""
    @Published private(set) var source: Source?
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var fraction: Double?
    @Published private(set) var notice: String?
    @Published private(set) var waveform: [Float] = []
    @Published var start = 0.0
    @Published var length = 30.0
    @Published var mix = SongMixSettings()
    @Published private(set) var quality = StemQuality.high
    @Published private(set) var stems: [String: URL] = [:]
    @Published private(set) var modelReady = false
    @Published private(set) var result: URL?
    @Published private(set) var playing: URL?
    @Published private(set) var importedSourceURL: URL?
    private(set) var playbackID: UUID?
    private var comparisonKey: String?
    private var comparisonOffset = 0.0
    private var comparisonRate = 1.0
    private var stemKey: StemCacheKey?
    private var task: Task<Void, Never>?
    private var playback: AVAudioPlayer?
    private var playbackEnd: Task<Void, Never>?
    private var playbackNotifications: [NSObjectProtocol] = []
    private var operation = UUID()
    @Published private(set) var mixContinues = false
    private let root: URL
    var sourceURL: URL? { source.map { root.appendingPathComponent($0.folder.uuidString).appendingPathComponent($0.filename) } }
    var clipSeconds: Double { min(max(1, length), max(1, (source?.seconds ?? 30) - start), 180) }
    private var cache: StemCache { StemCache(root: root) }
    private var selectedStemKey: StemCacheKey? {
        source.flatMap { try? StemCacheKey(source: $0.folder, start: start, seconds: clipSeconds, quality: quality) }
    }
    var stemsMatch: Bool { stemKey != nil && stemKey == selectedStemKey && stems.count == 4 }
    private init() {
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath().appendingPathComponent("FadedAI/MusicWorkbench")
        quality = UserDefaults.standard.string(forKey: "fadedai.stems.quality").flatMap(StemQuality.init(rawValue:)) ?? .high
        StemSeparator.configure(root.appendingPathComponent("Models"))
        modelReady = StemSeparator.installed(quality)
        if let data = try? Data(contentsOf: root.appendingPathComponent("source.json")),
           let saved = try? JSONDecoder().decode(Source.self, from: data),
           saved.filename.range(of: #"^source\.[a-z0-9]{1,8}$"#, options: .regularExpression) != nil,
           (1...901).contains(saved.seconds),
           FileManager.default.fileExists(atPath: root.appendingPathComponent(saved.folder.uuidString).appendingPathComponent(saved.filename).path) {
            source = saved; length = min(30, saved.seconds)
        }
        restoreCachedStems()
        let center = NotificationCenter.default
        playbackNotifications = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in self?.stopPlayback() }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                guard note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                Task { @MainActor in self?.stopPlayback() }
            },
            center.addObserver(forName: Notification.Name("FadedAIMusicPlaying"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.stopPlayback() }
            },
            center.addObserver(forName: Notification.Name("FadedAILocalVideoPlaying"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.stopPlayback() }
            },
        ]
    }
    func cancel() { task?.cancel(); status = "Stopper…" }
    func invalidateMix() { result = nil; stopPlayback(); restoreCachedStems() }
    func selectQuality(_ value: StemQuality) {
        guard !busy, quality != value else { return }
        quality = value; UserDefaults.standard.set(value.rawValue, forKey: "fadedai.stems.quality")
        modelReady = StemSeparator.installed(value); invalidateMix()
        notice = stemsMatch ? "Dine gemte spor er klar · " + quality.title : nil
    }
    private func restoreCachedStems() {
        guard let key = selectedStemKey, key != stemKey, let saved = cache.files(for: key) else { return }
        stems = saved; stemKey = key
    }
    func removeModel() {
        guard !busy else { return }
        StemSeparator.removeModel(quality); modelReady = StemSeparator.installed(quality)
        notice = modelReady ? "Modellen kunne ikke slettes. Prøv igen." : quality.modelName + " er slettet. Dine lydfiler og færdige spor er bevaret."
    }
    func deleteMix() {
        guard !busy, let result else { return }
        stopPlayback()
        do {
            try MusicWorkbenchFiles.removeMix(result, root: root)
            self.result = nil
            notice = "Mixet er slettet fra lydværkstedet. Kopier, du har gemt i Musik, er bevaret."
        } catch { notice = "Mixet kunne ikke slettes: " + error.localizedDescription }
    }
    func clearWorkFiles() {
        guard !busy else { return }
        stopPlayback()
        do {
            try MusicWorkbenchFiles.clear(root: root)
            source = nil; importedSourceURL = nil; waveform = []; stems = [:]; stemKey = nil; result = nil
            start = 0; length = 30; mix = SongMixSettings(); link = ""; status = ""; fraction = nil
            notice = "Lydværkstedet er ryddet. Modeller, originaler i Filer og kopier gemt i Musik er bevaret."
        } catch { notice = "Ikke alle arbejdsfiler kunne slettes. Prøv igen. " + error.localizedDescription }
    }
    func background() {
        if busy, !FadedBackgroundWork.isRunning(.mix, id: operation) { cancel() }
        stopPlayback()
    }
    func deleteSeparatedTracks(_ expected: [String: URL]) {
        guard !busy, stemsMatch, let key = stemKey, stems == expected, cache.files(for: key) == expected else {
            notice = "Sporene er ændret. Vælg dem igen."; return
        }
        let directory = cache.directory(for: key)
        guard expected.values.allSatisfy({ $0.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL }) else { return }
        if let playing, expected.values.contains(playing) { stopPlayback() }
        do {
            let names = Set(expected.values.map { $0.lastPathComponent }).union(["complete.json"])
            let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            guard Set(contents) == names,
                  directory.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
            else { notice = "Mappen indeholder andre filer. Ingen spor blev slettet."; return }
            try FileManager.default.removeItem(at: directory)
            stems = [:]; stemKey = nil; mix = SongMixSettings()
            notice = "De fire spor er slettet. Originalen er bevaret."
        } catch { notice = "Sporene kunne ikke slettes." }
    }

    func stopPlayback() {
        playbackEnd?.cancel()
        playbackEnd = nil
        playback?.stop()
        playback = nil
        playbackID = nil
        playing = nil
    }

    func stopPlayback(ifCurrent id: UUID) {
        if playbackID == id { stopPlayback() }
    }

    @discardableResult
    func preview(_ file: URL, excerpt: Bool = false, maximumSeconds: Double? = nil, togglesCurrent: Bool = true) -> UUID? {
        comparisonKey = nil
        if playing == file, togglesCurrent { stopPlayback(); return nil }
        do {
            let player = try AVAudioPlayer(contentsOf: file)
            player.currentTime = excerpt ? start : 0
            let remaining = player.duration - player.currentTime
            let duration = excerpt ? min(clipSeconds, remaining) : remaining
            if let maximumSeconds, !maximumSeconds.isFinite || maximumSeconds <= 0 { throw WorkbenchError.invalidAudio }
            let seconds = maximumSeconds.map { min(duration, $0) } ?? duration
            return try startPlayback(player, file: file, seconds: seconds)
        } catch {
            notice = "Lyden kunne ikke afspilles. " + error.localizedDescription
            return nil
        }
    }

    /// Switch at the same relative time, so A/B is useful for judging a remix.
    @discardableResult
    func compare(original: URL, version: URL, originalStart: Double = 0, seconds: Double,
                 versionRate: Double = 1, playOriginal: Bool) -> UUID? {
        guard (0.8...1.4).contains(versionRate), seconds.isFinite, seconds > 0, originalStart.isFinite, originalStart >= 0 else {
            notice = "Vælg et gyldigt uddrag og tempo."
            return nil
        }
        let key = original.absoluteString + "|" + version.absoluteString + "|\(originalStart)|\(seconds)|\(versionRate)"
        let rate = playOriginal ? 1 : versionRate
        let position = comparisonKey == key ? MusicMixTimeline.offset(
            current: playback?.currentTime ?? comparisonOffset, previousStart: comparisonOffset,
            previousRate: comparisonRate, excerptDuration: seconds, nextRate: rate
        ) : 0
        let offset = playOriginal ? originalStart : 0
        do {
            let file = playOriginal ? original : version
            let player = try AVAudioPlayer(contentsOf: file)
            player.currentTime = min(offset + position, max(0, player.duration - 0.05))
            let remaining = min(max(0.05, seconds / rate - position), max(0.05, player.duration - player.currentTime))
            let id = try startPlayback(player, file: file, seconds: remaining)
            comparisonKey = key
            comparisonOffset = offset
            comparisonRate = rate
            return id
        } catch {
            notice = "Sammenligningen kunne ikke afspilles. " + error.localizedDescription
            return nil
        }
    }

    private func startPlayback(_ player: AVAudioPlayer, file: URL, seconds: Double) throws -> UUID {
        guard seconds.isFinite, seconds > 0 else { throw WorkbenchError.invalidAudio }
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try AVAudioSession.sharedInstance().setActive(true)
        stopPlayback()
        if MusicPlayer.shared.canPause { MusicPlayer.shared.pause() }
        guard player.play() else { throw WorkbenchError.invalidAudio }
        let id = UUID()
        playback = player
        playbackID = id
        playing = file
        playbackEnd = Task {
            do { try await Task.sleep(for: .seconds(seconds)); stopPlayback(ifCurrent: id) }
            catch {}
        }
        return id
    }
    private func begin(_ title: String, work: @escaping @MainActor (UUID) async throws -> Void) {
        guard !busy else { return }
        stopPlayback(); busy = true; notice = nil; fraction = nil; status = title
        let id = UUID(); operation = id
        task = Task {
            defer { busy = false; fraction = nil; task = nil; modelReady = StemSeparator.installed(quality) }
            do { try await work(id); try Task.checkCancellation() }
            catch { notice = Task.isCancelled ? "Stoppet. Din valgte lyd er bevaret; du kan prøve igen." : error.localizedDescription }
        }
    }
    private func progress(_ value: Double, title: String, id: UUID) {
        guard busy, operation == id, task?.isCancelled != true else { return }
        fraction = value.isFinite && value >= 0 ? min(1, value) : nil; status = title
    }
    private func folder() throws -> URL {
        let directory = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
    private func accept(_ file: URL, title: String) async throws {
        let seconds = try await WorkbenchAudio.duration(file)
        guard seconds.isFinite, seconds >= 1 else { throw WorkbenchError.invalidAudio }
        guard seconds <= 900 else { throw YouTubeSongLink.Failure.tooLarge }
        let peaks = try await WorkbenchAudio.waveform(file)
        try Task.checkCancellation()
        guard let folder = UUID(uuidString: file.deletingLastPathComponent().lastPathComponent) else { throw WorkbenchError.invalidAudio }
        let value = Source(folder: folder, filename: file.lastPathComponent, title: title, seconds: seconds)
        try JSONEncoder().encode(value).write(to: root.appendingPathComponent("source.json"), options: [.atomic, .completeFileProtection])
        source = value; importedSourceURL = nil; waveform = peaks; start = 0; length = min(30, seconds)
        stems = [:]; stemKey = nil; result = nil; mix = SongMixSettings()
        status = "Lyden er klar"; notice = "Vælg et uddrag nedenfor. Originalen er bevaret."
    }
    func downloadLink() {
        guard let parsed = try? YouTubeSongLink(link) else { notice = YouTubeSongLink.Failure.invalid.localizedDescription; return }
        begin("Finder lyden på YouTube…") { [self] id in
            let directory = try folder(); var accepted = false
            defer { if !accepted { try? FileManager.default.removeItem(at: directory) } }
            let imported = try await YouTubeSongDownload.download(parsed, into: directory, status: { title in
                Task { @MainActor in self.progress(-1, title: title, id: id) }
            }) { bytes, total in
                Task { @MainActor in
                    self.progress(total > 0 ? Double(bytes) / Double(total) : -1,
                        title: "Henter lyd · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))", id: id)
                }
            }
            status = "Kontrollerer lydfilen…"; fraction = nil
            try await accept(imported.file, title: imported.title); accepted = true
        }
    }
    func importAudio(_ selection: Result<URL, Error>) {
        switch selection {
        case .success(let file): importFile(file, title: file.deletingPathExtension().lastPathComponent)
        case .failure(let error) where error is CancellationError || (error as? CocoaError)?.code == .userCancelled:
            break
        case .failure(let error): notice = "Lydfilen kunne ikke åbnes. " + error.localizedDescription
        }
    }

    func importFile(_ url: URL, title: String) {
        begin("Åbner lyden…") { [self] _ in
            let directory = try folder(); var accepted = false
            defer { if !accepted { try? FileManager.default.removeItem(at: directory) } }
            // Keep the real container extension for imported MP3/M4A/WAV files.
            // Only the private copy is processed; the source remains untouched.
            let suffix = url.pathExtension.lowercased()
            let safeSuffix = suffix.range(of: #"^[a-z0-9]{1,8}$"#, options: .regularExpression) != nil ? suffix : "audio"
            let target = directory.appendingPathComponent("source." + safeSuffix)
            let copy = Task.detached {
                try Task.checkCancellation()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard info.isRegularFile == true, (45...100_000_000).contains(info.fileSize ?? 0) else { throw YouTubeSongLink.Failure.tooLarge }
                try FileManager.default.copyItem(at: url, to: target)
            }
            try await withTaskCancellationHandler { try await copy.value } onCancel: { copy.cancel() }
            try await accept(target, title: title); importedSourceURL = url; accepted = true
        }
    }
    func downloadModel() {
        let selected = quality
        begin("Henter \(selected.modelName) · ca. \(selected.downloadMB) MB…") { [self] id in
            try await StemSeparator.download(selected) { value in
                let percent = value.isFinite ? Int(min(1, max(0, value)) * 100) : 0
                Task { @MainActor in self.progress(value, title: "Henter Demucs · \(percent) %", id: id) }
            }
            notice = selected.title + " er klar. Sporene laves på denne iPhone."
        }
    }
    func separate() {
        guard let file = sourceURL, let key = selectedStemKey, !busy else { return }
        if let saved = cache.files(for: key) { stems = saved; stemKey = key; notice = "Dine gemte spor er klar."; return }
        guard modelReady else { notice = "Hent først " + quality.modelName + "."; return }
        let from = start, seconds = clipSeconds, selected = quality, store = cache
        begin("Klargør dit uddrag…") { [self] id in
            let directory = try folder()
            defer { try? FileManager.default.removeItem(at: directory) }
            let excerpt = directory.appendingPathComponent("excerpt.wav")
            _ = try await WorkbenchAudio.excerpt(file, start: from, seconds: seconds, to: excerpt)
            status = "Venter på plads til Demucs…"
            let separated = try await LocalCompute.run(minimumMiB: selected.minimumMiB, label: "Lydspor · " + selected.title,
                                                       prepare: LocalCompute.prepareForHeavyModel) {
                self.status = "Skiller vokal og instrumenter ad…"
                return try await StemSeparator.separate(excerpt, into: directory, quality: selected) { value in
                    let percent = value.isFinite ? Int(min(1, max(0, value)) * 100) : 0
                    Task { @MainActor in self.progress(value, title: "Skiller spor ad · \(percent) %", id: id) }
                }
            }
            try Task.checkCancellation()
            status = "Gemmer sporene til dine næste mix…"; fraction = nil
            let saving = Task.detached { try store.commit(separated, for: key) }
            let saved = try await withTaskCancellationHandler { try await saving.value } onCancel: { saving.cancel() }
            try Task.checkCancellation()
            stems = saved; stemKey = key; result = nil; mix = SongMixSettings()
            // Stems now live in the reusable cache; the working excerpt can be removed.
            notice = "Fire spor er klar · " + selected.title + ". De er gemt, så næste mix kan bruge dem igen."
        }
    }
    func render() {
        guard let file = sourceURL, mix.valid else { return }
        guard clipSeconds / mix.effectiveTempo <= 180 else { notice = "Vælg et kortere uddrag, så det langsommere mix højst varer tre minutter."; return }
        let settings = mix, from = start, seconds = clipSeconds, tracks = stemsMatch ? stems : [:]
        begin("Laver dit mix…") { [self] id in
            try Task.checkCancellation()
            let directory = try folder(); var accepted = false
            defer {
                if !accepted { try? FileManager.default.removeItem(at: directory) }
                FadedBackgroundWork.finish(.mix, id: id, success: accepted)
                mixContinues = false
            }
            FadedBackgroundWork.start(.mix, id: id) { [weak self] state in
                guard let self, self.operation == id else { return }
                self.mixContinues = state == .running
                if state == .expired, UIApplication.shared.applicationState == .background { self.cancel() }
            }
            var inputs = tracks
            if inputs.isEmpty {
                let excerpt = directory.appendingPathComponent("excerpt.wav")
                _ = try await WorkbenchAudio.excerpt(file, start: from, seconds: seconds, to: excerpt)
                inputs = ["original": excerpt]
            }
            let output = directory.appendingPathComponent("mix.wav")
            try await WorkbenchAudio.mix(files: inputs, gains: settings.gains, bass: Float(settings.bassDB),
                warmth: Float(settings.warmthDB), reverb: Float(settings.reverb), compress: settings.compression,
                seconds: seconds, to: output) { value in
                    Task { @MainActor in
                        guard value.isFinite, (0...1).contains(value) else { return }
                        self.progress(value, title: "Laver mix · \(Int(value * 100)) %", id: id)
                        FadedBackgroundWork.update(.mix, id: id, fraction: value * (settings.effectiveTempo == 1 ? 1 : 0.6))
                    }
                }
            if settings.effectiveTempo != 1 {
                status = "Tilpasser tempo uden at flytte tonehøjden…"; fraction = 0
                let adjusted = directory.appendingPathComponent("tempo.wav")
                try await WorkbenchAudio.tempo(output, rate: settings.effectiveTempo, to: adjusted) { value in
                    Task { @MainActor in
                        guard value.isFinite, (0...1).contains(value) else { return }
                        self.progress(value, title: "Tilpasser tempo · \(Int(value * 100)) %", id: id)
                        FadedBackgroundWork.update(.mix, id: id, fraction: 0.6 + value * 0.4)
                    }
                }
                try Task.checkCancellation()
                _ = try FileManager.default.replaceItemAt(output, withItemAt: adjusted)
            }
            try Task.checkCancellation(); result = output; accepted = true; notice = "Dit mix er klar. Originalen er uændret."
        }
    }
    func reference(_ mode: SongMode, onPhone: Bool, useMix: Bool = false, completion: @escaping () -> Void) {
        guard let file = useMix ? result : sourceURL else { return }
        guard !SongStudioSession.shared.busy, !PhoneSongStudio.shared.busy, !PhoneSongStudio.shared.referenceBusy else {
            notice = "Lad den igangværende sang blive færdig, før du skifter reference."
            return
        }
        // The mix already contains the excerpt; do not seek to the original offset again.
        let from = useMix ? 0 : start, seconds = useMix ? clipSeconds / mix.effectiveTempo : clipSeconds
        let title = (source?.title ?? "YouTube") + (useMix ? " · mit mix" : "")
        begin("Klargør reference til sangstudiet…") { [self] _ in
            let directory = try folder()
            defer { try? FileManager.default.removeItem(at: directory) }
            let excerpt = directory.appendingPathComponent("reference.wav")
            _ = try await WorkbenchAudio.excerpt(file, start: from, seconds: seconds, to: excerpt)
            let imported = try await SongReferenceAudio.importPhone(excerpt, voice: false)
            var accepted = false
            defer { if !accepted { SongReferenceAudio.discardPhoneCopy(imported.url) } }
            let data = onPhone ? nil : try await SongReferenceAudio.prepare(imported.url, seconds: imported.seconds)
            try Task.checkCancellation()
            guard !SongStudioSession.shared.busy, !PhoneSongStudio.shared.busy, !PhoneSongStudio.shared.referenceBusy else {
                notice = "Der er startet en sang. Din lyd er klar; vælg den som reference, når sangen er færdig."
                return
            }
            let session = SongStudioSession.shared
            session.onPhone = onPhone; session.draft.mode = mode; session.draft.favorite = title
            session.draft.seconds = min(session.draft.seconds, max(10, imported.seconds.rounded(.down)))
            session.clearPhoneMusic()
            session.phoneMusicURL = imported.url; session.phoneMusicName = title
            session.phoneMusicSeconds = imported.seconds
            session.draft.source = data; session.sourceName = onPhone ? "" : title
            session.notice = "Dit valgte lyduddrag bruges som reference."
            accepted = true; completion()
        }
    }
    func saveMix() {
        guard let result, !busy else { return }
        let title = String((source?.title ?? "Mit mix").prefix(85)) + " · mit mix"
        do {
            let job = SongJob(id: UUID(), title: title, prompt: "AudioKit-mix", lyrics: "", favorite: source?.title ?? "", mode: .remix,
                seconds: clipSeconds / mix.effectiveTempo, instrumental: stemsMatch && mix.vocals == 0, state: "completed",
                notice: "Lavet på denne iPhone · lydmix", created: Date().timeIntervalSince1970)
            let track = try SongLibrary().saveFile(result, job: job)
            MusicLibrary.shared.addGenerated(track)
            try PhoneSongStudio.shared.registerLocalEdit(job)
            notice = "Gemt i Mit bibliotek."
        } catch { notice = "Mixet kunne ikke gemmes. " + error.localizedDescription }
    }
}
