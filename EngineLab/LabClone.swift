#if canImport(UIKit)
import AVFoundation
import FadedAICloneRuntime
import SwiftUI

// Based on FadedAI's ClonedVoiceManager. Only the model and its transfer
// are shared. Profile state and the playback permission are scoped to a bot.
@MainActor enum LabClone {
    private static var pending = [UUID: UUID]()
    static func unload() async { await CloneVoiceEngine.shared.unload() }

    static func purge(owner: UUID) throws {
        guard !LabVoiceGate.busy else { throw LabCloneStore.Failure.busy }
        pending.removeValue(forKey: owner)
        try LabCloneStore.Store(owner: owner).purge()
    }

    static func audio(owner: UUID, id: String, text: String, language: String) async throws -> Data {
        guard let id = UUID(uuidString: id) else { throw LabCloneStore.Failure.missing }
        return try await render(owner: owner, id: id, text: text, language: language, preview: false)
    }

    static func preview(owner: UUID, id: UUID, language: String) async throws -> Data {
        let prompt = language == "en-US"
            ? "Hi, this is my new voice. Do you like how I sound today?"
            : "Hej, her er min nye stemme. Hvordan synes du, den lyder i dag?"
        return try await render(owner: owner, id: id, text: prompt, language: language, preview: true)
    }

    private static func render(owner: UUID, id: UUID, text: String, language: String, preview: Bool) async throws -> Data {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 1_000 else {
            throw LabCloneStore.Failure.samples
        }
        let code = try LabCloneStore.language(language)
        let store = LabCloneStore.Store(owner: owner)
        guard LabCloneModels.shared.available else { throw LabCloneStore.Failure.model }
        return try await LabVoiceGate.run(engine: .clone, minimumMiB: 1_800) {
            try Task.checkCancellation()
            try await LabCloneModels.shared.requireReady()
            let voice = try store.playback(id, preview: preview)
            let root = LabCloneModels.base
            let samples = try await CloneVoiceEngine.shared.samples(text: text, voice: voice, root: root, language: code)
            try Task.checkCancellation()
            return try await encode(samples)
        }
    }

    nonisolated private static func encode(_ samples: [Float]) async throws -> Data {
        try Task.checkCancellation()
        return try LabCloneStore.wav(samples)
    }

    static func create(owner: UUID, name: String, reference: URL) async throws -> LabCloneStore.Voice {
        let voice = LabCloneStore.Voice(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        guard voice.valid else { throw LabCloneStore.Failure.name }
        guard LabCloneModels.shared.available else { throw LabCloneStore.Failure.model }
        guard pending[owner] == nil else { throw LabCloneStore.Failure.busy }
        let token = UUID()
        pending[owner] = token
        defer { if pending[owner] == token { pending.removeValue(forKey: owner) } }
        let bytes = try reference.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let duration = try await AVURLAsset(url: reference).load(.duration)
        try LabCloneStore.recording(seconds: duration.seconds, bytes: bytes)
        try Task.checkCancellation()

        let store = LabCloneStore.Store(owner: owner)
        return try await LabVoiceGate.run(engine: .clone, minimumMiB: 2_200) {
            try Task.checkCancellation()
            guard pending[owner] == token else { throw CancellationError() }
            try await LabCloneModels.shared.requireReady()
            var committed = false
            defer { if !committed { try? store.remove(voice.id) } }
            let output = try store.prepare(voice.id)
            try await CloneVoiceEngine.shared.clone(reference: reference, root: LabCloneModels.base, output: output)
            try Task.checkCancellation()
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: output.path)
            try store.save(voice)
            guard store.ready(voice.id) else { throw LabCloneStore.Failure.storage }
            committed = true
            return voice
        }
    }

