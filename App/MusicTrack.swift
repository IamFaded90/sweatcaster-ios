import Foundation

struct MusicTrack: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let artist: String
    var artwork: URL?
    var duration: Double = 0
    /// Plan 11 (K1): albumtitlen, når kilden faktisk oplyser den. Feltet er
    /// valgfrit og bagudkompatibelt: gamle `library.json`/`recent.json` uden
    /// nøglen læses stadig (syntetiseret Codable bruger decodeIfPresent for
    /// optionals), og ingen nuværende kilde udfylder det endnu — kataloget
    /// skal levere det (se Plan11/Musik/08, K1-rest). Albumvisningen vises
    /// kun for sange, hvor albummet reelt kendes; der gættes aldrig ud fra
    /// titlen.
    var album: String? = nil

    var durationLabel: String {
        guard duration.isFinite, duration > 0 else { return "" }
        return "\(Int(duration) / 60):" + String(format: "%02d", Int(duration) % 60)
    }
}
