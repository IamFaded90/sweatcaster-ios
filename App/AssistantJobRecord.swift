import Foundation

/// A read-only projection of existing jobs. Opening the overview must never
/// submit work, change the route, or merge private conversations into it.
struct UnifiedTaskItem: Identifiable, Equatable, Sendable {
    enum Source: String, Sendable { case workspace, browser, song, audio }
    enum State: String, Sendable {
        case working, waiting, completed, failed, stopped
        var title: String {
            switch self {
            case .working: "I gang"
            case .waiting: "Venter på dig eller forbindelse"
            case .completed: "Færdig"
            case .failed: "Kræver et nyt forsøg"
            case .stopped: "Stoppet"
            }
        }
        var priority: Int { switch self { case .working: 0; case .waiting: 1; case .failed: 2; case .completed, .stopped: 3 } }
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
    var active: Bool { state == .queued || state == .running }
    var receipt: String { "\(title): \(message) · Job \(id.uuidString). " + (state == .completed ? "Resultatet er gemt." : "Ikke et færdigt resultat.") }
    mutating func recoverAfterLaunch() {
        guard active else { return }
        state = phone ? .stopped : .waiting
        message = phone ? "Telefonopgaven blev afbrudt. Ingen ny generering er startet." : "Hent status på det eksisterende PC-job. Start ikke et nyt."
    }
}

enum AssistantSongRequest {
    static func accepts(_ text: String) -> Bool {
        let value = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        // Questions about how/possibility never authorize generation.
        return value.range(of: #"^(?:(?:kan|vil) du (?:lige )?)?(?:lav|skab|generér|generer|create|make)\b"#, options: .regularExpression) != nil
            && ["sang", "song", "remix", "nummer", "musik"].contains(where: value.contains)
    }
    static func autoplay(_ text: String) -> Bool {
        let value = text.lowercased()
        guard !["ikke afspil", "afspil ikke", "ikke spil", "spil ikke"].contains(where: value.contains) else { return false }
        return ["afspil", "spil den", "play it"].contains(where: value.contains)
    }
}
