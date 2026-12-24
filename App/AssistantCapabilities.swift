import Foundation

/// A dated observation, never permission to upload, install or silently switch provider.
struct AssistantCapabilities: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case ready, missing, busy, unknown, lowMemory }
    struct Item: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let location: String
        let state: State
        let detail: String
    }
    let measuredAt: Date
    let headroomMiB: UInt64
    let freeDiskMiB: Int64?
    var items: [Item]
    func usable(_ id: String, now: Date = .now) -> Bool {
        now >= measuredAt && now.timeIntervalSince(measuredAt) < 60 && items.contains { $0.id == id && $0.state == .ready }
    }
    static func modelState(installed: Bool, requiredMiB: UInt64?, headroomMiB: UInt64, busy: Bool) -> State {
        guard installed else { return .missing }
        if busy { return .busy }
        if let requiredMiB, requiredMiB > headroomMiB { return .lowMemory }
        return .ready
    }
    var receipt: String {
        let priority = items.filter { $0.id == "pc" || $0.id.hasPrefix("song.") || $0.id == "video.phone" || $0.id.hasPrefix("composio.") }
        let others = items.filter { item in !priority.contains { $0.id == item.id } }
        let rows = (priority + others).map { "\($0.location): \(String($0.name.prefix(50))) = \($0.state.rawValue)" }
        return "Målt nu. RAM-råderum \(headroomMiB) MiB; lager \(freeDiskMiB.map(String.init) ?? "?") MiB. Ukendt er ikke klar. Genkontrollér RAM ved start. Bevar valgt placering.\n" + rows.joined(separator: "\n")
    }
}

// Derived from the existing inventories. No model files or preferences are owned here.
enum FadedModelRegistry {
    enum Use: String, CaseIterable, Sendable {
        case chat = "Chat", voice = "Oplæsning", dictation = "Diktering"
        case image = "Billeder", video = "Video", song = "Lav sange"
        case library = "Gemte sange", storage = "Import og system"

        var destination: String {
            switch self {
            case .chat: "Chat → iPhone"
            case .voice: "Stemmestudie → Oplæsning"
            case .dictation: "Chat → Diktering"
            case .image: "Studie → Billeder"
            case .video: "Videostudie"
            case .song: "Sangstudie"
            case .library: "Musikbibliotek"
            case .storage: "Modelindstillinger"
            }
        }
    }

    static func use(for group: String) -> Use? {
        switch group {
        case "tekstmodeller", "gguf", "moe": .chat
        case "stemmer-da", "stemmer-en": .voice
        case "tale-til-tekst": .dictation
        case "billeder": .image
        case "video": .video
        case "sang": .song
        case "musik": .library
        case "import-system": .storage
        default: nil
        }
    }

    // Only deduplicate inside one source and one purpose. A PC can reuse an iPhone ID.
    static func unique<T: Identifiable>(_ entries: [T]) -> [T] where T.ID == String {
        var seen = Set<String>()
        return entries.filter { !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            seen.insert($0.id).inserted }
    }

    static func preferredAvailable<T>(_ preferred: T, alternatives: [T], ready: (T) -> Bool) -> T? {
        if ready(preferred) { return preferred }
        return alternatives.first(where: ready)
    }

    static func supportsPCText(available: Bool, capabilities: [String], requiresImage: Bool) -> Bool {
        available && capabilities.contains("chat") && !requiresImage
    }
}
