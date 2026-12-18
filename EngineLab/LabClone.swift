#if canImport(UIKit)
import AVFoundation
import Speech
import NaturalLanguage
import FadedAICloneRuntime
import SwiftUI

@MainActor final class LabPicoPack: ObservableObject {
    static let shared = LabPicoPack()
    static let pocket = LabPicoPack(english:true)
    let english: Bool
    var folder: URL { english ? PocketSpeech.base : PicoSpeech.base }
    @Published var progress: Double?
    @Published var notice: String?
    @Published private(set) var ready = false
    @Published private(set) var partial = false
    private var transfer: Task<Void,Never>?
    init(english:Bool = false) { self.english = english; refresh() }
    private func refresh() {
        let root = folder
        partial = FileManager.default.fileExists(atPath:root.path)
        if english {
            ready = partial && FileManager.default.fileExists(atPath:root.appendingPathComponent("assets.json").path)
            return
        }
        ready = partial && PicoSpeech.assets.allSatisfy { asset in
            (try? root.appendingPathComponent(asset.0).resourceValues(forKeys:[.fileSizeKey]).fileSize) == asset.1
        } && FileManager.default.fileExists(atPath:root.appendingPathComponent("verified").path)
    }
    func start() {
        guard transfer == nil, !ready else { return }
        progress = 0; notice = nil
        transfer = Task {
            defer { transfer = nil; progress = nil; refresh() }
            do {
                if english {
                    try await LabVoiceGate.run(engine:.pocket,minimumMiB:1500) {
                        await LabClone.unload()
                        try await PocketSpeech.install()
                    }
                    return
                }
                try await PicoSpeech.install { fraction in
                    Task { @MainActor in
                        if let previous = self.progress { self.progress = max(previous,fraction) }
                    }
                }
                try Task.checkCancellation()
                try Data().write(to:PicoSpeech.base.appendingPathComponent("verified"),options:.atomic)
            } catch { notice = "Hentning stoppet. Hele, kontrollerede filer genbruges." }
        }
    }
    func stop() { transfer?.cancel() }
    func remove() {
        guard transfer == nil, !LabVoiceGate.busy else { notice = "Stop først den aktive opgave."; return }
        do {
            let url = try LabCloneStore.safeFile(folder.lastPathComponent,in:.applicationSupportDirectory)
            try FileManager.default.removeItem(at:url)
            notice = nil
        } catch { notice = "Kunne ikke fjerne pakken." }
        refresh()
    }
    func audio(_ v:LabVoiceSettings,text:String) async throws -> Data {
        if english {
            guard ready, v.language == "en-US" else { throw LabVoiceFailure.unavailable }
            return try await LabVoiceGate.run(engine:.pocket,minimumMiB:1500) {
                guard self.ready else { throw LabVoiceFailure.unavailable }
                await LabClone.unload()
                return try await PocketSpeech.audio(text:text,speaker:v.choice.id)
            }
        }
        guard ready, v.language == "da-DK" else { throw LabVoiceFailure.unavailable }
        return try await LabVoiceGate.run(engine:.pico,minimumMiB:1800) {
            guard self.ready else { throw LabVoiceFailure.unavailable }
            await LabClone.unload()
            let samples = try await PicoSpeech.samples(text:text,speaker:v.choice.id)
            return try LabCloneStore.wav(samples)
        }
    }
}

