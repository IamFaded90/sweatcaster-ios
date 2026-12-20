import Foundation

// Recognition callbacks and timers carry the originating run ID. Closing the
// input is separate from cancelling a turn: only a final result may be sent.
struct LabListeningPolicy {
    enum Phase { case idle, preparing, listening, finalizing }
    enum Step: Equatable { case wait, closeInput, deliver(String), fail(String) }
    static let unsupported = "Vælg dansk eller amerikansk engelsk til talegenkendelse."
    static let offline = "Talegenkendelse på iPhone er ikke tilgængelig for dette sprog. Tjek diktering og sprog under Indstillinger → Generelt → Tastatur."
    static let interrupted = "Dikteringen blev afbrudt. Ingen tekst er sendt. Tryk på mikrofonen for at prøve igen."
    static let missing = "Jeg hørte ingen tydelig tale. Prøv igen, eller skriv i chatten."
    static let speechDenied = "Tillad talegenkendelse for FadedAI Test under Indstillinger → Anonymitet & sikkerhed → Talegenkendelse."
    static let microphoneDenied = "Tillad mikrofonen for FadedAI Test under Indstillinger → Anonymitet & sikkerhed → Mikrofon."
    static func supported(_ language: String) -> Bool { language == "da-DK" || language == "en-US" }

    private(set) var turn: UUID?
    private(set) var phase: Phase = .idle
    private(set) var text = ""
    private var started: TimeInterval = 0
    private var changed: TimeInterval = 0
    private var closed: TimeInterval = 0

    mutating func begin() -> UUID {
        let id = UUID()
        self = Self()
        turn = id
        phase = .preparing
        return id
    }

    mutating func opened(_ id: UUID, at now: TimeInterval) {
        guard id == turn, phase == .preparing else { return }
        phase = .listening
        started = now
        changed = now
    }

    mutating func result(_ id: UUID, text candidate: String?, final: Bool, failed: Bool, at now: TimeInterval) -> Step {
        guard id == turn, phase == .listening || phase == .finalizing else { return .wait }
        if failed { return end(.fail(Self.interrupted)) }
        let clean = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if final { return end(clean.isEmpty ? .fail(Self.missing) : .deliver(clean)) }
        if !clean.isEmpty && clean != text {
            changed = now
            text = clean
        }
        return .wait
    }

    mutating func finish(_ id: UUID, at now: TimeInterval) -> Step {
        guard id == turn, phase == .listening else { return .wait }
        phase = .finalizing
        closed = now
        return .closeInput
    }

    mutating func tick(_ id: UUID, at now: TimeInterval, lastSound: TimeInterval) -> Step {
        guard id == turn else { return .wait }
        if phase == .finalizing {
            guard now - closed >= 4 else { return .wait }
            return end(.fail(text.isEmpty ? Self.missing : Self.interrupted))
        }
        guard phase == .listening else { return .wait }
        let punctuated = text.last.map { ".!?…".contains($0) } ?? false
        let quiet = now - max(changed, lastSound)
        // If speech continues but recognition lags, wait for the words too.
        if now - started >= 55 || (!text.isEmpty && quiet >= (punctuated ? 1.35 : 2.2)) {
            return finish(id, at: now)
        }
        return .wait
    }

    private mutating func end(_ step: Step) -> Step {
        self = Self()
        return step
    }
}

/// Peak mean-square energy between two UI samples. No sound leaves the
/// recognition tap, and the audio callback does not allocate or dispatch.
struct LabMicrophonePeak {
    private var peak: Float = 0

    mutating func record(energy: Float, samples: Int) {
        guard samples > 0, energy.isFinite, energy > 0 else { return }
        peak = max(peak, energy / Float(samples))
    }

    mutating func read() -> Double {
        defer { peak = 0 }
        guard peak > 0 else { return 0 }
        let decibels = 10 * log10(Double(peak))
        return min(1, max(0, (decibels + 54) / 42))
    }
}

#if canImport(UIKit)
import AVFAudio
import Combine
import Speech
import UIKit

// The AVAudioEngine tap runs on its audio thread. It must not be a closure
// isolated to MainActor. Audio buffers are consumed here and never stored.
private final class LabListeningTap: @unchecked Sendable {
    private let request: SFSpeechAudioBufferRecognitionRequest
    private let lock = NSLock()
    private var open = true
    private var sound: TimeInterval = 0
    private var peak = LabMicrophonePeak()

