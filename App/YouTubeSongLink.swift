import Foundation

/// Accept a single YouTube video, never a playlist, search page, arbitrary host or executable URL.
struct YouTubeSongLink: Equatable, Sendable {
    let videoID: String
    var url: URL { URL(string: "https://www.youtube.com/watch?v=" + videoID)! }
    init(_ text: String) throws {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.count <= 2_048, let parts = URLComponents(string: raw),
              ["https", "http"].contains(parts.scheme?.lowercased() ?? ""), parts.user == nil,
              parts.password == nil, parts.port == nil, let host = parts.host?.lowercased() else { throw Failure.invalid }
        let path = parts.path.split(separator: "/").map(String.init)
        let id: String?
        if ["youtu.be", "www.youtu.be"].contains(host), path.count == 1 { id = path[0] }
        else if ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"].contains(host) {
            if parts.path == "/watch" {
                let values = (parts.queryItems ?? []).filter { $0.name == "v" }
                id = values.count == 1 ? values[0].value : nil
            } else if path.count == 2, ["shorts", "embed", "live"].contains(path[0]) { id = path[1] }
            else { id = nil }
        } else { id = nil }
        guard let id, id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil else { throw Failure.invalid }
        videoID = id
    }
    enum Failure: LocalizedError {
        case invalid, unavailable, tooLarge, invalidAudio, extractorChanged, restricted
        var errorDescription: String? {
            switch self {
            case .invalid: "Indsæt et link til én YouTube-video."
            case .unavailable: "YouTube kunne ikke levere lyden. Prøv igen, eller vælg en anden video."
            case .tooLarge: "Vælg en video på højst 15 minutter og under 100 MB."
            case .invalidAudio: "Den hentede fil kunne ikke læses som lyd."
            case .extractorChanged: "FadedAI kunne ikke læse YouTubes afspiller. Det skyldes ikke dit valg af sang eller link. YouTube-forbindelsen kan kræve en appopdatering."
            case .restricted: "Denne video kræver adgang eller aldersbekræftelse på YouTube og kan ikke afspilles her. Vælg en anden udgave."
            }
        }
    }
}

struct SongMixSettings: Equatable, Codable, Sendable {
    var vocals = 1.0
    var drums = 1.0
    var bass = 1.0
    var other = 1.0
    var bassDB = 0.0
    var warmthDB = 0.0
    var reverb = 0.0
    var compression = false
    var tempoRate: Double?
    var effectiveTempo: Double { let rate = tempoRate ?? 1; return abs(rate - 1) < 0.001 ? 1 : rate }
    var valid: Bool {
        [vocals, drums, bass, other].allSatisfy { $0.isFinite && (0...1.5).contains($0) } &&
        bassDB.isFinite && (-6...6).contains(bassDB) && warmthDB.isFinite && (-4...4).contains(warmthDB) &&
        reverb.isFinite && (0...0.35).contains(reverb) && effectiveTempo.isFinite && (0.8...1.4).contains(effectiveTempo)
    }
    var gains: [String: Float] { ["vocals": Float(vocals), "drums": Float(drums), "bass": Float(bass), "other": Float(other)] }
}