enum LabReferenceDSP {
    nonisolated static func prepare(_ reference: URL) async throws -> URL {
        let input = try AVAudioFile(forReading:reference, commonFormat:.pcmFormatFloat32, interleaved:false)
        let rate = input.processingFormat.sampleRate
        guard rate >= 8000, rate <= 96000, input.length > 0, Double(input.length) <= rate * 61,
              input.processingFormat.channelCount <= 2,
              let pcm = AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:AVAudioFrameCount(input.length))
        else { throw LabVoiceFailure.invalid }
        try input.read(into:pcm)
        guard let channels = pcm.floatChannelData, pcm.frameLength > 0 else { throw LabVoiceFailure.invalid }
        let count = Int(pcm.frameLength)
        var mono = Array(repeating:Float.zero,count:count)
        for channel in 0..<Int(input.processingFormat.channelCount) {
            for i in mono.indices { mono[i] += channels[channel][i] / Float(input.processingFormat.channelCount) }
        }
        let filtered = LabVoiceFilter.process(mono, hz:Int(rate))
        guard let format = AVAudioFormat(standardFormatWithSampleRate:rate,channels:1),
              let out = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(filtered.count)),
              let samples = out.floatChannelData else { throw LabVoiceFailure.invalid }
        out.frameLength = AVAudioFrameCount(filtered.count)
        filtered.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress { samples[0].update(from:base,count:filtered.count) }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        do {
            let file = try AVAudioFile(forWriting:url,settings:format.settings)
            try file.write(from:out)
            return url
        } catch { try? FileManager.default.removeItem(at:url); throw error }
    }
}

@MainActor enum LabLocalListen {
    static func transcript(_ url: URL, _ locale: String) async -> String? {
        guard !Task.isCancelled, let recognizer = SFSpeechRecognizer(locale:Locale(identifier:locale)),
              recognizer.supportsOnDeviceRecognition else { return nil }
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            await withCheckedContinuation { (reply: CheckedContinuation<Void,Never>) in
                SFSpeechRecognizer.requestAuthorization { _ in reply.resume() }
            }
        }
        guard !Task.isCancelled, SFSpeechRecognizer.authorizationStatus() == .authorized else { return nil }
        let request = SFSpeechURLRecognitionRequest(url:url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        let (stream, sink) = AsyncStream<String>.makeStream()
        let job = recognizer.recognitionTask(with:request) { result,error in
            if let result, result.isFinal {
                sink.yield(result.bestTranscription.formattedString); sink.finish()
            } else if error != nil { sink.finish() }
        }
        let timeout = Task {
            try? await Task.sleep(for:.seconds(18))
            sink.finish()
        }
        defer { timeout.cancel(); job.cancel(); sink.finish() }
        for await text in stream { return text }
        return nil
    }

    static func detect(_ url: URL) async -> String {
        var candidates = [String]()
        for (locale, lang, label) in [("da-DK",NLLanguage.danish,"dansk"),("en-US",.english,"engelsk"),("sv-SE",.swedish,"svensk"),("nb-NO",.norwegian,"norsk")] {
            guard !Task.isCancelled else { break }
            if let text = await transcript(url,locale), text.count > 20,
               NLLanguageRecognizer.dominantLanguage(for:text) == lang { candidates.append(label) }
        }
        return candidates.count == 1 ? "Muligt sprog: " + candidates[0] + ". Du vælger selv prøvesprog." : "Sproget er usikkert, eller lokal genkendelse mangler. Vælg selv prøvesprog."
    }

