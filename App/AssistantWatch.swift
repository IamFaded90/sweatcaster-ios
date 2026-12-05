import Foundation

struct AssistantWatch: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case website, song, parcel }
    let id: UUID
    let owner: UUID
    let kind: Kind
    let target: String
    let pcTarget: String?
    var enabled = true
    var signature: String?
    var parcel: AssistantParcelWatch.State?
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


/// First carrier adapter. Only explicit requests and exact tracking IDs are accepted.
enum AssistantParcelWatch {
    enum Status: Int, Codable, Equatable, Sendable {
        case announced, received, pickupReady, collected

        var label: String {
            switch self {
            case .announced: "PostNord har fået besked om pakken; fysisk modtagelse er ikke bekræftet."
            case .received: "PostNord har modtaget pakken. Den er ikke bekræftet klar til afhentning."
            case .pickupReady: "PostNord melder pakken klar til afhentning."
            case .collected: "PostNord melder pakken udleveret."
            }
        }
        var terminal: Bool { self == .pickupReady || self == .collected }
    }

    struct Observation: Codable, Equatable, Sendable {
        let status: Status
        let date: Date
    }

    struct State: Codable, Equatable, Sendable {
        let accountID: String
        var latest: Observation

        /// Merge only newer non-regressing evidence. A pickup alert is a one-way transition.
        mutating func merge(_ observation: Observation) -> Bool {
            guard observation.date > latest.date, observation.status.rawValue >= latest.status.rawValue else { return false }
            let notify = !latest.status.terminal && observation.status == .pickupReady
            latest = observation
            return notify
        }
    }

    struct Intent: Equatable {
        let trackingID: String?
        let follow: Bool

        static func parse(_ message: String) -> Self? {
            let text = message.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.range(of: #"\bpostnord\b"#, options: .regularExpression) != nil,
                  text.range(of: #"\b(ikke|aldrig|undlad|uden)\b"#, options: .regularExpression) == nil else { return nil }
            let command = #"^(?:(?:kan|vil) du (?:lige )?)?(hold øje med|følg|spor|sig til (?:mig )?når|giv (?:mig )?besked når|tjek|hvad er status på|hvor er)\b"#
            guard let head = text.range(of: command, options: .regularExpression) else { return nil }
            let follow = text[head].range(of: #"\b(hold øje|følg|sig til|giv)\b"#, options: .regularExpression) != nil
            let ids = Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init).compactMap(AssistantParcelWatch.trackingID))
            return Self(trackingID: ids.count == 1 ? ids.first : nil, follow: follow)
        }
    }

    static func trackingID(_ input: String) -> String? {
        let text = input.uppercased()
        let pattern = #"^(?:[A-Z]{2}[0-9]{9}[A-Z]{2}|[0-9]{12,24})$"#
        return text.range(of: pattern, options: .regularExpression) == nil ? nil : text
    }

    static func isCarrierSender(_ source: String) -> Bool {
        let value = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mailbox: String
        if let open = value.lastIndex(of: "<"), value.last == ">" {
            mailbox = String(value[value.index(after: open)..<value.index(before: value.endIndex)])
        } else { mailbox = value }
        return mailbox.range(of: #"^[a-z0-9.!_%+\-]+@(?:[a-z0-9-]+\.)*postnord\.(?:dk|com)$"#,
                             options: .regularExpression) != nil
    }

    static func observation(sender: String, subject: String, body: String, trackingID: String, date: Date) -> Observation? {
        guard isCarrierSender(sender), Self.trackingID(trackingID) == trackingID,
              !body.hasPrefix("Kort uddrag fra mailen:") else { return nil }
        let mentionedIDs = Set((subject + "\n" + body).split { !$0.isLetter && !$0.isNumber }
            .map(String.init).compactMap(Self.trackingID))
        guard mentionedIDs == Set([trackingID]) else { return nil }
        let clauses = (subject + "\n" + body).lowercased().split { "\n\r.!?".contains($0) }
        let words = clauses.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        func has(_ patterns: [String], in clauses: [String]) -> Bool {
            clauses.contains { line in patterns.contains { line.contains($0) } }
        }
        let definite = words.filter {
            $0.range(of: #"\b(ikke|endnu|snart|når|hvis|forventes|vil|kan blive)\b"#, options: .regularExpression) == nil
        }
        let status: Status
        if has(["din pakke er udleveret", "pakken er udleveret", "pakken er afhentet", "din pakke er afhentet"], in: definite) {
            status = .collected
        } else if has(["din pakke er klar til afhentning", "pakken er klar til afhentning", "din forsendelse er klar til afhentning"], in: definite) {
            status = .pickupReady
        } else if has(["vi har modtaget din pakke", "vi har modtaget pakken", "postnord har modtaget din pakke"], in: definite) {
            status = .received
        } else if has(["ikke modtaget", "har fået besked om", "har modtaget information om"], in: words) {
            status = .announced
        } else { return nil }
        return Observation(status: status, date: date)
    }
}
