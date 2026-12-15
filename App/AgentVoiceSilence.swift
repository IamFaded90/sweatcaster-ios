import Foundation

/// Local sound-level gate for Whisper. It estimates the background only while
/// quiet. This is intentionally separate from language-dependent dictation.
struct AgentVoiceSilence {
    let pause: TimeInterval
    private var quietLevel: Float?
    private var speechSamples = 0
    private var lastSpeech: TimeInterval?
    private var lastEvent: TimeInterval?
    private(set) var heardSpeech = false
    private let requiredSamples: Int

    init(pause: TimeInterval, duringPlayback: Bool = false) {
        self.pause = pause.isFinite ? min(4, max(1.4, pause)) : 2.5
        requiredSamples = duringPlayback ? 4 : 3
    }

    mutating func ended(at time: TimeInterval, level: Float) -> Bool {
        guard time.isFinite, level.isFinite, level <= 0 else { return false }
        if let lastEvent, time < lastEvent {
            self = Self(pause: pause, duringPlayback: requiredSamples == 4)
        }
        let gap = time - (lastEvent ?? time)
        lastEvent = time
        if gap > 0.45 { speechSamples = 0 }
        let normalThreshold = min(-34, max(-48, (quietLevel ?? -51) + 9))
        let threshold = requiredSamples == 4 && !heardSpeech ? max(-36, normalThreshold) : normalThreshold
        if level >= threshold {
            speechSamples = min(requiredSamples, speechSamples + 1)
            if speechSamples >= requiredSamples { heardSpeech = true }
            if heardSpeech { lastSpeech = time }
            return false
        }
        if level > -95 {
            let previous = quietLevel ?? level
            quietLevel = previous * 0.9 + level * 0.1
        }
        speechSamples = 0
        return heardSpeech && lastSpeech.map { time - $0 >= pause } == true
    }

    /// Extra time for partial dictation ending mid-thought, never less than
    /// the user's selected pause. Never interpret dictated words as actions.
    func delay(after transcript: String) -> TimeInterval {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let unfinished = text.hasSuffix(",") || text.hasSuffix("…") || text.hasSuffix("...")
            || ["og", "men", "fordi", "eller", "øh", "and", "but", "because", "or", "um"]
                .contains(String(text.split(whereSeparator: \.isWhitespace).last ?? ""))
        return unfinished ? min(4, pause + 0.8) : pause
    }
}
