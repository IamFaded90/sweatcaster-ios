import AVFAudio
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

@MainActor final class ChristelPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var loading = false
    @Published private(set) var playing = false
    @Published private(set) var notice: String?
    private var player: AVAudioPlayer?
    private var pending: Task<Void, Never>?
    private var endOfPassage: CheckedContinuation<Void, Never>?
    private var run = UUID()
    private var sessionActive = false
    private var pausesMusic = true
    private var motionOwner: UUID?
    private var metering: Task<Void, Never>?

    func play(text: String, pc: LiveAPI?) {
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
        start(parts: [text], agentID: VillageBot.lumiID, failure: "Christel kunne ikke læse op. Tjek forbindelsen til Microsoft Speech.") { text in
            if let configuration {
                return try await ChristelSpeech.audio(for: text, configuration: configuration)
            }
            guard let pc else { throw APIError.input }
            return try await pc.christelAudio(text)
        }
    }

    func playKokoro(text: String, voice: String, agentID: UUID, pc: LiveAPI) {
        stop()
        start(parts: PCSpeechPassages.split(text), agentID: agentID, failure: "Kokoro kunne ikke læse op på den parrede PC.") { part in
            try await pc.kokoroAudio(part, voice: voice)
        }
    }

    func playAgentVoice(text: String, voice: AgentPCVoice, agentID: UUID, pc: LiveAPI, pan: Float = 0) {
        stop()
        startClips(parts: PCSpeechPassages.split(text), agentID: agentID, pan: pan, failure: "\(voice.name) kunne ikke læse op på den parrede PC.") { part in
            try await pc.agentPCVoiceClip(part, voice: voice)
        }
    }

    func playDownloaded(text: String, voice: DownloadedAgentVoice, agentID: UUID?, language: String = "da-DK",
                        rate: Double = 1, pan: Float = 0, quickStart: Bool = false, pausesMusic: Bool = true) {
        stop()
        guard AgentVoiceDownload.available(voice) else {
            notice = "Hent stemmepakken under Vælg og hør stemmer."
            return
        }
        let parts = PCSpeechPassages.pieces(text, maximumScalars: 180, firstMaximumScalars: quickStart ? 90 : nil)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        requestedRate = voice.cloneID == nil ? 1 : Float(min(1.8, max(0.6, rate.isFinite ? rate : 1)))
        start(parts: parts, agentID: agentID, pan: pan, pausesMusic: pausesMusic, failure: "Telefonen kunne ikke læse op med " + voice.name + ".") { part in
            try await AgentVoiceDownload.audio(part, voice: voice, language: language, rate: rate)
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
                             audio: @escaping @MainActor (Part) async throws -> Data) {
        startClips(parts: parts, agentID: agentID, pan: pan, pausesMusic: pausesMusic, failure: failure) { part in
            AgentSpeechClip(audio: try await audio(part))
        }
    }

    private func startClips<Part>(parts: [Part], agentID: UUID?, pan: Float = 0, pausesMusic: Bool = true, failure: String,
                                 audio: @escaping @MainActor (Part) async throws -> AgentSpeechClip) {
        guard !parts.isEmpty else { notice = "Der er ingen tekst at læse op."; return }
        self.pausesMusic = pausesMusic
        let current = run
        updatePan(pan)
        loading = true
        pending = Task {
            do {
                for part in parts {
                    try Task.checkCancellation()
                    let clip: AgentSpeechClip
                    do { clip = try await audio(part) }
                    catch {
                        if !Task.isCancelled, current == run { await waitForPassage() }
                        throw error
                    }
                    try Task.checkCancellation()
                    guard current == run else { return }
                    // Prepare only the next passage while the previous one plays.
                    await waitForPassage()
                    try Task.checkCancellation()
                    guard current == run else { return }
                    try playPassage(clip, agentID: agentID)
                }
                await waitForPassage()
                if current == run { stop() }
            } catch {
                guard !Task.isCancelled, current == run else { return }
                stop()
                if case APIError.http(_, let problem) = error, let message = problem?.message {
                    notice = message
                } else {
                    notice = failure
                }
            }
        }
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
            if pausesMusic { try session.setCategory(.playback, mode: .spokenAudio) }
            try session.setActive(true)
            sessionActive = true
        }
        audioPlayer.delegate = self
        audioPlayer.isMeteringEnabled = true
        audioPlayer.pan = requestedPan
        audioPlayer.enableRate = true; audioPlayer.rate = requestedRate
        player = audioPlayer
        guard audioPlayer.play() else { throw APIError.malformed }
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

    func stop() {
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
            if !MusicPlayer.shared.playing && !MusicPlayer.shared.loading {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let identity = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == identity else { return }
            guard flag else { self.stop(); self.notice = "Lyden kunne ikke afspilles færdig."; return }
            self.metering?.cancel()
            self.metering = nil
            self.player = nil
            if let owner = self.motionOwner { VillageSpeechMotion.shared.setSpeaking(false, owner: owner) }
            self.loading = self.endOfPassage == nil
            self.resumeAfterPassage()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(player, successfully: false)
    }
}
