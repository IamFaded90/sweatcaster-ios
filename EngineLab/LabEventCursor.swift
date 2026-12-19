import Foundation

struct LabEventCursor: Codable, Equatable {
    private(set) var consent = UUID()
    var started: Date
    var checked: Date
    var boundary = Set<String>()
    var pending = 0

    init(now: Date) { started = now; checked = now }

    mutating func complete(ids: Set<String>, nextBoundary: Set<String>, until: Date) {
        guard until >= checked else { return }
        pending += ids.subtracting(boundary).count
        boundary = nextBoundary
        checked = until
    }

    enum CodingKeys: String, CodingKey { case consent, started, checked, boundary, pending }
}
