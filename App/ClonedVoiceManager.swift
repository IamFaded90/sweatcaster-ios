import AVFoundation
import FadedAICloneRuntime
import SwiftUI

@MainActor final class ClonedVoiceManager: ObservableObject {
    static let shared = ClonedVoiceManager()
    static let base = URL.applicationSupportDirectory.appendingPathComponent("FadedAI/VoiceCloneModels", isDirectory: true)
    private static var marker: URL { base.appendingPathComponent("installed.json") }
    @Published private(set) var voices: [ClonedVoice.Voice] = []
    @Published private(set) var installed = false
    @Published private(set) var partial = false
    @Published private(set) var progress: Double?
    @Published var notice: String?
    /// Bumpes, når et stemmebillede sættes eller fjernes, så lister tegner igen,
    /// selv om selve stemmelisten er uændret.
    @Published private(set) var imageRevision = 0
    private var downloading: Task<Void, Never>?
    init() { refresh() }
    static func ready() -> Bool {
        guard let bytes = try? marker.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes < 200_000,
              let data = try? Data(contentsOf: marker), let install = try? JSONDecoder().decode(ClonedVoice.Install.self, from: data) else { return false }
        return install.valid(in: base)
    }
    func refresh() {
        voices = (try? ClonedVoice.Store().list()) ?? []
        installed = Self.ready()
        partial = !installed && (try? FileManager.default.contentsOfDirectory(atPath: Self.base.path).isEmpty) == false
    }
    func download() {
        guard downloading == nil else { return }; progress = 0; notice = nil
        downloading = Task {
            defer { progress = nil; downloading = nil; refresh() }
            do {
                try FileManager.default.createDirectory(at: Self.base, withIntermediateDirectories: true)
                let files = try await CloneRuntime.download(root: Self.base) { fraction in
                    Task { @MainActor in if self.downloading != nil { self.progress = fraction } }
                }
                try Task.checkCancellation()
                let install = ClonedVoice.Install(files: files); guard install.valid(in: Self.base) else { throw ClonedVoice.Failure.model }
                try JSONEncoder().encode(install).write(to: Self.marker, options: .atomic)
                var root = Self.base; var flags = URLResourceValues(); flags.isExcludedFromBackup = true; try root.setResourceValues(flags)
                notice = "Modellen er hentet. Nu kan du oprette og prøve en stemme uden net."
            } catch { notice = Task.isCancelled ? "Hentningen er sat på pause. Tryk Fortsæt for at prøve igen." : error.localizedDescription }
        }
    }
    func pause() { downloading?.cancel() }
    func removeModel() async {
        guard downloading == nil, !LocalCompute.isRunning else { notice = "Stop den aktive AI-opgave først."; return }
        do {
            await CloneVoiceEngine.shared.unload()
            guard downloading == nil, !LocalCompute.isRunning else { notice = "Vent til den aktive opgave er færdig."; return }
            let target = Self.base.standardizedFileURL.resolvingSymlinksInPath()
            let parent = URL.applicationSupportDirectory.appendingPathComponent("FadedAI", isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
            guard target.deletingLastPathComponent().path == parent.path,
                  target.lastPathComponent == Self.base.lastPathComponent else { throw ClonedVoice.Failure.model }
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            refresh(); notice = "Modellen er slettet. Dine navngivne stemmer er bevaret."
        } catch { notice = error.localizedDescription }
    }
    func remove(_ voice: ClonedVoice.Voice) {
        do { try ClonedVoice.Store().remove(voice.id); refresh() } catch { notice = error.localizedDescription }
    }
    func approve(_ voice: ClonedVoice.Voice) {
        do { var saved = voice; saved.previewApproved = true; try ClonedVoice.Store().save(saved); refresh() } catch { notice = error.localizedDescription }
    }
    func create(name: String, reference: URL) async throws -> ClonedVoice.Voice {
        let voice = ClonedVoice.Voice(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        guard voice.valid else { throw ClonedVoice.Failure.name }; guard Self.ready() else { throw ClonedVoice.Failure.model }
        let bytes = try reference.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let duration = try await AVURLAsset(url: reference).load(.duration)
        try ClonedVoice.recording(seconds: duration.seconds, bytes: bytes)
        let store = ClonedVoice.Store(), folder = ClonedVoice.Store().folder(voice.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var committed = false
        defer { if !committed { try? store.remove(voice.id) } }
        let output = try store.conditions(voice.id)
        await AgentVoiceDownload.releaseSynthesisResources()
        try await LocalCompute.run(minimumMiB: 2_200, label: "Opretter lokal stemme") {
            try await CloneVoiceEngine.shared.clone(reference: reference, root: Self.base, output: output)
        }
        try Task.checkCancellation(); try store.save(voice)
        guard store.ready(voice.id) else { throw ClonedVoice.Failure.missing }
        committed = true
        // Gem en sangreference ved siden af stemmen, så den senere kan bruges
        // som sangstemme. Det er den eksisterende klargøring fra sangstudiet
        // (WAV 44,1 kHz stereo, højst 30 sek. = det format, SongDraft.voice
        // forventer på PC-ruten). Fejler klargøringen, er stemmen stadig
        // oprettet til chat — men uden sangreference, og det siges ærligt.
        do {
            let data = try await SongReferenceAudio.prepare(reference, seconds: 30)
            try Task.checkCancellation()
            try data.write(to: store.reference(voice.id), options: [.atomic, .completeFileProtection])
        } catch {
            if !Task.isCancelled {
                notice = "Stemmen er oprettet, men sangreferencen kunne ikke gemmes. Stemmen virker til chat, men kan ikke vælges som sangstemme, før den oprettes igen fra optagelsen."
            }
        }
        refresh(); return voice
    }

    // MARK: - Klonet stemme som sangstemme (datasti til sangstudiet)

    /// Den gemte sangreference for en stemme, valideret som ægte WAV-lyd.
    /// Returnerer nil — aldrig voice.safetensors eller anden forkert lyd —
    /// når stemmen ikke har en gemt reference (fx oprettet før referencer
    /// blev gemt), eller filen er væk, for stor eller ikke WAV.
    private func songReferenceURL(_ voice: ClonedVoice.Voice) -> URL? {
        guard let url = try? ClonedVoice.Store().reference(voice.id),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, (45...12_000_000).contains(size),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 12), header.count == 12,
              header.prefix(4) == Data("RIFF".utf8), header[8..<12] == Data("WAVE".utf8) else { return nil }
        return url
    }

    func hasSongReference(_ voice: ClonedVoice.Voice) -> Bool { songReferenceURL(voice) != nil }

    /// Offentlig hjælper til sangstudiet: returnerer stemmens gemte lydprøve
    /// som Data i præcis det format, SongDraft.voice forventer på PC-ruten
    /// (WAV, klargjort af SongReferenceAudio.prepare ved oprettelsen).
    /// Sangstudiet kalder: `ClonedVoiceManager.shared.songReferenceData(for: voice)`
    /// og sætter resultatet som `draft.voice` (og stemmens navn som voiceName).
    /// Fejler ærligt med nil; brug songReferenceNote(for:) til en forklaring,
    /// der kan vises til brugeren.
    func songReferenceData(for voice: ClonedVoice.Voice) -> Data? {
        guard let url = songReferenceURL(voice), let data = try? Data(contentsOf: url),
              data.count >= 45, data.count <= 12_000_000,
              data.prefix(4) == Data("RIFF".utf8), data[8..<12] == Data("WAVE".utf8) else { return nil }
        return data
    }

    /// Dansk forklaring, når songReferenceData(for:) er nil — ellers nil.
    func songReferenceNote(for voice: ClonedVoice.Voice) -> String? {
        guard songReferenceData(for: voice) == nil else { return nil }
        return "Denne stemme har ingen gemt sangreference på iPhone. Opret stemmen igen fra optagelsen i Stemmestudiet, så gemmes en sangreference ved siden af stemmen."
    }

    // MARK: - Stemmebillede (egen fil i stemmens mappe, ikke i voice.json)

    func voiceImageData(_ voice: ClonedVoice.Voice) -> Data? {
        guard let url = try? ClonedVoice.Store().image(voice.id),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...2_000_000).contains(size) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Gemmer billedet normaliseret (samme CameraGuideImage.normalize, som
    /// resten af appen bruger: JPEG, højst 1.280 px og 2 MB).
    func setVoiceImage(_ voice: ClonedVoice.Voice, data: Data) {
        do {
            let normalized = try CameraGuideImage.normalize(data)
            let url = try ClonedVoice.Store().image(voice.id)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try normalized.write(to: url, options: [.atomic, .completeFileProtection])
            imageRevision &+= 1
        } catch { notice = "Billedet kunne ikke gemmes til stemmen. Prøv et andet billede." }
    }

    /// Fjerner kun billedfilen — stemmen og dens lyddata bevares.
    func removeVoiceImage(_ voice: ClonedVoice.Voice) {
        do {
            let url = try ClonedVoice.Store().image(voice.id)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            imageRevision &+= 1
        } catch { notice = error.localizedDescription }
    }
    static func audio(_ text: String, id: UUID, language: String) async throws -> Data {
        guard Self.ready(), ClonedVoice.Store().ready(id) else { throw ClonedVoice.Failure.missing }
        let voice = try ClonedVoice.Store().conditions(id)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 1_000 else { throw ClonedVoice.Failure.samples }
        return try await LocalCompute.run(minimumMiB: 1_800, label: "Oplæsning med egen stemme") {
            let samples = try await CloneVoiceEngine.shared.samples(text: text, voice: voice, root: Self.base, language: language.hasPrefix("en") ? "en" : "da")
            try Task.checkCancellation(); return try ClonedVoice.wav(samples)
        }
    }
}

@MainActor final class ClonedVoiceRecorder: ObservableObject {
    @Published private(set) var waiting = false
    @Published private(set) var recording = false
    @Published private(set) var seconds = 0.0
    @Published private(set) var url: URL?
    @Published var notice: String?
    private var recorder: AVAudioRecorder?
    private var clock: Task<Void, Never>?
    private var generation = UUID()
    func start() { start(maximum: 30) }
    func start(maximum: Double) {
        guard !recording, !waiting else { return }
        let requested = generation
        waiting = true; notice = nil
        Task {
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard generation == requested else { return }
            waiting = false
            guard allowed else { notice = "Tillad mikrofonen i iPhones indstillinger, eller vælg en lydfil."; return }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("FadedAI-voice-" + UUID().uuidString + ".m4a")
            do {
                let session = AVAudioSession.sharedInstance(); try session.setCategory(.record, mode: .measurement); try session.setActive(true)
                let capture = try AVAudioRecorder(url: file, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
                guard capture.record() else { throw ClonedVoice.Failure.recording }
                if let url { try? FileManager.default.removeItem(at: url) }
                recorder = capture; url = file; recording = true; seconds = 0
                clock = Task { while !Task.isCancelled, recording {
                    seconds = recorder?.currentTime ?? seconds
                    if seconds >= min(180, max(1, maximum)) || recorder?.isRecording != true { stop(); return }
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                } }
            } catch {
                try? FileManager.default.removeItem(at: file)
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                notice = "Mikrofonen kunne ikke starte. Prøv igen, eller vælg en lydfil."
            }
        }
    }
    func stop() {
        generation = UUID(); waiting = false
        guard let recorder else { return }
        seconds = recorder.currentTime
        recorder.stop(); self.recorder = nil; recording = false; clock?.cancel(); clock = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    func clear() { stop(); if let url { try? FileManager.default.removeItem(at: url) }; url = nil; seconds = 0; notice = nil }
}

/// Only holds a local file while it is playing. Old callbacks cannot end a newer preview.
@MainActor final class RecordingPreview: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playing = false
    private var player: AVAudioPlayer?

    func play(_ url: URL, from seconds: Double = 0) throws {
        stop()
        try start(AVAudioPlayer(contentsOf: url), from: seconds)
    }

    func play(data: Data) throws {
        stop()
        try start(AVAudioPlayer(data: data), from: 0)
    }

    private func start(_ audio: AVAudioPlayer, from seconds: Double) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        player = audio
        audio.delegate = self
        audio.currentTime = seconds
        guard audio.play() else { stop(); throw ClonedVoice.Failure.recording }
        playing = true
    }

    func stop() {
        guard let audio = player else { return }
        audio.delegate = nil
        audio.stop()
        player = nil
        playing = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        finish(ObjectIdentifier(player))
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        finish(ObjectIdentifier(player))
    }
    private nonisolated func finish(_ id: ObjectIdentifier) {
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == id else { return }
            self.stop()
        }
    }
}
