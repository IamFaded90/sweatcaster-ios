import Foundation

extension LabBot {
    /// An expression may change, but controls and status labels always use the real action.
    func reaction(_ mood: LabHumanMood) -> LabHumanMood {
        switch mood {
        case .working, .answering, .waiting, .typing, .finished, .failed:
            guard let raw = reactions?[mood.rawValue], let mapped = LabHumanMood(rawValue: raw) else { return mood }
            switch mapped {
            case .listening, .speaking, .paused: return mood
            default: return mapped
            }
        case .idle, .paused, .speaking, .listening: return mood
        }
    }
}
