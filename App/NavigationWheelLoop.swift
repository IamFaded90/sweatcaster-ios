/// Repeated positions let the viewport return to an identical middle copy at rest.
/// The route ID remains unchanged, so scrolling never opens a destination by itself.
enum NavigationWheelLoop {
    /// Same stable route IDs as the wheel. Missing Code Bot tabs must never take
    /// the place of a visible tab. Home and the complete library always survive.
    static func fixedRoutes(available: [String], pinned: [String], home: String) -> [String] {
        var seen = Set([home, "more", "create"])
        let pins = Array(pinned.filter { available.contains($0) && seen.insert($0).inserted }.prefix(3))
        let regular = ["Notes", "Continue", "create"].filter { !pins.contains($0) }
        return [home] + Array(regular.prefix(3 - pins.count)) + pins + ["more"]
    }

    enum Layout: String, CaseIterable, Identifiable {
        case original = "Standard"
        case daily = "Hverdag"
        case focus = "Fokus"
        case creative = "Kreativ"
        case professional = "Arbejde"
        case gaming = "Gaming"
        case headquarters = "Hovedkvarter"
        var id: String { rawValue }
        var routes: [String] {
            switch self {
            case .original: return []
            case .daily: return ["Brain", "Notes", "Continue", "attention", "Music", "Entertainment"]
            case .focus: return ["Brain", "Notes", "attention", "Continue"]
            case .creative: return ["Brain", "images", "Gallery", "GamingClips", "Music", "Library"]
            case .professional: return ["Brain", "Notes", "Tasks", "pages", "Library", "attention"]
            case .gaming: return ["Brain", "Arcade", "GamingClips", "Music", "Village"]
            case .headquarters: return ["Brain", "attention", "Tasks", "Village", "pages", "phone-ai", "Library"]
            }
        }
        func visible(_ ids: [String], pinned: [String], home: String, selected: String, custom: [String]?) -> [String] {
            let available = Set(ids)
            var seen = Set<String>()
            let source = custom ?? (self == .original ? ids : routes + ["more"])
            var visible = source.filter { available.contains($0) && seen.insert($0).inserted }
            if available.contains(home), !visible.contains(home) { visible.insert(home, at: 0) }
            if available.contains(selected), !visible.contains(selected) { visible.append(selected) }
            let validPins = pinned.filter(available.contains)
            for pin in validPins where !visible.contains(pin) { visible.append(pin) }
            return NavigationWheelLoop.order(visible, pinned: validPins, after: home)
        }
    }
    // Home never belongs to the rotating slots. Normalise older saved orders
    // without changing their stored values or dropping inactive custom tabs.
    static func shortcuts(_ ids: [String], home: String, pinned: [String] = []) -> [String] {
        var seen = Set([home])
        let first = pinned.filter { ids.contains($0) && seen.insert($0).inserted }
        return first + ids.filter { seen.insert($0).inserted }
    }

    static func window(_ ids: [String], startingAt first: String?, count: Int) -> [String] {
        guard !ids.isEmpty, count > 0 else { return [] }
        let start = first.flatMap { ids.firstIndex(of: $0) } ?? 0
        return (0..<min(count, ids.count)).map { ids[(start + $0) % ids.count] }
    }

    static func swipeStep(horizontal: Double, vertical: Double) -> Int {
        guard abs(horizontal) >= 30, abs(horizontal) > abs(vertical) * 1.5 else { return 0 }
        return horizontal < 0 ? 1 : -1
    }

    struct Position: Hashable, Identifiable, Sendable {
        let cycle: Int
        let itemID: String
        var id: Self { self }
    }

    private static let middle = 2
    private static let copies = 5

    /// Insert the user's pins beside Hjem while preserving the other routes.
    static func order(_ ids: [String], pinned: [String], after anchor: String) -> [String] {
        let available = Set(ids)
        var used = Set<String>()
        let pins = pinned.filter { $0 != anchor && available.contains($0) && used.insert($0).inserted }
        var ordered = ids.filter { !used.contains($0) }
        let insertion = ordered.firstIndex(of: anchor).map { $0 + 1 } ?? 0
        ordered.insert(contentsOf: pins, at: insertion)
        return ordered
    }

    static func positions(in ids: [String]) -> [Position] {
        (0..<(ids.count > 1 ? copies : 1)).flatMap { cycle in
            ids.map { Position(cycle: cycle, itemID: $0) }
        }
    }

    static func center(_ id: String, in ids: [String]) -> Position? {
        guard ids.contains(id) else { return nil }
        return Position(cycle: ids.count > 1 ? middle : 0, itemID: id)
    }

    static func recentered(_ position: Position?, in ids: [String]) -> Position? {
        guard let position else { return nil }
        return center(position.itemID, in: ids)
    }

    static func nearest(_ id: String, to reference: Position?, in ids: [String]) -> Position? {
        let rows = positions(in: ids)
        guard let target = center(id, in: ids) else { return nil }
        guard let reference, let origin = rows.firstIndex(of: reference) else { return target }
        return rows.enumerated().filter { $0.element.itemID == id }
            .min { abs($0.offset - origin) < abs($1.offset - origin) }?.element
    }

    static func step(from position: Position?, by offset: Int, in ids: [String]) -> Position? {
        let rows = positions(in: ids)
        guard let first = ids.first, let fallback = center(first, in: ids) else { return nil }
        let origin = position.flatMap { rows.firstIndex(of: $0) } ?? rows.firstIndex(of: fallback)!
        let index = (origin + offset % rows.count + rows.count) % rows.count
        return rows[index]
    }
}