    init(_ request: SFSpeechAudioBufferRecognitionRequest) { self.request = request }

    func attach(to node: AVAudioInputNode) {
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { [self] buffer, _ in
            append(buffer)
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        // Never block the audio thread on a timer read or shutdown.
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard open else { return }
        request.append(buffer)
        guard let samples = buffer.floatChannelData?[0] else { return }
        var energy: Float = 0
        let count = Int(buffer.frameLength)
        for i in stride(from: 0, to: count, by: 4) {
            let value = samples[i * buffer.stride]
            energy += value * value
        }
        let sampleCount = (count + 3) / 4
        peak.record(energy: energy, samples: sampleCount)
        if energy > Float(sampleCount) * 0.0001 {
            sound = ProcessInfo.processInfo.systemUptime
        }
    }

    func read() -> (lastSound: TimeInterval, level: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (sound, peak.read())
    }

    func close() {
        lock.lock()
        let wasOpen = open
        open = false
        lock.unlock()
        if wasOpen { request.endAudio() }
    }
}

// One fresh audio graph per turn, as in FadedAI's ChatDictation. Hardware
// formats can change between TTS playback, Bluetooth and microphone input.
private final class LabListeningCapture {
    private let engine = AVAudioEngine()
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let recognizer: SFSpeechRecognizer
    private var task: SFSpeechRecognitionTask?
    private var tap: LabListeningTap?
    private var sessionActive = false

    init(_ recognizer: SFSpeechRecognizer) { self.recognizer = recognizer }
    var running: Bool { engine.isRunning }
    func read() -> (lastSound: TimeInterval, level: Double) { tap?.read() ?? (0, 0) }

    func start(update: @escaping @MainActor @Sendable (String?, Bool, Bool) -> Void) throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode: .measurement)
        try audio.setActive(true)
        sessionActive = true
        let node = engine.inputNode
        let format = node.inputFormat(forBus: 0)
        guard audio.isInputAvailable, format.channelCount > 0, format.sampleRate.isFinite, format.sampleRate > 0,
              recognizer.supportsOnDeviceRecognition else { throw CocoaError(.featureUnsupported) }
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        let input = LabListeningTap(request)
        input.attach(to: node)
        tap = input
        task = recognizer.recognitionTask(with: request) { result, failure in
            let text = result?.bestTranscription.formattedString
            let done = result?.isFinal == true
            let failed = failure != nil
            Task { @MainActor in update(text, done, failed) }
        }
        engine.prepare()
        try engine.start()
    }

    @discardableResult func closeInput() -> Bool {
        if let tap {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            tap.close()
            self.tap = nil
        }
        if sessionActive {
            do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
            catch { return false }
            sessionActive = false
        }
        return true
    }

    func stop() {
        closeInput()
        task?.cancel()
        task = nil
    }
    deinit { stop() }
}

// Notification callbacks may also arrive on an audio thread. Transfer only
// the cancellation signal, never AVAudioSession, Notification or a buffer.
private final class LabListeningWatch {
    private var observers: [NSObjectProtocol] = []

    init(background: Notification.Name, interrupt: @escaping @MainActor @Sendable () -> Void) {
        let center = NotificationCenter.default
        for name in [background,
                     AVAudioSession.interruptionNotification, AVAudioSession.routeChangeNotification,
                     AVAudioSession.mediaServicesWereResetNotification, AVAudioSession.mediaServicesWereLostNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { notice in
                if notice.name == AVAudioSession.interruptionNotification {
                    guard notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ==
                            AVAudioSession.InterruptionType.began.rawValue else { return }
                } else if notice.name == AVAudioSession.routeChangeNotification {
                    guard let code = notice.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                          let reason = AVAudioSession.RouteChangeReason(rawValue: code),
                          reason == .oldDeviceUnavailable || reason == .newDeviceAvailable ||
                          reason == .noSuitableRouteForCategory else { return }
                }
                Task { @MainActor in interrupt() }
            })
        }
    }

    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
}

