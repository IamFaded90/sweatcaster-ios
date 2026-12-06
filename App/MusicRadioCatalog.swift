import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Adapted from alexcding/Mixtape, revision 05753687640ef7cf8af931af4815dd106b63dcaa:
// YTMusicClient, RadioQueueParser and SearchResponseParser. See Mixtape-LICENSE.txt.
// Only public catalogue metadata is requested. Playback remains in MusicPlayer.
enum MusicRadioCatalog {
    enum Failure: Error { case response, empty }
    static func search(_ query: String) async throws -> [MusicTrack] {
        try await request("search", body: ["query": String(query.prefix(180)),
            "params": "EgWKAQIIAWoMEA4QChADEAQQCRAF"])
    }
    static func radio(seed: String) async throws -> [MusicTrack] {
        guard validID(seed) else { throw Failure.empty }
        return try await request("next", body: ["videoId": seed, "playlistId": "RDAMVM\(seed)",
            "enablePersistentPlaylistPanel": true, "isAudioOnly": true,
            "tunerSettingValue": "AUTOMIX_SETTING_NORMAL"])
    }
    private static func request(_ endpoint: String, body: [String: Any]) async throws -> [MusicTrack] {
        var payload = body
        payload["context"] = ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20250310.01.00",
                                         "hl": "en", "gl": "DK"]]
        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        request.httpMethod = "POST"; request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 25
        configuration.httpCookieStorage = nil; configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 4_000_000 else { throw Failure.response }
        let tracks = try parse(data)
        guard !tracks.isEmpty else { throw Failure.empty }
        return tracks
    }
    static func validID(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil
    }
    static func parse(_ data: Data) throws -> [MusicTrack] {
        guard data.count < 4_000_000 else { throw Failure.response }
        let root = try JSONSerialization.jsonObject(with: data)
        var songs: [MusicTrack] = [], seen = Set<String>(), visited = 0
        func visit(_ value: Any, depth: Int) {
            guard depth < 30, visited < 15_000, songs.count < 60 else { return }
            visited += 1
            if let array = value as? [Any] { for child in array { visit(child, depth: depth + 1) }; return }
            guard let node = value as? [String: Any] else { return }
            let song: MusicTrack?
            if let panel = node["playlistPanelVideoRenderer"] as? [String: Any] {
                song = panelSong(panel)
            } else if let item = node["musicResponsiveListItemRenderer"] as? [String: Any] {
                song = searchSong(item)
            } else { song = nil }
            if let song, seen.insert(song.id).inserted { songs.append(song) }
            // Sorted keys make ordering deterministic; array order retains the API's ranking.
            for key in node.keys.sorted() { visit(node[key]!, depth: depth + 1) }
        }
        visit(root, depth: 0)
        return songs
    }
    private static func panelSong(_ item: [String: Any]) -> MusicTrack? {
        guard let id = item["videoId"] as? String, validID(id), item["unplayableText"] == nil else { return nil }
        let title = text(item["title"])
        guard !title.isEmpty else { return nil }
        return .init(id: id, title: title, artist: text(item["longBylineText"]),
                     artwork: thumbnail(item), duration: duration(text(item["lengthText"])))
    }
    private static func searchSong(_ item: [String: Any]) -> MusicTrack? {
        guard let data = item["playlistItemData"] as? [String: Any],
              let id = data["videoId"] as? String, validID(id) else { return nil }
        let columns = (item["flexColumns"] as? [[String: Any]] ?? []).map {
            ($0["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]
        }
        guard let first = columns.first, !text(first).isEmpty else { return nil }
        let subtitle = columns.count > 1 ? text(columns[1]) : ""
        let fixed = (item["fixedColumns"] as? [[String: Any]] ?? []).map {
            text(($0["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any])?["text"])
        }
        return .init(id: id, title: text(first), artist: subtitle.components(separatedBy: " • ").first ?? subtitle,
                     artwork: thumbnail(item), duration: duration(fixed.last ?? ""))
    }
    private static func text(_ value: Any?) -> String {
        guard let object = value as? [String: Any] else { return "" }
        let result = object["simpleText"] as? String ?? (object["runs"] as? [[String: Any]] ?? [])
            .compactMap { $0["text"] as? String }.joined()
        return String(result.prefix(250)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func thumbnail(_ item: [String: Any]) -> URL? {
        var object = item["thumbnail"] as? [String: Any] ?? [:]
        if let nested = object["musicThumbnailRenderer"] as? [String: Any] {
            object = nested["thumbnail"] as? [String: Any] ?? [:]
        }
        guard var raw = (object["thumbnails"] as? [[String: Any]])?.last?["url"] as? String else { return nil }
        if raw.hasPrefix("//") { raw = "https:" + raw }
        guard let url = URL(string: raw), url.scheme == "https" else { return nil }
        return url
    }
    private static func duration(_ value: String) -> Double {
        let parts = value.split(separator: ":")
        guard (2...3).contains(parts.count), parts.allSatisfy({ Int($0) != nil }) else { return 0 }
        return parts.reduce(0) { $0 * 60 + Double($1)! }
    }
}
