import Foundation

/// A read-only projection of existing jobs. Opening the overview must never
/// submit work, change the route, or merge private conversations into it.
struct UnifiedTaskItem: Identifiable, Equatable, Sendable {
    enum Source: String, Sendable { case workspace, browser, song, audio, video }
    enum State: String, Sendable {
        case working, queued, waiting, completed, failed, stopped
        var title: String {
            switch self {
            case .working: "I gang"
            case .queued: "I kø"
            case .waiting: "Venter"
            case .completed: "Færdig"
            case .failed: "Mislykkedes"
            case .stopped: "Stoppet"
            }
        }
        var priority: Int { switch self { case .working: 0; case .queued, .waiting: 1; case .failed: 2; case .completed, .stopped: 3 } }
        static func song(_ value: String, hasStatus: Bool) -> Self {
            switch value {
            case "completed": return .completed
            case "failed": return .failed
            case "cancelled", "canceled", "stopped": return .stopped
            case "queued": return hasStatus ? .queued : .waiting
            case "preparing", "submitting", "separating", "rendering", "saving", "mixing", "running":
                return hasStatus ? .working : .waiting
            default: return .waiting
            }
        }
    }

    enum Scope: String, CaseIterable {
        case all = "Alle", active = "Aktive", completed = "Færdige", failed = "Fejl", stopped = "Stoppet"
        func includes(_ item: UnifiedTaskItem) -> Bool {
            switch self {
            case .all: true
            case .active: item.state == .working || item.state == .queued || item.state == .waiting
            case .completed: item.state == .completed
            case .failed: item.state == .failed
            case .stopped: item.state == .stopped
            }
        }
    }
    let id: String
    let source: Source
    let key: UUID?
    let owner: UUID?
    let title: String
    let detail: String
    let phone: Bool
    let state: State
    let created: Date
    static func merged(_ items: [Self], owner: UUID? = nil) -> [Self] {
        var unique: [String: Self] = [:]
        for item in items where owner == nil || item.owner == owner {
            if let previous = unique[item.id] {
                // The studio's completed receipt supersedes an older chat poll.
                if previous.state == .completed { continue }
                if item.state != .completed && previous.created > item.created { continue }
            }
            unique[item.id] = item
        }
        return unique.values.sorted {
            if $0.state.priority != $1.state.priority { return $0.state.priority < $1.state.priority }
            if $0.created != $1.created { return $0.created > $1.created }
            return $0.id < $1.id
        }
    }
}

struct AssistantJobRecord: Codable, Equatable, Identifiable {
    enum State: String, Codable { case queued, running, waiting, completed, failed, stopped }
    let id: UUID
    let owner: UUID
    let prompt: String
    let phone: Bool
    let pcTarget: String?
    let autoplay: Bool
    let created: Date
    var state: State = .queued
    var message = "Klargør opgaven…"
    var title = "Sang fra chatten"
    var trackID: String?
    // Optional for existing journals. A chat may only display its own bound job.
    var threadID: UUID?
    var video: Bool?
    var videoName: String?
    var removed: Bool?
    var pcRemoved: Bool?
    var isVideo: Bool { video == true }
    func belongs(to bot: UUID, thread: UUID) -> Bool { owner == bot && threadID == thread }
    func matches(_ text: String, owner bot: UUID, thread: UUID?, phone local: Bool, target: String?, video clip: Bool) -> Bool {
        owner == bot && threadID == thread && prompt == text && phone == local && isVideo == clip &&
        (local || (target != nil && pcTarget == target)) && (active || state == .waiting)
    }
    var checkedVideoName: String? {
        guard isVideo, removed != true, let name = videoName,
              name.count == 40, name.hasSuffix(".mp4"), UUID(uuidString: String(name.dropLast(4))) != nil else { return nil }
        return name
    }
    var active: Bool { state == .queued || state == .running }
    var receipt: String { "\(title): \(message) · Job \(id.uuidString). " + (state == .completed ? "Resultatet er gemt." : "Ikke et færdigt resultat.") }
    mutating func recoverAfterLaunch() {
        guard active else { return }
        state = phone ? .stopped : .waiting
        message = phone ? "Telefonopgaven blev afbrudt. Ingen ny generering er startet." : "Hent status på det eksisterende PC-job. Start ikke et nyt."
    }
}

enum ChatMediaKind: String, CaseIterable, Codable, Sendable {
    case picture = "Billede", video = "Video", song = "Sang"
    static func detect(_ input: String) -> Self? {
        let s = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let request = s.replacingOccurrences(of: AssistantSongRequest.noPlayback, with: "", options: .regularExpression)
        guard request.range(of: #"\b(ikke|aldrig|don’t|don't|never)\b"#, options: .regularExpression) == nil else { return nil }
        if s.range(of:#"^(?:(?:kan|vil) du )?(?:tegn|tegne|draw) (?!ikke |mig ikke )"#,options:.regularExpression) != nil { return .picture }
        let prefix = #"^(?:(?:kan|vil|kunne) du\s+)?(?:(?:venligst|lige)\s+)?(?:lav[e]?|skab[e]?|generer[e]?|generér|tegn[e]?|komponer[e]?|komponér|create|generate|make|draw)\s+(?:mig\s+)?(?:(?:en|et|den|det|a|an)\s+)?(?:(?:kort|lille|flot|house|pop|rock|realistisk|ny|nyt|dansk|short|new|animated|animeret|sjov|sjovt|glad|festlig|sød|rolig|hyggelig|personlig|instrumental)\s+){0,4}"#
        guard let r = s.range(of:prefix,options:.regularExpression) else { return nil }
        let word = s[r.upperBound...].prefix(while: { $0.isLetter })
        switch word {
        case "billede","billeder","foto","illustration","tegning","image","picture","photo": return .picture
        case "video","videoklip","film","clip": return .video
        case "sang","julesang","børnesang","fødselsdagssang","vuggevise","popsang","festsang","musik","nummer","song","music","rap","remix": return .song
        default: return nil
        }
    }
}

enum AssistantSongRequest {
    static let noPlayback = #"\b(?:(?:afspil|spil)\s+(?:(?:den|det|sangen|nummeret)\s+)?ikke|ikke\s+(?:afspil|spil))\b"#
    static func accepts(_ text: String) -> Bool { ChatMediaKind.detect(text) == .song }
    static func autoplay(_ text: String) -> Bool {
        let value = text.lowercased()
        guard value.range(of: noPlayback, options: .regularExpression) == nil else { return false }
        return value.range(of: #"\b(?:afspil|spil den|play it)\b"#, options: .regularExpression) != nil
    }
}
