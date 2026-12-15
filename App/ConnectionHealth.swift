import Foundation

/// Only check timestamps and successful chat use. No keys, account
/// identifiers, prompts or raw provider errors are stored in the ledger.
enum PhoneConnection: String, CaseIterable, Identifiable {
    case openAI = "OpenAI", anthropic = "Claude", grok = "Grok"
    case nvidia = "NVIDIA", openRouter = "OpenRouter", composio = "Composio"
    var id: Self { self }

    static func visibleSuffix(_ value: String) -> String? {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        return key.count > 8 ? String(key.suffix(4)) : ""
    }

    static func matchesPublicSearch(_ query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || "Offentlig websøgning internet uden PC søg på nettet web search".localizedStandardContains(term)
    }

    var purpose: String {
        switch self {
        case .openAI, .anthropic, .grok: "Cloudchat"
        case .nvidia: "Chat, billeder og sortering af offentlige kilder"
        case .openRouter: "Cloudchat med gratis modelvalg"
        case .composio: "Gmail, søgning og modeller"
        }
    }

    var proof: String {
        switch self {
        case .grok: "Svar modtaget"
        case .composio: "Tjenesteliste hentet"
        default: "Modelliste hentet"
        }
    }

    struct Evidence: Equatable, Codable {
        var checked: Date?
        var used: Date?
        var failed: Date?

        enum State: Equatable { case absent, stored, checked, retry, review }
        func state(configured: Bool, now: Date) -> State {
            guard configured else { return .absent }
            let success = [checked, used].compactMap { $0 }.max()
            if let failed, success.map({ $0 < failed }) ?? true { return .retry }
            guard let last = success, last <= now else { return .stored }
            return now.timeIntervalSince(last) >= 90 * 86_400 ? .review : .checked
        }
    }
}

/// A replacement or removal invalidates both ongoing diagnostics and older
/// operations. A late server response may never recreate credentials.
@MainActor final class ConnectionLedger {
    static let shared = ConnectionLedger()
    static let changed = Notification.Name("FadedAI.connectionEvidence")
    private let defaults: UserDefaults
    private var generations: [PhoneConnection: UUID] = [:]
    init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }
    private func key(_ service: PhoneConnection) -> String { "fadedai.check.v1." + service.rawValue }
    func evidence(_ service: PhoneConnection) -> PhoneConnection.Evidence {
        guard let data = defaults.data(forKey: key(service)),
              let value = try? JSONDecoder().decode(PhoneConnection.Evidence.self, from: data)
        else { return .init() }
        return value
    }
    func generation(_ service: PhoneConnection) -> UUID {
        if let value = generations[service] { return value }
        return begin(service)
    }
    @discardableResult func begin(_ service: PhoneConnection) -> UUID {
        let value = UUID()
        generations[service] = value
        return value
    }
    func validate(_ service: PhoneConnection, _ generation: UUID) throws {
        try Task.checkCancellation()
        guard generations[service] == generation else { throw CancellationError() }
    }
    // A check may finish after a successful chat, another check or a new key.
    // These tickets own no credentials and never replace the provider's own
    // save guard. Invalidate only the reading for the affected service.
    private var diagnostics: [PhoneConnection: UUID] = [:]
    func startCheck(_ service: PhoneConnection) -> UUID {
        let ticket = UUID()
        diagnostics[service] = ticket
        return ticket
    }
    @discardableResult func reportFailure(_ service: PhoneConnection, ticket: UUID) -> Bool {
        guard !Task.isCancelled, diagnostics[service] == ticket else { return false }
        record(.failed, for: service)
        return true
    }

    enum Event { case installed, checked, used, failed, forget }
    func record(_ event: Event, for service: PhoneConnection, now: Date = Date()) {
        diagnostics[service] = nil
        var item = evidence(service)
        switch event {
        case .installed: item = .init(checked: now)
        case .checked: item.checked = now; item.failed = nil
        case .used: item.used = now; item.failed = nil
        case .failed: item.failed = now
        case .forget: begin(service)
        }
        if event == .forget { defaults.removeObject(forKey: key(service)) }
        else if let data = try? JSONEncoder().encode(item) { defaults.set(data, forKey: key(service)) }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}
