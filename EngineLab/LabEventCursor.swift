import Foundation

struct LabEventCursor: Codable, Equatable {
    private(set) var consent = UUID()
    var started: Date
    var checked: Date
    var boundary = Set<String>()
    var pending = 0
    var paused: Bool?
    var model: String?

    mutating func configure(paused: Bool, model: String?, now: Date) {
        consent = UUID()
        self.paused = paused
        self.model = model
        checked = now
        pending = 0
    }

    init(now: Date, active: Bool = false) { started = now; checked = now; paused = !active }

    mutating func complete(ids: Set<String>, nextBoundary: Set<String>, until: Date) {
        guard until >= checked else { return }
        pending += ids.subtracting(boundary).count
        boundary = nextBoundary
        checked = until
    }

    enum CodingKeys: String, CodingKey { case consent, started, checked, boundary, pending, paused, model }
}
