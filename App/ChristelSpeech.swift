import AVFAudio
import FadedAISpeakerRuntime
import Security
import SwiftUI

struct ChristelConfiguration: Codable, Sendable {
    let region: String
    let key: String

    static let voice = "da-DK-ChristelNeural"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "dk.fadedai.azure-speech",
         kSecAttrAccount as String: voice]
    }

    var valid: Bool {
        (2...30).contains(region.utf8.count) &&
            region.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) } &&
            (1...512).contains(key.utf8.count) && key.utf8.allSatisfy { (33...126).contains($0) }
    }

    static func load() -> Self? {
        var filter = query
        filter[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(filter as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let config = try? JSONDecoder().decode(Self.self, from: data), config.valid else { return nil }
        return config
    }

    func save() throws {
        guard valid else { throw APIError.input }
        let data = try JSONEncoder().encode(self)
        let status = SecItemUpdate(Self.query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status != errSecSuccess else { return }
        guard status == errSecItemNotFound else { throw APIError.storage }
        var item = Self.query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw APIError.storage }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw APIError.storage }
    }
}

enum ChristelSpeech {
    static func markup(_ text: String) -> String {
        let clean = text.unicodeScalars.filter {
            $0.value == 9 || $0.value == 10 || $0.value == 13 ||
                (32...0xD7FF).contains($0.value) || (0xE000...0xFFFD).contains($0.value) ||
                (0x10000...0x10FFFF).contains($0.value)
        }
        let escaped = String(String.UnicodeScalarView(clean))
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return """
        <speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" xml:lang="da-DK"><voice name="\(ChristelConfiguration.voice)">\(escaped)</voice></speak>
        """
    }