    // Decode the bounded clip off the main actor. Never hand a file provider's URL
    // directly to the model. The only persisted audio-derived data is the profile.
    nonisolated static func inspect(_ url: URL) async throws -> Double {
        let input = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = input.processingFormat
        guard (1...8).contains(format.channelCount), (8_000...192_000).contains(format.sampleRate),
              let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
            throw LabCloneStore.Failure.recording
        }
        let seconds = Double(input.length) / format.sampleRate
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try LabCloneStore.recording(seconds: seconds, bytes: bytes)
        var decoded = 0
        var audible = false
        while decoded < input.length {
            try Task.checkCancellation()
            try input.read(into: chunk)
            let count = Int(chunk.frameLength)
            guard count > 0, let channels = chunk.floatChannelData else { break }
            decoded += count
            for index in 0..<Int(format.channelCount) {
                let samples = UnsafeBufferPointer(start: channels[index], count: count)
                guard samples.allSatisfy(\.isFinite) else { throw LabCloneStore.Failure.recording }
                if !audible { audible = samples.contains { abs($0) > 0.001 } }
            }
        }
        guard audible else { throw LabCloneStore.Failure.silent }
        let realDuration = Double(decoded) / format.sampleRate
        try LabCloneStore.recording(seconds: realDuration, bytes: bytes)
        return realDuration
    }

    nonisolated static func importFile(_ url: URL) async throws -> URL {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard url.isFileURL, info.isRegularFile == true, info.isSymbolicLink != true else {
            throw LabCloneStore.Failure.recording
        }
        let ext = try LabCloneStore.allowedExtension(url.pathExtension, bytes: info.fileSize ?? 0)
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("FadedAI-reference-" + UUID().uuidString + "." + ext)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var audio = Data()
        while let chunk = try file.read(upToCount: 65_536), !chunk.isEmpty {
            try Task.checkCancellation()
            guard audio.count + chunk.count <= 20_000_000 else { throw LabCloneStore.Failure.recording }
            audio.append(chunk)
        }
        guard audio.count == info.fileSize else { throw LabCloneStore.Failure.recording }
        try Task.checkCancellation()
        try audio.write(to: copy, options: [.atomic, .completeFileProtection])
        return copy
    }
}

@MainActor final class LabCloneModels: ObservableObject {
    static let shared = LabCloneModels()
    static let base = URL.applicationSupportDirectory.appendingPathComponent("VoiceCloneModels", isDirectory: true)
    private static var marker: URL { base.appendingPathComponent("installed.json") }
    @Published private(set) var installed = false
    @Published private(set) var partial = false
    @Published private(set) var progress: Double?
    @Published private(set) var removing = false
    @Published var notice: String?
    private var downloading: Task<Void, Never>?
    private var transfer = UUID()
    var available: Bool { installed && !removing && progress == nil && downloading == nil }

    init() { refresh() }

    nonisolated private static func validated(_ base: URL) -> Bool {
        guard (try? LabCloneStore.safeFile(base.lastPathComponent, in: .applicationSupportDirectory)) != nil,
              let marker = try? LabCloneStore.safeFile("installed.json", in: base),
              let bytes = try? marker.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes < 200_000,
              let data = try? Data(contentsOf: marker),
              let install = try? JSONDecoder().decode(LabCloneStore.Install.self, from: data) else { return false }
        return install.valid(in: base)
    }
    nonisolated private static func validateForUse(_ base: URL) async -> Bool { validated(base) }
    func requireReady() async throws {
        guard available else { throw LabCloneStore.Failure.model }
        let valid = await Self.validateForUse(Self.base)
        try Task.checkCancellation()
        guard valid, available else { refresh(); throw LabCloneStore.Failure.model }
    }
    func refresh() {
        installed = downloading == nil && !removing && Self.validated(Self.base)
        partial = !installed && FileManager.default.fileExists(atPath: Self.base.path)
    }
    func download() {
        guard downloading == nil, !removing, !installed else { return }
        let current = UUID()
        transfer = current
        progress = 0
        notice = nil
        downloading = Task {
            defer { progress = nil; downloading = nil; refresh() }
            do {
                var root = try LabCloneStore.safeFile(Self.base.lastPathComponent, in: .applicationSupportDirectory)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try root.setResourceValues(flags)
                let files = try await CloneRuntime.download(root: root) { fraction in
                    Task { @MainActor in
                        guard self.transfer == current, self.downloading != nil else { return }
                        self.progress = max(self.progress ?? 0, min(1, fraction))
                    }
                }
                try Task.checkCancellation()
                let install = LabCloneStore.Install(files: files)
                guard install.valid(in: root) else { throw LabCloneStore.Failure.model }
                try JSONEncoder().encode(install).write(to: Self.marker, options: .atomic)
                notice = "Modellen er klar til at oprette og bruge lokale stemmer."
            } catch {
                if Task.isCancelled { notice = "Hentning sat på pause. Helt hentede filer genbruges." }
                else if (error as? CocoaError)?.code == .fileWriteOutOfSpace { notice = "Der er for lidt ledig plads på iPhone." }
                else { notice = "Kunne ikke hente hele modellen. Kontrollér pladsen og dit netværk, og fortsæt hentningen." }
            }
        }
    }
    func pause() { downloading?.cancel() }

