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
        let priority = items.filter { $0.id == "pc" || $0.id.hasPrefix("song.") || $0.id.hasPrefix("composio.") }
        let others = items.filter { item in !priority.contains { $0.id == item.id } }
        let rows = (priority + others).map { "\($0.location): \(String($0.name.prefix(50))) = \($0.state.rawValue)" }
        return "Målt nu. RAM-råderum \(headroomMiB) MiB; lager \(freeDiskMiB.map(String.init) ?? "?") MiB. Ukendt er ikke klar. Genkontrollér RAM ved start. Bevar valgt placering.\n" + rows.joined(separator: "\n")
    }
}