    static func check(_ data: Data, expected:String, language:String) async -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at:url) }
        do { try data.write(to:url,options:.completeFileProtection) }
        catch { return "Kunne ikke kontrollere prøven." }
        guard let result = await transcript(url, language) else { return "Lokal talegenkendelse er ikke tilgængelig." }
        return LabVoiceFilter.compare(expected,result)
    }
}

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

    static func audio(owner: UUID, id: String, text: String, language: String, style: String? = nil) async throws -> Data {
        guard let id = UUID(uuidString: id) else { throw LabCloneStore.Failure.missing }
        return try await render(owner: owner, id: id, text: text, language: language, preview: false, style: style)
    }

    static func preview(owner: UUID, id: UUID, language: String) async throws -> Data {
        let prompt = language == "en-US"
            ? "Hi, this is my new voice. Do you like how I sound today?"
            : "Hej, her er min nye stemme. Hvordan synes du, den lyder i dag?"
        return try await render(owner: owner, id: id, text: prompt, language: language, preview: true)
    }

    private static func render(owner: UUID, id: UUID, text: String, language: String, preview: Bool, style: String? = nil) async throws -> Data {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 1_000 else {
            throw LabCloneStore.Failure.samples
        }
        let code = try LabCloneStore.language(language)
        let store = LabCloneStore.Store(owner: owner)
        let roest = LabDanishWeight(rawValue:style ?? "")
        if let roest { guard code == "da", roest.present else { throw LabVoiceFailure.unavailable } }
        let pack = ((style == "Turbo" && code == "en") || roest == .small) ? LabCloneModels.turbo : LabCloneModels.shared
        guard pack.available else { throw LabVoiceFailure.unavailable }
        return try await LabVoiceGate.run(engine: .clone, minimumMiB: roest == nil ? 1_800 : 3_600) {
            try Task.checkCancellation()
            try await pack.requireReady()
            let voice = try store.playback(id, preview: preview)
            let root = pack.root
            for attempt in 0...1 {
                try Task.checkCancellation()
                let samples = try await CloneVoiceEngine.shared.samples(text: text, voice: voice, root: root, language: code, style: style)
                try Task.checkCancellation()
                if !samples.isEmpty && samples.allSatisfy({ $0.isFinite }) && samples.contains(where: { abs($0) > 0.00001 }) {
                    return try await encode(samples)
                }
                if attempt == 1 { throw LabVoiceFailure.corrupt }
            }
            throw LabVoiceFailure.corrupt
        }
    }

    nonisolated private static func encode(_ samples: [Float]) async throws -> Data {
        try Task.checkCancellation()
        return try LabCloneStore.wav(samples)
    }

    static func create(owner: UUID, name: String, reference: URL, optimize: Bool = false) async throws -> LabCloneStore.Voice {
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
            let prepared = optimize ? try await LabReferenceDSP.prepare(reference) : nil
            defer { if let prepared { try? FileManager.default.removeItem(at:prepared) } }
            try Task.checkCancellation()
            try await CloneVoiceEngine.shared.clone(reference: prepared ?? reference, root: LabCloneModels.base, output: output)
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
    static let turbo = LabCloneModels(turbo:true)
    let isTurbo: Bool
    var root: URL { isTurbo ? URL.applicationSupportDirectory.appendingPathComponent("VoiceTurboModels",isDirectory:true) : Self.base }
    private var marker: URL { root.appendingPathComponent("installed.json") }
    @Published private(set) var installed = false
    @Published private(set) var partial = false
    @Published private(set) var progress: Double?
    @Published private(set) var removing = false
    @Published var notice: String?
    private var downloading: Task<Void, Never>?
    private var transfer = UUID()
    var available: Bool { installed && !removing && progress == nil && downloading == nil }

    init(turbo: Bool = false) { isTurbo = turbo; refresh() }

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
        let valid = await Self.validateForUse(self.root)
        try Task.checkCancellation()
        guard valid, available else { refresh(); throw LabCloneStore.Failure.model }
    }
    func refresh() {
        installed = downloading == nil && !removing && Self.validated(self.root)
        partial = !installed && FileManager.default.fileExists(atPath: self.root.path)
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
                var root = try LabCloneStore.safeFile(self.root.lastPathComponent, in: .applicationSupportDirectory)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try root.setResourceValues(flags)
                let files = try await CloneRuntime.download(root: root, turbo: self.isTurbo) { fraction in
                    Task { @MainActor in
                        guard self.transfer == current, self.downloading != nil else { return }
                        self.progress = max(self.progress ?? 0, min(1, fraction))
                    }
                }
                try Task.checkCancellation()
                let install = LabCloneStore.Install(files: files)
                guard install.valid(in: root) else { throw LabCloneStore.Failure.model }
                try JSONEncoder().encode(install).write(to: self.marker, options: .atomic)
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
            let target = try LabCloneStore.safeFile(self.root.lastPathComponent, in: .applicationSupportDirectory)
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
    func resetApproval() { stop(); heard.removeAll() }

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