    static func audio(for text: String, configuration: ChristelConfiguration) async throws -> Data {
        guard configuration.valid, (1...8_000).contains(text.utf8.count),
              let url = URL(string: "https://\(configuration.region).tts.speech.microsoft.com/cognitiveservices/v1")
        else { throw APIError.input }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.httpBody = Data(markup(text).utf8)
        request.setValue(configuration.key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        request.setValue("application/ssml+xml", forHTTPHeaderField: "Content-Type")
        request.setValue("audio-24khz-48kbitrate-mono-mp3", forHTTPHeaderField: "X-Microsoft-OutputFormat")
        request.setValue("FadedAI", forHTTPHeaderField: "User-Agent")

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 35
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let mime = response.mimeType, ["audio/mpeg", "audio/mp3"].contains(mime),
              response.expectedContentLength <= 2_000_000 else { throw APIError.malformed }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2_000_000 else { throw APIError.malformed }
            data.append(byte)
        }
        guard !data.isEmpty else { throw APIError.malformed }
        return data
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

enum PCSpeechPassages {
    // Only the spoken copy changes. Keep source links and references intact
    // in the transcript. Do not remove ordinary numbers, prices or subscripts.
    static func spokenProse(_ text: String) -> String {
        let result = text
            .replacingOccurrences(of: #"(?i)\b(?:https?://|www\.)[^\s<>]*[^\s<>.,!?:;)]"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<![\p{L}\d])\[\d{1,3}(?:\s*[,–-]\s*\d{1,3})*\]"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]+([.,!?;])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else {
            // Keep symbol-only answers working. A bare source URL needs a short cue.
            if text.range(of: #"(?i)\b(?:https?://|www\.)"#, options: .regularExpression) != nil {
                return "Link"
            }
            return text
        }
        return result
    }

    static func speech(_ text: String, maximumScalars: Int, opening: Int) -> [String] {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return pieces(clean, maximumScalars: maximumScalars, firstMaximumScalars: opening)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    // The paired Python service counts Unicode code points in each request.
    static func split(_ text: String) -> [String] {
        pieces(text, maximumScalars: 500).compactMap {
            let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    // Keep boundary whitespace so a translated passage can be put back into its paragraph.
    static func pieces(_ text: String, maximumScalars: Int, firstMaximumScalars: Int? = nil) -> [String] {
        precondition(maximumScalars > 0)
        let openingLimit = min(maximumScalars, max(1, firstMaximumScalars ?? maximumScalars))
        let scalars = text.unicodeScalars
        var remaining = scalars[...]
        var parts: [String] = []
        while !remaining.isEmpty {
            let chunkLimit = parts.isEmpty ? openingLimit : maximumScalars
            let limit = remaining.index(remaining.startIndex, offsetBy: chunkLimit, limitedBy: remaining.endIndex) ?? remaining.endIndex
            var end = limit
            if limit < remaining.endIndex {
                let window = remaining[..<limit]
                let sentence = window.indices.reversed().first { i in
                    let c = remaining[i]
                    return c == "\n" || c == "\r" || ("!.?…".unicodeScalars.contains(c)
                        && remaining[remaining.index(after: i)].properties.isWhitespace)
                }
                if let split = sentence ?? window.lastIndex(where: { $0.properties.isWhitespace }) {
                    end = remaining.index(after: split)
                } else {
                    var boundary = limit
                    while boundary > remaining.startIndex, boundary.samePosition(in: text) == nil {
                        boundary = remaining.index(before: boundary)
                    }
                    if boundary > remaining.startIndex { end = boundary }
                }
            }
            parts.append(String(remaining[..<end]))
            remaining = remaining[end...]
        }
        return parts
    }
}

/// Time from the user's tap through synthesis to the first playback request. Never keeps text, audio, account identifiers or agent names.
struct SpeechPlaybackTiming {
    private(set) var startedAt = ContinuousClock.now
    private(set) var firstAudio: Duration?
    private(set) var interruptions = 0
    private(set) var timeouts = 0
    private(set) var failures = 0
    private(set) var deadline: ContinuousClock.Instant?
    private var budget = Duration.seconds(12)

    mutating func begin(slowerVoice: Bool, now: ContinuousClock.Instant = .now) {
        startedAt = now
        firstAudio = nil
        budget = .seconds(slowerVoice ? 25 : 12)
        waitForAudio(now: now)
    }

    mutating func waitForAudio(now: ContinuousClock.Instant = .now) {
        deadline = now.advanced(by: budget)
    }

    func expired(at time: ContinuousClock.Instant = .now) -> Bool {
        deadline.map { time >= $0 } ?? false
    }

    mutating func playing(now: ContinuousClock.Instant = .now) {
        deadline = nil
        if firstAudio == nil { firstAudio = startedAt.duration(to: now) }
    }

    enum End { case completed, interrupted, expired, failed }
    mutating func end(_ reason: End) {
        deadline = nil
        switch reason {
        case .completed: break
        case .interrupted: interruptions += 1
        case .expired: timeouts += 1
        case .failed: failures += 1
        }
    }

    var firstMilliseconds: Int? {
        guard let time = firstAudio?.components else { return nil }
        return Int(time.seconds * 1_000 + time.attoseconds / 1_000_000_000_000_000)
    }
}

@MainActor final class ChristelPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var loading = false
    @Published private(set) var playing = false
    @Published private(set) var notice: String?
    // Runde C (03C/03F): pause ved den enkelte besked og genoptagelse fra
    // den sætning, der blev afbrudt (fx af et opkald eller et stop).
    @Published private(set) var paused = false
    private var currentPassageIndex: Int?
    private var resumePassageIndex: Int?
    private var resumeAction: ((Int) -> Void)?
    var hasResumePoint: Bool { resumeAction != nil && resumePassageIndex != nil }

    func pausePlayback() {
        guard playing, !paused, let player else { return }
        player.pause()
        paused = true
    }

    func resumePlayback() {
        guard paused, let player else { return }
        if player.play() { paused = false }
    }

    func resumeInterrupted() {
        guard let action = resumeAction, let index = resumePassageIndex else { return }
        resumeAction = nil
        resumePassageIndex = nil
        action(index)
    }
    private var player: AVAudioPlayer?
    private var pending: Task<Void, Never>?
    private var stallMonitor: Task<Void, Never>?
    private var headset: AgentHeadsetInterruption?
    private(set) var timing = SpeechPlaybackTiming()
    private var endOfPassage: CheckedContinuation<Void, Never>?
    private var run = UUID()
    private var sessionActive = false
    private var pausesMusic = true
    private var motionOwner: UUID?
    private var metering: Task<Void, Never>?

    func play(text: String, pc: LiveAPI?) {
        play(text: text, pc: pc, startPassage: 0)
    }

    // 03F (Plan 5): Christel-enkeltkaldet bruger nu samme passager og
    // genoptagelse som playKokoro/playDownloaded — teksten deles i
    // sætningsdele, så resumeInterrupted() også virker her i stedet for
    // at starte hele svaret forfra efter en afbrydelse.
    private func play(text: String, pc: LiveAPI?, startPassage: Int) {
        stop()
        let configuration = ChristelConfiguration.load()
        guard configuration != nil || pc != nil else {
            notice = "Forbind Christel med Microsoft Speech først."
            return
        }
        guard (1...8_000).contains(text.utf8.count) else {
            notice = "Vælg oplæsning på iPhone til dette lange svar."
            return
        }
        let allParts = PCSpeechPassages.speech(text, maximumScalars: 500, opening: 120)
        guard startPassage < allParts.count else { return }
        resumeAction = { [weak self] from in
            self?.play(text: text, pc: pc, startPassage: from)
        }
        currentPassageIndex = startPassage
        start(parts: Array(allParts.dropFirst(startPassage)), agentID: VillageBot.lumiID,
              failure: "Christel kunne ikke læse op. Tjek forbindelsen til Microsoft Speech.",
              onPassage: { [weak self] index in self?.currentPassageIndex = startPassage + index }) { text in
            if let configuration {
                return try await ChristelSpeech.audio(for: text, configuration: configuration)
            }
            guard let pc else { throw APIError.input }
            return try await pc.christelAudio(text)
        }
    }

    func playKokoro(text: String, voice: String, agentID: UUID, pc: LiveAPI) {
        playKokoro(text: text, voice: voice, agentID: agentID, pc: pc, startPassage: 0)
    }

    private func playKokoro(text: String, voice: String, agentID: UUID, pc: LiveAPI, startPassage: Int) {
        stop()
        let allParts = PCSpeechPassages.speech(text, maximumScalars: 500, opening: 120)
        guard startPassage < allParts.count else { return }
        resumeAction = { [weak self] from in
            self?.playKokoro(text: text, voice: voice, agentID: agentID, pc: pc, startPassage: from)
        }
        currentPassageIndex = startPassage
        start(parts: Array(allParts.dropFirst(startPassage)), agentID: agentID, failure: "Kokoro kunne ikke læse op på den parrede PC.",
              onPassage: { [weak self] index in self?.currentPassageIndex = startPassage + index }) { part in
            try await pc.kokoroAudio(part, voice: voice)
        }
    }

    func playAgentVoice(text: String, voice: AgentPCVoice, agentID: UUID, pc: LiveAPI, pan: Float = 0) {
        playAgentVoice(text: text, voice: voice, agentID: agentID, pc: pc, pan: pan, startPassage: 0)
    }

    private func playAgentVoice(text: String, voice: AgentPCVoice, agentID: UUID, pc: LiveAPI, pan: Float, startPassage: Int) {
        stop()
        let allParts = PCSpeechPassages.speech(text, maximumScalars: 500, opening: 120)
        guard startPassage < allParts.count else { return }
        resumeAction = { [weak self] from in
            self?.playAgentVoice(text: text, voice: voice, agentID: agentID, pc: pc, pan: pan, startPassage: from)
        }
        currentPassageIndex = startPassage
        startClips(parts: Array(allParts.dropFirst(startPassage)), agentID: agentID, pan: pan, failure: "\(voice.name) kunne ikke læse op på den parrede PC.",
                   onPassage: { [weak self] index in self?.currentPassageIndex = startPassage + index }) { part in
            try await pc.agentPCVoiceClip(part, voice: voice)
        }
    }

    func playDownloaded(text: String, voice: DownloadedAgentVoice, agentID: UUID?, language: String = "da-DK",
                        rate: Double = 1, pan: Float = 0, quickStart: Bool = false, pausesMusic: Bool = true,
                        headset: AgentHeadsetInterruption? = nil, startPassage: Int = 0) {
        stop()
        guard AgentVoiceDownload.available(voice) else {
            notice = "Hent stemmepakken under Vælg og hør stemmer."
            return
        }
        let locale = language == "auto" ? LocalSpeechVoice.detectedReplyLanguage(text) ?? "da-DK" : language
        // Choose once for the whole answer, not once per sentence: holding the
        // current model in RAM must never make the next passage switch voices.
        let selected: DownloadedAgentVoice
        if voice.isAutomatic {
            let downloads = AgentVoiceDownload.shared
            do {
                selected = try PhoneVoiceRoute.choose(voice, language: locale,
                    available: Set(NativeVoicePack.allCases.filter { $0.installed && downloads.installing != $0 }),
                    original: downloads.installed, freeMiB: LocalCompute.headroom / 1_048_576)
            } catch {
                notice = Self.voiceIssue(error, fallback: "Der er ingen klar stemme til dette sprog.")
                return
            }
        } else {
            selected = voice
        }
        let allParts = PCSpeechPassages.speech(text, maximumScalars: 180, opening: quickStart ? 90 : 120)
        if startPassage > 0, startPassage >= allParts.count {
            notice = "Oplæsningen var allerede færdig."
            return
        }
        let parts = Array(allParts.dropFirst(max(0, startPassage)))
        // Genoptagelse sker med samme stemme, sprog og hastighed, men uden
        // headset-lytning: den skal slås til igen af brugeren.
        resumeAction = { [weak self] from in
            self?.playDownloaded(text: text, voice: voice, agentID: agentID, language: language,
                                 rate: rate, pan: pan, quickStart: quickStart, pausesMusic: pausesMusic,
                                 headset: nil, startPassage: from)
        }
        currentPassageIndex = max(0, startPassage)
        let slow = selected.cloneID != nil || selected.engine != nil
        let usePlayerRate = slow || voice.isAutomatic
        requestedRate = usePlayerRate ? Float(min(1.8, max(0.6, rate.isFinite ? rate : 1))) : 1
        playPipeline(parts: parts, agentID: agentID, pan: pan, pausesMusic: pausesMusic,
                     slowerVoice: slow, headset: headset, failure: "Telefonen kunne ikke læse op med " + selected.name + ".",
                     onPassage: { [weak self] index in self?.currentPassageIndex = max(0, startPassage) + index }) { part, play in
            var received = false
            let stream = AgentVoiceDownload.stream(part, voice: selected, language: locale, rate: usePlayerRate ? 1 : rate)
            for try await data in stream {
                try Task.checkCancellation()
                try await play(AgentSpeechClip(audio: data))
                received = true
            }
            guard received else { throw APIError.malformed }
        }
    }

    func playRoomVoice(_ utterance: AVSpeechUtterance, agentID: UUID?, pan: Float) {
        stop()
        start(parts: [utterance], agentID: agentID, pan: pan, failure: "Din valgte iPhone-stemme kunne ikke læse op i rummet.") { utterance in
            try await VillageRoomSpeechAudio.render(utterance)
        }
    }

    private var requestedPan: Float = 0
    private var requestedRate: Float = 1

    func updatePan(_ value: Float) {
        requestedPan = min(1, max(-1, value))
        player?.pan = requestedPan
    }

    func start<Part>(parts: [Part], agentID: UUID?, pan: Float = 0, pausesMusic: Bool = true, failure: String,
                             onPassage: ((Int) -> Void)? = nil,
                             audio: @escaping @MainActor (Part) async throws -> Data) {
        startClips(parts: parts, agentID: agentID, pan: pan, pausesMusic: pausesMusic, failure: failure, onPassage: onPassage) { part in
            AgentSpeechClip(audio: try await audio(part))
        }
    }

    private func startClips<Part>(parts: [Part], agentID: UUID?, pan: Float = 0, pausesMusic: Bool = true, failure: String,
                                 onPassage: ((Int) -> Void)? = nil,
                                 audio: @escaping @MainActor (Part) async throws -> AgentSpeechClip) {
        playPipeline(parts: parts, agentID: agentID, pan: pan, pausesMusic: pausesMusic, failure: failure, onPassage: onPassage) { part, play in
            let clip = try await audio(part)
            try await play(clip)
        }
    }

    private func playPipeline<Part>(
        parts: [Part], agentID: UUID?, pan: Float, pausesMusic: Bool,
        slowerVoice: Bool = false, headset: AgentHeadsetInterruption? = nil, failure: String,
        onPassage: ((Int) -> Void)? = nil,
        render: @escaping @MainActor (Part, @MainActor (AgentSpeechClip) async throws -> Void) async throws -> Void
    ) {
        guard !parts.isEmpty else { notice = "Der er ingen tekst at læse op."; return }
        self.pausesMusic = pausesMusic
        self.headset = headset
        let current = run
        updatePan(pan)
        loading = true
        timing.begin(slowerVoice: slowerVoice)
        armTimeout()
        pending = Task {
            do {
                for (index, part) in parts.enumerated() {
                    try Task.checkCancellation()
                    onPassage?(index)
                    try await render(part) { clip in
                        try Task.checkCancellation()
                        guard current == self.run else { throw CancellationError() }
                        // Pull only one next clip while the current one is playing.
                        await self.waitForPassage()
                        try Task.checkCancellation()
                        guard current == self.run else { throw CancellationError() }
                        // This second gate also covers a delayed wake from suspension.
                        if self.timing.expired() {
                            self.expire()
                            throw CancellationError()
                        }
                        try self.playPassage(clip, agentID: agentID)
                    }
                }
                await waitForPassage()
                if current == run { stop(reason: .completed) }
            } catch {
                if !Task.isCancelled, current == run { await waitForPassage() }
                guard !Task.isCancelled, current == run else { return }
                stop(reason: .failed)
                if case APIError.http(_, let problem) = error, let message = problem?.message {
                    notice = message
                } else {
                    notice = Self.voiceIssue(error, fallback: failure)
                }
            }
        }
    }

    private static func voiceIssue(_ error: Error, fallback: String) -> String {
        if let voice = error as? NativeSpeech.Failure { return voice.errorDescription ?? fallback }
        if case LocalComputeError.lowMemory = error {
            return "Der er for lidt ledig hukommelse til denne stemme. Stop en anden lokal opgave og prøv igen."
        }
        return fallback
    }

    private func armTimeout() {
        stallMonitor?.cancel()
        let current = run
        guard let deadline = timing.deadline else { return }
        stallMonitor = Task { [weak self] in
            do { try await ContinuousClock().sleep(until: deadline) } catch { return }
            guard let self, !Task.isCancelled, self.run == current,
                  self.player == nil, self.timing.expired() else { return }
            self.expire()
        }
    }

    private func expire() {
        stop(reason: .expired)
        notice = "Oplæsningen tog for lang tid og blev stoppet. Tryk på oplæsning for at prøve igen."
    }

    private func waitForPassage() async {
        guard player != nil else { return }
        await withCheckedContinuation { endOfPassage = $0 }
    }

    private func playPassage(_ clip: AgentSpeechClip, agentID: UUID?) throws {
        let audioPlayer = try AVAudioPlayer(data: clip.audio)
        if !sessionActive {
            // The music host accompanies playback; pausing here cancels its own task.
            if pausesMusic { MusicPlayer.shared.pause() }
            motionOwner = VillageSpeechMotion.shared.begin(agentID: agentID) { [weak self] in self?.stop() }
            let session = AVAudioSession.sharedInstance()
            if pausesMusic {
                if let headset, headset.mayListen {
                    try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
                } else {
                    headset = nil
                    try session.setCategory(.playback, mode: .spokenAudio)
                }
            }
            try session.setActive(true)
            sessionActive = true
            if let headset {
                guard headset.mayListen else { throw APIError.input }
                try headset.begin()
            }
        }
        audioPlayer.delegate = self
        audioPlayer.isMeteringEnabled = true
        audioPlayer.pan = requestedPan
        audioPlayer.enableRate = true; audioPlayer.rate = requestedRate
        guard !timing.expired() else { expire(); throw CancellationError() }
        player = audioPlayer
        guard audioPlayer.play() else { player = nil; throw APIError.malformed }
        stallMonitor?.cancel()
        timing.playing()
        paused = false
        playing = true
        loading = false
        metering = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.player === audioPlayer, let owner = self.motionOwner else { return }
                audioPlayer.updateMeters()
                VillageSpeechMotion.shared.audio(decibels: Double(audioPlayer.averagePower(forChannel: 0)), owner: owner)
                if !clip.cues.isEmpty {
                    VillageSpeechMotion.shared.viseme(SpeechLipCue.openness(in: clip.cues, at: audioPlayer.currentTime), owner: owner)
                }
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
        }
    }

    private func resumeAfterPassage() {
        let completion = endOfPassage
        endOfPassage = nil
        completion?.resume()
    }

    func stop() { stop(reason: .interrupted) }

    private func stop(reason: SpeechPlaybackTiming.End) {
        // En afbrudt eller stoppet oplæsning med hentet stemme kan fortsættes
        // fra den aktuelle sætning. En færdig oplæsning rydder punktet.
        if reason == .completed {
            resumeAction = nil
            resumePassageIndex = nil
        } else if resumeAction != nil, let currentPassageIndex {
            resumePassageIndex = currentPassageIndex
        }
        currentPassageIndex = nil
        paused = false
        if playing || loading { timing.end(reason) }
        stallMonitor?.cancel()
        stallMonitor = nil
        let keepListening = headset?.endPlayback() == true
        headset = nil
        requestedRate = 1
        pausesMusic = true
        metering?.cancel()
        metering = nil
        if let motionOwner { VillageSpeechMotion.shared.end(owner: motionOwner) }
        motionOwner = nil
        run = UUID()
        pending?.cancel()
        pending = nil
        loading = false
        playing = false
        notice = nil
        player?.stop()
        player = nil
        resumeAfterPassage()
        if sessionActive {
            sessionActive = false
            if !keepListening && !MusicPlayer.shared.playing && !MusicPlayer.shared.loading {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let identity = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == identity else { return }
            guard flag else { self.stop(reason: .failed); self.notice = "Lyden kunne ikke afspilles færdig."; return }
            self.metering?.cancel()
            self.metering = nil
            self.paused = false
            self.player = nil
            if let owner = self.motionOwner { VillageSpeechMotion.shared.setSpeaking(false, owner: owner) }
            self.loading = self.endOfPassage == nil
            if self.loading {
                self.timing.waitForAudio()
                self.armTimeout()
            }
            self.resumeAfterPassage()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(player, successfully: false)
    }
}
