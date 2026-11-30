import Foundation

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
