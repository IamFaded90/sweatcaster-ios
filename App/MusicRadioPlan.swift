import Foundation

/// Small, validated outputs keep local models from inventing playable tracks or URLs.
struct MusicRadioPlan: Codable, Equatable {
    var query: String
    var focus: [String] = []
    var avoid: [String] = []

    static func decode(_ text: String) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: json(text))
        let query = value.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 180, !query.contains("://") else { throw Invalid.output }
        return .init(query: query, focus: clean(value.focus), avoid: clean(value.avoid))
    }
    private static func clean(_ values: [String]) -> [String] {
        Array(values.prefix(6)).map { String($0.prefix(40)).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    enum Invalid: Error { case output }
    static func json(_ text: String) throws -> Data {
        guard text.utf8.count <= 12_000, let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start <= end else { throw Invalid.output }
        return Data(text[start...end].utf8)
    }
    static func reordered(_ text: String, candidates: [MusicTrack]) throws -> [MusicTrack] {
        struct Selection: Decodable { let order: [Int] }
        let selection = try JSONDecoder().decode(Selection.self, from: json(text))
        guard !selection.order.isEmpty, selection.order.count <= 36,
              Set(selection.order).count == selection.order.count,
              selection.order.allSatisfy({ candidates.indices.contains($0) }) else { throw Invalid.output }
        let selected = Set(selection.order)
        return selection.order.map { candidates[$0] } + candidates.indices.filter { !selected.contains($0) }.map { candidates[$0] }
    }

    func candidates(_ input: [MusicTrack], favorites: Set<String>, skips: [String: Int]) -> [MusicTrack] {
        var seen = Set<String>()
        let ranked = input.enumerated().filter { _, track in
            guard seen.insert(track.id).inserted, !track.title.isEmpty, track.duration.isFinite,
                  track.duration >= 0, track.duration <= 15 * 60 else { return false }
            let metadata = (track.title + " " + track.artist).lowercased()
            return !avoid.contains { metadata.contains($0.lowercased()) }
        }
        func score(_ track: MusicTrack) -> Int {
            let metadata = (track.title + " " + track.artist).lowercased()
            return focus.filter { metadata.contains($0.lowercased()) }.count * 5
                + (favorites.contains(track.id) ? 2 : 0) - (skips[track.id] ?? 0) * 4
        }
        return Array(ranked.sorted { lhs, rhs in
            let a = score(lhs.element), b = score(rhs.element)
            return a == b ? lhs.offset < rhs.offset : a > b
        }.prefix(36).map(\.element))
    }
    /// Blend without duplicates; if one pool is short, use the other rather than pad with fiction.
    static func blend(_ ordered: [MusicTrack], favorites: Set<String>, familiar: Double, limit: Int = 12) -> [MusicTrack] {
        let count = min(max(0, limit), ordered.count)
        let fraction = familiar.isFinite ? min(1, max(0, familiar)) : 0.5
        let known = ordered.filter { favorites.contains($0.id) }
        let fresh = ordered.filter { !favorites.contains($0.id) }
        let knownCount = min(known.count, max(count - fresh.count, Int((Double(count) * fraction).rounded())))
        let ids = Set((Array(known.prefix(knownCount)) + Array(fresh.prefix(count - knownCount))).map(\.id))
        var seen = Set<String>()
        return ordered.filter { ids.contains($0.id) && seen.insert($0.id).inserted }
    }
    static func replacingUpcoming(queue: [MusicTrack], index: Int, with tracks: [MusicTrack]) -> [MusicTrack] {
        guard queue.indices.contains(index) else { return queue }
        let history = Array(queue.prefix(index + 1))
        var seen = Set(history.map(\.id))
        return history + tracks.filter { seen.insert($0.id).inserted }
    }
}

struct MusicRadioDraft: Codable {
    var prompt = "Glad house, start roligt og byg mere energi på"
    var offline = false
    var familiar = 0.5
    var seed: MusicTrack?
    var modelID = "auto"
    var plan: MusicRadioPlan?
    var tracks: [MusicTrack] = []
    var revision = ""
}

@MainActor enum MusicRadioDiscovery {
    struct Result { let tracks: [MusicTrack]; let notices: [String] }
    /// Offline is a hard boundary: no search or radio closure may run in this branch.
    static func collect(draft: MusicRadioDraft, query: String, stored: [MusicTrack],
                        isDownloaded: (MusicTrack) -> Bool,
                        search: (String) async throws -> [MusicTrack],
                        radio: (String) async throws -> [MusicTrack]) async throws -> Result {
        var seen = Set<String>()
        let all = (draft.seed.map { [$0] } ?? []) + stored
        let unique = all.filter { seen.insert($0.id).inserted }
        if draft.offline { return Result(tracks: unique.filter(isDownloaded), notices: []) }
        var pool = Array(unique.prefix(16)), notices: [String] = []
        do { pool += Array(try await search(query).prefix(24)) }
        catch {
            try Task.checkCancellation()
            // A failed lookup must not produce an apparently offline queue of unavailable streams.
            return Result(tracks: unique.filter(isDownloaded), notices: ["Musiksøgningen svarede ikke. Kun sange, der er hentet på telefonen, bruges nu."])
        }
        if let seed = draft.seed, MusicRadioCatalog.validID(seed.id) {
            do { pool += Array(try await radio(seed.id).prefix(18)) }
            catch { try Task.checkCancellation(); notices.append("Radio fra referencesangen er ikke tilgængelig lige nu.") }
        }
        try Task.checkCancellation()
        return Result(tracks: pool, notices: notices)
    }
}
