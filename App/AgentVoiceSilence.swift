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

/// Runde C (03A): flet en ny deltekst ind i kladden uden at overskrive
/// brugerens egne rettelser. Deltekster fra talegenkendelse er kumulative:
/// `lastPartial` er den deltekst, der sidst blev skrevet i kladden, og
/// `newPartial` er den nyeste. Er kladden uændret siden sidst, erstattes
/// delteksten. Er kladden rettet i hånden, lægges kun de nye ord oven i den
/// rettede tekst, så rettelsen altid bevares.
enum AgentDictationMerge {
    /// S22(1) (selvgennemgang): selve sammenfletningen bor ét sted —
    /// `ChatWhisperInput.appending` — så dikteringsstierne ikke kan drive
    /// fra hinanden. Denne type beholder kun flette-/fortryd-logikken.
    static func appending(_ transcript: String, to draft: String) -> String {
        ChatWhisperInput.appending(transcript, to: draft)
    }

    static func merged(base: String, lastPartial: String, newPartial: String, currentDraft: String) -> String {
        let applied = appending(lastPartial, to: base)
        if currentDraft == applied {
            return appending(newPartial, to: base)
        }
        // Kladden er rettet i hånden under dikteringen. Behold rettelsen og
        // tilføj kun det, der er kommet til siden sidste deltekst.
        let delta: String
        if !lastPartial.isEmpty, newPartial.hasPrefix(lastPartial) {
            delta = String(newPartial.dropFirst(lastPartial.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            delta = newPartial
        }
        guard !delta.isEmpty else { return currentDraft }
        return appending(delta, to: currentDraft)
    }
}

/// Runde C (03E): fortryd kun den seneste diktering. Tekst, brugeren selv har
/// skrevet før eller efter dikteringen, røres ikke: fjernes den dikterede
/// tekst ikke rent, lades kladden stå uændret i stedet for at gætte.
struct AgentDictationUndo: Equatable {
    let base: String
    let dictated: String

    func canUndo(in draft: String) -> Bool {
        !dictated.isEmpty && draft.contains(dictated)
    }

    func applied(to draft: String) -> String {
        guard canUndo(in: draft) else { return draft }
        if draft == AgentDictationMerge.appending(dictated, to: base) { return base }
        // S11 (selvgennemgang): dikteringen blev lagt SIDST i teksten, så
        // der søges bagfra — brugerens egen identiske sætning tidligere i
        // kladden må aldrig slettes i stedet.
        guard let range = draft.range(of: dictated, options: .backwards) else { return draft }
        var result = draft
        let cut = range.lowerBound
        result.removeSubrange(range)
        // Ryd kun mellemrum på selve snitstedet (højst ét): et dobbelt
        // mellemrum, hvor de to tekstdele mødes, eller det adskillende
        // mellemrum, der blev stående først/sidst. Aldrig globalt — resten
        // af kladden er brugerens egen tekst og røres ikke.
        if cut != result.startIndex, cut != result.endIndex {
            let before = result.index(before: cut)
            if result[before] == " ", result[cut] == " " { result.remove(at: cut) }
        } else if cut == result.endIndex, cut != result.startIndex {
            let before = result.index(before: cut)
            if result[before] == " " { result.remove(at: before) }
        } else if cut == result.startIndex, result.first == " " {
            result.remove(at: result.startIndex)
        }
        return result
    }
}

/// Runde C (03F): find teksten fra den sætning, der blev læst op, da
/// oplæsningen blev afbrudt (fx af et opkald), så oplæsningen kan fortsætte
/// fra sidste sætning i stedet for forfra.
enum AgentSpeechResume {
    static func remainingText(in text: String, spokenThrough: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let characters = Array(trimmed)
        let limit = min(max(0, spokenThrough), characters.count)
        if limit >= characters.count { return "" }
        // Start ved begyndelsen af den sætning, markøren står i.
        var start = 0
        var index = 0
        while index < limit {
            let character = characters[index]
            if ".!?…".contains(character) || character == "\n" {
                var next = index + 1
                while next < characters.count, characters[next].isWhitespace { next += 1 }
                if next <= limit { start = next }
            }
            index += 1
        }
        return String(characters[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
