import Foundation

/// A clip contains six original frames per sheet (3 columns, 2 rows).
/// These names are also the allowlist for character folders selected in Files.
enum YNPose: String, CaseIterable, Sendable {
    case full, idle, waking, working, making = "making_something", milestone = "milestone_level_up"
    case waiting, paused, speaking, listening, failed
    case music = "playing_music", notes = "taking_notes", flip
    case curious = "idle-hero-pondering", confused = "musemoji-confused"
    case sleeping = "activity-sleeping", calling = "activity-call"
    case birthday = "event-birthday", newYear = "event-new-year", valentine = "event-valentines-day"

    var sheets: Int {
        switch self {
        case .idle, .waking, .working, .making, .milestone, .music, .notes: return 10
        case .flip, .waiting: return 8
        default: return 0
        }
    }

    var repeats: Bool {
        switch self {
        case .waking, .milestone, .flip, .waiting: return false
        default: return true
        }
    }

    static func forBot(_ mood: LabHumanMood, portrait: Bool, wake: Bool) -> Self {
        if wake { return .waking }
        switch mood {
        case .idle: return portrait ? .idle : .full
        case .typing: return .making
        case .working: return .working
        case .answering: return .notes
        case .finished: return .milestone
        case .paused: return .paused
        case .listening: return .listening
        case .waiting: return .waiting
        case .failed: return .failed
        case .speaking: return .speaking
        }
    }

    func bundledPose(standard: Bool) -> Self {
        switch self {
        case .notes: return standard ? .notes : .working
        case .listening: return standard ? .idle : .waiting
        case .speaking: return standard ? .calling : .idle
        case .waiting: return standard ? .curious : .waiting
        case .paused: return standard ? .sleeping : .idle
        case .failed: return standard ? .confused : .idle
        default: return self
        }
    }
}

enum MuseLook: String, CaseIterable, Sendable {
    case clown, devil, ghost, grim_reaper, jack_o_lantern, mummy, skeleton, werewolf, witch, zombie

    var title: String {
        switch self {
        case .clown: "Klovn"
        case .devil: "Djævel"
        case .ghost: "Spøgelse"
        case .grim_reaper: "Manden med leen"
        case .jack_o_lantern: "Græskar"
        case .mummy: "Mumie"
        case .skeleton: "Skelet"
        case .werewolf: "Varulv"
        case .witch: "Heks"
        case .zombie: "Zombie"
        }
    }

    var variant: String { "muse:" + rawValue }
    static func find(_ id: String) -> Self? {
        allCases.first { $0.variant == id }
    }
    static func matches(_ id: String) -> Bool { id == "standard" || find(id) != nil }
}

struct YNPlayback: Equatable, Sendable {
    let pose: YNPose
    let variant: String
    let portrait: Bool
    let moving: Bool
    let motion: Double
    let metered: Bool
    let thumbnail: Bool
    let revision: Int

    var framesPerSecond: Double { 8 + 6 * min(1, max(0, motion)) }
    var mayAnimate: Bool { moving && motion > 0 && pose != .paused }

    static func importedID(_ variant: String) -> UUID? {
        guard variant.hasPrefix("pack:") else { return nil }
        return UUID(uuidString: String(variant.dropFirst(5)))
    }

    var bundleName: String {
        MuseLook.matches(variant) ? "standard" : "youngYN"
    }
}
