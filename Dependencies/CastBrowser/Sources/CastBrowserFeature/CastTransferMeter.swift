import Foundation

/// Counts distinct portions sent to the TV, never time spent on a lock screen.
/// Segment addresses stay in memory and are discarded with the current film.
struct CastTransferMeter {
    struct Window: Equatable, Sendable {
        let start: Double
        let end: Double
    }
    enum Event: Sendable {
        case playlist([URL: Window])
        case delivered(URL, bytes: Range<Int64>?, total: Int64?)
    }

    // A background interval is not proof of a screen lock or of playback on the receiver.
    private var backgroundStart: ContinuousClock.Instant?
    private var lastNewData: ContinuousClock.Instant?

    mutating func beginBackground(at now: ContinuousClock.Instant = .now) {
        guard backgroundStart == nil else { return }
        backgroundStart = now
        lastNewData = nil
    }

    mutating func finishBackground() -> String? {
        guard let start = backgroundStart else { return nil }
        defer {
            backgroundStart = nil
            lastNewData = nil
        }
        guard let lastNewData else { return "Ingen nye videodata registreret i sidste baggrundsperiode." }
        let seconds = max(0, start.duration(to: lastNewData).components.seconds)
        let elapsed = seconds < 60 ? "\(seconds) sek." : "\(seconds / 60) min. \(seconds % 60) sek."
        return "Sidste nye videodata registreret efter \(elapsed) i baggrunden."
    }

    private let source: URL
    private var segments = [URL: Window]()
    private var units = IndexSet()
    private(set) var hasTransfer = false
    var fraction: Double { Double(units.count) / 10_000 }
    init(source: URL) { self.source = source }

    /// Ignore live playlists, master lists, encryption keys and unbounded manifests.
    static func windows(_ text: String, base: URL) -> [URL: Window] {
        guard text.utf8.count <= 4_194_304, text.contains("#EXT-X-ENDLIST"),
              !text.contains("#EXT-X-BYTERANGE"), !text.contains("#EXT-X-I-FRAMES-ONLY") else { return [:] }
        var lengths: [(URL, Double)] = []
        var duration: Double?
        var total = 0.0
        for line in text.split(whereSeparator: \.isNewline) {
            let item = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if item == "#EXT-X-ENDLIST" { break }
            if item.hasPrefix("#EXTINF:") {
                duration = Double(item.dropFirst(8).prefix(while: { $0 != "," }))
            } else if !item.isEmpty, !item.hasPrefix("#") {
                guard let length = duration, length.isFinite, length > 0, lengths.count < 32_768,
                      let url = URL(string: item, relativeTo: base)?.absoluteURL,
                      ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return [:] }
                lengths.append((url, length))
                duration = nil
                total += length
            }
        }
        guard total > 0, total.isFinite, total <= 86_400 else { return [:] }
        var result: [URL: Window] = [:]
        var elapsed = 0.0
        for (url, seconds) in lengths {
            guard result[url] == nil else { return [:] }
            result[url] = Window(start: elapsed / total, end: (elapsed + seconds) / total)
            elapsed += seconds
        }
        return result
    }

    /// Parse only an actual, finite HTTP representation. A probe of the tail isn't the whole film.
    static func fileRange(status: Int, range: String?, length: Int64) -> (offset: Int64, total: Int64)? {
        guard length > 0 else { return nil }
        if status == 200, range == nil { return (0, length) }
        guard status == 206, let range, range.lowercased().hasPrefix("bytes ") else { return nil }
        let fields = range.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 2, let total = Int64(fields[1]), total > 0 else { return nil }
        let limits = fields[0].split(separator: "-", omittingEmptySubsequences: false)
        guard limits.count == 2, let first = Int64(limits[0]), let last = Int64(limits[1]),
              first >= 0, last >= first, last < total, last - first == length - 1 else { return nil }
        return (first, total)
    }

    @discardableResult
    mutating func receive(_ event: Event, at now: ContinuousClock.Instant = .now) -> Bool {
        switch event {
        case .playlist(let map):
            if segments.count + map.count <= 65_536 { segments.merge(map) { old, _ in old } }
            return false
        case let .delivered(url, bytes, total):
            let window: Window
            if let bytes, let total, total > 0, !bytes.isEmpty, bytes.lowerBound >= 0, bytes.upperBound <= total {
                let base: Window
                if let segment = segments[url] { base = segment }
                else if url == source { base = Window(start: 0, end: 1) }
                else { return false }
                let span = base.end - base.start
                window = Window(start: base.start + span * Double(bytes.lowerBound) / Double(total),
                                end: base.start + span * Double(bytes.upperBound) / Double(total))
            } else if bytes == nil, total == nil, let segment = segments[url] { window = segment }
            else { return false }
            guard window.start >= 0, window.end <= 1.000001, window.start < window.end else { return false }
            hasTransfer = true
            let count = units.count
            let lower = Int(window.start * 10_000)
            let upper = min(10_000, Int(window.end * 10_000))
            if upper > lower { units.insert(integersIn: lower..<upper) }
            guard units.count > count else { return false }
            if backgroundStart != nil { lastNewData = now }
            return true
        }
    }
}