@MainActor final class LabListening: ObservableObject {
    let levels = PassthroughSubject<Double, Never>()
    @Published private(set) var listening = false
    @Published private(set) var preparing = false
    @Published private(set) var partial = ""
    @Published var error: String?
    private var policy = LabListeningPolicy()
    private var capture: LabListeningCapture?
    private var watch: LabListeningWatch?
    private var worker: Task<Void, Never>?
    private var completion: (@MainActor (String) -> Void)?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    static func readiness(language: String) -> String {
        guard LabListeningPolicy.supported(language) else { return LabListeningPolicy.unsupported }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.supportsOnDeviceRecognition else { return LabListeningPolicy.offline }
        let speech = SFSpeechRecognizer.authorizationStatus()
        if speech == .denied || speech == .restricted { return LabListeningPolicy.speechDenied }
        let mic = AVAudioApplication.shared.recordPermission
        if mic == .denied { return LabListeningPolicy.microphoneDenied }
        guard speech == .authorized && mic == .granted else {
            return "Ved første brug spørger iPhone om mikrofon og talegenkendelse. Lyden bliver på telefonen."
        }
        guard recognizer.isAvailable else { return LabListeningPolicy.offline }
        return language == "da-DK" ? "Dansk talegenkendelse på iPhone er klar." : "Amerikansk engelsk talegenkendelse på iPhone er klar."
    }

    func start(language: String, final: @escaping @MainActor (String) -> Void) {
        guard policy.turn == nil else { return }
        error = nil
        guard LabListeningPolicy.supported(language) else { error = LabListeningPolicy.unsupported; return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.supportsOnDeviceRecognition else { error = LabListeningPolicy.offline; return }
        let id = policy.begin()
        preparing = true
        completion = final
        watch = LabListeningWatch(background: UIApplication.didEnterBackgroundNotification) { [weak self] in
            self?.fail(id, LabListeningPolicy.interrupted)
        }
        worker = Task { [weak self] in
            let allowed = await Self.authorizeSpeech()
            guard !Task.isCancelled, self?.policy.turn == id else { return }
            guard allowed else { self?.fail(id, LabListeningPolicy.speechDenied); return }
            let microphone = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled, self?.policy.turn == id else { return }
            guard microphone else { self?.fail(id, LabListeningPolicy.microphoneDenied); return }
            self?.open(id, recognizer)
            while !Task.isCancelled, self?.policy.turn == id {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                self?.tick(id)
            }
        }
    }

    nonisolated private static func authorizeSpeech() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    private func open(_ id: UUID, _ recognizer: SFSpeechRecognizer) {
        guard UIApplication.shared.applicationState != .background else { fail(id, LabListeningPolicy.interrupted); return }
        guard recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            fail(id, LabListeningPolicy.offline)
            return
        }
        let input = LabListeningCapture(recognizer)
        capture = input
        do {
            try input.start { [weak self] text, done, failed in
                guard let self, self.policy.turn == id else { return }
                let step = self.policy.result(id, text: text, final: done, failed: failed, at: self.now)
                self.advance(step)
            }
            policy.opened(id, at: now)
            preparing = false
            listening = true
        } catch { fail(id, "Mikrofonen kunne ikke startes. Afslut andre optagelser og prøv igen.") }
    }

    private func tick(_ id: UUID) {
        guard policy.turn == id else { return }
        if UIApplication.shared.applicationState == .background ||
            (policy.phase == .listening && capture?.running != true) {
            fail(id, LabListeningPolicy.interrupted)
            return
        }
        let reading = capture?.read()
        if let reading, listening { levels.send(reading.level) }
        let step = policy.tick(id, at: now, lastSound: reading?.lastSound ?? 0)
        if step != .wait { advance(step) }
    }

    func finish() {
        guard let id = policy.turn else { return }
        if policy.phase == .preparing { cancel(); return }
        let step = policy.finish(id, at: now)
        advance(step)
    }

    private func advance(_ step: LabListeningPolicy.Step) {
        switch step {
        case .wait:
            if partial != policy.text { partial = policy.text }
        case .closeInput:
            guard capture?.closeInput() == true else {
                cancel()
                error = LabListeningPolicy.interrupted
                return
            }
            preparing = true
            listening = false
        case .deliver(let text):
            let callback = completion
            let closed = capture?.closeInput() == true
            cancel()
            guard closed, UIApplication.shared.applicationState == .active else {
                error = LabListeningPolicy.interrupted
                return
            }
            callback?(text)
        case .fail(let message):
            cancel()
            error = message
        }
    }

    private func fail(_ id: UUID, _ message: String) {
        guard policy.turn == id else { return }
        advance(.fail(message))
    }

    func cancel() {
        policy = .init()
        worker?.cancel()
        worker = nil
        watch = nil
        capture?.stop()
        capture = nil
        completion = nil
        partial = ""
        listening = false
        preparing = false
        error = nil
    }
}
#endif
