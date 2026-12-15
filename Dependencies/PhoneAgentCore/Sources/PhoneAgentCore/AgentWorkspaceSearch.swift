import Foundation

/// Filename fallback only. Matching and word bonuses adapted from
/// Kilde/SwiftKilde/Sources/AgentKerne/LokalSoegning.swift.
/// Returning indices keeps identically named files distinct without storing any file data.
public enum AgentWorkspaceSearch {
    public static func fallback(query: String, names: [String], limit: Int = 15) -> [Int] {
        let needle = Array(query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf16)
        guard (3...64).contains(needle.count), limit > 0 else { return [] }
        let needed = needle.reduce(UInt32.zero) { $0 | bit($1) }
        var results: [(index: Int, score: Int)] = []
        for (index, name) in names.enumerated() {
            let candidate = Array(name.lowercased().utf16)
            guard candidate.count >= needle.count,
                  candidate.reduce(UInt32.zero, { $0 | bit($1) }) & needed == needed,
                  let hit = find(needle, i: candidate, fra: 0) else { continue }
            let original = Array(name.utf16)
            let score = hit.point + bonus(original.count == candidate.count ? original : candidate, hit.positioner)
            results.append((index, score))
        }
        results.sort { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }
        return results.prefix(min(limit, 15)).map(\.index)
    }

    /// Sætter en bit for hvert lille bogstav fra a til z, så umulige træffere kan sorteres fra.
    private static func bit(_ tegn: UInt16) -> UInt32 {
        guard (97...122).contains(tegn) else { return 0 }
        return UInt32(1) << (tegn - 97)
    }

    /// Finder tegnene i rækkefølge. Sammenhængende tegn giver ekstra point.
    private static func find(_ tegn: [UInt16], i sti: [UInt16], fra start: Int)
        -> (positioner: [Int], point: Int, harHul: Bool)? {
        var positioner: [Int] = []
        var point = 0
        var harHul = false
        var fra = start
        for bogstav in tegn {
            guard let indeks = sti[fra...].firstIndex(of: bogstav) else { return nil }
            if !positioner.isEmpty {
                let hul = indeks - fra
                point += hul == 0 ? 4 : -(3 + hul)
                if hul > 0 { harHul = true }
            }
            positioner.append(indeks)
            fra = indeks + 1
        }
        return (positioner, point, harHul)
    }

    /// Belønner begyndelsen af navne, ord og overgangen fra lille til stort bogstav.
    private static func bonus(_ sti: [UInt16], _ positioner: [Int]) -> Int {
        var point = 0
        for i in positioner {
            if i == 0 {
                point += 8
            } else if i <= sti.count {
                let forrige = sti[i - 1]
                switch forrige {
                case 47, 92, 45, 95, 46, 32:
                    point += 8
                case 97...122 where i < sti.count && (65...90).contains(sti[i]):
                    point += 6
                default:
                    break
                }
            }
        }
        return point
    }
}