    func removeModel() async {
        guard downloading == nil, !LabVoiceGate.busy, !removing else {
            notice = LabCloneStore.Failure.busy.localizedDescription
            return
        }
        removing = true
        defer { removing = false; refresh() }
        do {
            await LabClone.unload()
            guard downloading == nil, !LabVoiceGate.busy else { throw LabCloneStore.Failure.busy }
            let target = try LabCloneStore.safeFile(Self.base.lastPathComponent, in: .applicationSupportDirectory)
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            notice = "Modelpakken er fjernet. Dine navngivne stemmer er bevaret."
        } catch { notice = LabCloneStore.Failure.removal.localizedDescription }
    }
}

@MainActor final class LabCloneRecorder: ObservableObject {
    @Published private(set) var waiting = false
    @Published private(set) var recording = false
    @Published private(set) var seconds = 0.0
    @Published private(set) var url: URL?
    @Published var notice: String?
    private var recorder: AVAudioRecorder?
    private var clock: Task<Void, Never>?
    private var generation = UUID()
    func start() {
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
                guard capture.prepareToRecord() else { throw LabCloneStore.Failure.recording }
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
                guard capture.record(forDuration: 30) else { throw LabCloneStore.Failure.recording }
                if let url { try? FileManager.default.removeItem(at: url) }
                recorder = capture; url = file; recording = true; seconds = 0
                clock = Task { while !Task.isCancelled, recording {
                    seconds = max(seconds, recorder?.currentTime ?? 0)
                    if seconds >= 30 || recorder?.isRecording != true { stop(); return }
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
        seconds = max(seconds, recorder.currentTime)
        recorder.stop(); self.recorder = nil; recording = false; clock?.cancel(); clock = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    func clear() { stop(); if let url { try? FileManager.default.removeItem(at: url) }; url = nil; seconds = 0; notice = nil }
}

/// Only holds a local file while it is playing. Old callbacks cannot end a newer preview.
@MainActor final class LabClonePreview: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playing = false
    private var player: AVAudioPlayer?
    @Published private(set) var listening: UUID?
    @Published private(set) var heard = Set<UUID>()

    func play(_ url: URL, from seconds: Double = 0) throws {
        stop()
        try start(AVAudioPlayer(contentsOf: url), from: seconds)
    }

    func play(data: Data, profile: UUID) throws {
        stop()
        try start(AVAudioPlayer(data: data), from: 0)
        listening = profile
    }

    private func start(_ audio: AVAudioPlayer, from seconds: Double) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        player = audio
        audio.delegate = self
        audio.currentTime = seconds
        guard audio.play() else { stop(); throw LabCloneStore.Failure.recording }
        playing = true
    }

    func stop() {
        guard let audio = player else { return }
        audio.delegate = nil
        audio.stop()
        player = nil
        playing = false
        listening = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        finish(ObjectIdentifier(player), completed: flag)
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        finish(ObjectIdentifier(player), completed: false)
    }
    private nonisolated func finish(_ id: ObjectIdentifier, completed: Bool) {
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == id else { return }
            if completed, let profile = self.listening { self.heard.insert(profile) }
            self.stop()
        }
    }
}
#endif
