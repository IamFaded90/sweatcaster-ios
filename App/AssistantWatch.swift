import Foundation

struct AssistantWatch: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case website, song }
    let id: UUID
    let owner: UUID
    let kind: Kind
    let target: String
    let pcTarget: String?
    var enabled = true
    var signature: String?
    var checked: Date?
    var notice = "Afventer første kontrol"
    var nextCheck = Date.distantPast
    var due: Bool { enabled && nextCheck <= .now }
    /// First observation is a baseline, never a false change notification.
    mutating func observe(_ value: String, now: Date = .now) -> Bool {
        guard !value.isEmpty else { return false }
        let changed = signature.map { $0 != value } ?? false
        signature = value; checked = now; nextCheck = now.addingTimeInterval(900)
        notice = changed ? "Ændring fundet" : "Ingen ny ændring"
        return changed
    }
}
struct AssistantWatchEvent: Codable, Equatable, Identifiable {
    let id: UUID
    let watch: UUID
    let owner: UUID
    let created: Date
    let message: String
    var notified = false
    var read = false
}
enum AssistantWatchRequest {
    static func url(_ raw: String) -> URL? {
        guard raw.count <= 1500, let url = URL(string: raw), url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let rawHost = url.host?.lowercased(), !rawHost.hasSuffix("."),
              !raw.contains(where: { $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }),
              !rawHost.contains("%"), rawHost.contains("."), !rawHost.contains(":"),
              !rawHost.split(separator: ".").allSatisfy({ Int($0) != nil }),
              ![".local", ".internal", ".localhost", ".home.arpa"].contains(where: rawHost.hasSuffix),
              !raw.contains("\\"), !raw.contains(where: { $0.isWhitespace }) else { return nil }
        return url
    }
    static func from(_ original: String) -> String? {
        let text = original.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.range(of: #"^(?:(?:kan|vil) du (?:lige )?)?(?:hold øje med|overvåg|watch this)\s"#, options: .regularExpression) != nil else { return nil }
        let urls = original.split(whereSeparator: \.isWhitespace).map(String.init).filter { url($0) != nil }
        return urls.count == 1 ? urls[0] : nil
    }
    static func songRequested(_ original: String) -> Bool {
        let text = original.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return text.range(of: #"^(?:sig til|giv (?:mig )?besked|notify me)\b"#, options: .regularExpression) != nil
            && ["sang", "song", "remix"].contains(where: text.contains)
    }
}
