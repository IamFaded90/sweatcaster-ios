import Foundation

/// Rhubarb's phonetic output, timed against the audio player's actual playhead.
struct SpeechLipCue: Codable, Equatable {
    let start: Double
    let end: Double
    let value: String

    var openness: Double {
        switch value {
        case "B": 0.2
        case "C", "E", "H": 0.65
        case "D": 1
        case "F": 0.25
        case "G": 0.1
        default: 0
        }
    }

    static func validated(_ cues: [SpeechLipCue]) -> [SpeechLipCue] {
        guard cues.count <= 3_000 else { return [] }
        var previous = 0.0
        for cue in cues {
            guard cue.start.isFinite, cue.end.isFinite, cue.start >= previous, cue.end > cue.start, cue.end <= 90,
                  ["A", "B", "C", "D", "E", "F", "G", "H", "X"].contains(cue.value) else { return [] }
            previous = cue.end
        }
        return cues
    }

    static func openness(in cues: [SpeechLipCue], at time: Double) -> Double {
        guard time.isFinite else { return 0 }
        return cues.first(where: { $0.start <= time && time < $0.end })?.openness ?? 0
    }
}

struct AgentSpeechClip {
    let audio: Data
    var cues: [SpeechLipCue] = []
}
