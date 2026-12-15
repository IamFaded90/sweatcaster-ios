import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Pure framing decisions shared by the device relay and its local checks.
enum CastRelayHTTP {
    static let maxPlaylist = 4 * 1_024 * 1_024
    static let highWater = 512 * 1_024
    static let lowWater = 128 * 1_024

    static func allowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return ["https", "http"].contains(scheme) && url.host != nil && url.user == nil && url.password == nil
    }

    static func playlist(_ data: Data) -> Bool {
        let prefix = data.prefix(256).drop(while: { [9, 10, 13, 32].contains($0) })
        let trimmed = prefix.starts(with: [0xef, 0xbb, 0xbf]) ? prefix.dropFirst(3) : prefix
        return trimmed.starts(with: "#EXTM3U".utf8)
    }

    static func isFMP4(_ data: Data) -> Bool {
        guard data.count >= 8 else { return false }
        let box = String(decoding: data.dropFirst(4).prefix(4), as: UTF8.self)
        return ["ftyp", "styp", "moof", "mdat", "sidx"].contains(box)
    }

    /// The original URL identifies a segment even after a CDN redirect. The final
    /// URL is used only when resolving the links in the parent manifest.
    struct Delivery {
        let url: URL
        let file: (offset: Int64, total: Int64)?
        let unknownLength: Bool

        init?(url: URL, response: HTTPURLResponse, isVideo: Bool) {
            guard isVideo, [200, 206].contains(response.statusCode) else { return nil }
            let length = response.value(forHTTPHeaderField: "Content-Length").flatMap(Int64.init)
            let range = response.value(forHTTPHeaderField: "Content-Range")
            let type = (response.mimeType ?? "").lowercased()
            guard !type.hasPrefix("text/"), !type.hasPrefix("audio/"), !type.contains("json"),
                  !type.contains("xml"), !type.contains("mpegurl"), !type.hasPrefix("multipart/") else { return nil }
            self.url = url
            file = CastTransferMeter.fileRange(status: response.statusCode, range: range, length: length ?? 0)
            unknownLength = length == nil && range == nil && response.statusCode == 200
            if !unknownLength && file == nil { return nil }
        }

        func sent(_ range: Range<Int64>) -> CastTransferMeter.Event? {
            guard let file, !range.isEmpty, range.lowerBound >= 0,
                  range.upperBound <= file.total - file.offset else { return nil }
            return .delivered(url, bytes: (file.offset + range.lowerBound)..<(file.offset + range.upperBound), total: file.total)
        }

        var completed: CastTransferMeter.Event? {
            unknownLength ? .delivered(url, bytes: nil, total: nil) : nil
        }
    }

    static func header(_ status: Int, type: String? = nil, length: Int64? = nil,
                       upstream: HTTPURLResponse? = nil) -> Data {
        let reason = HTTPURLResponse.localizedString(forStatusCode: status)
        // Avoid locale-dependent non-ASCII text in the status line.
        let phrase = reason.utf8.allSatisfy { (32...126).contains($0) } ? reason : "Response"
        var text = "HTTP/1.1 \(status) \(phrase)\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n"
        text += "Access-Control-Allow-Methods: GET, HEAD, OPTIONS\r\n"
        text += "Access-Control-Allow-Headers: Range, Content-Type, Accept, If-Range\r\n"
        text += "Access-Control-Expose-Headers: Content-Length, Content-Range, Accept-Ranges\r\n"
        if let type, !type.contains("\r"), !type.contains("\n") { text += "Content-Type: \(type)\r\n" }
        if let length, length >= 0, status != 204 { text += "Content-Length: \(length)\r\n" }
        if let upstream {
            for name in ["Accept-Ranges", "Content-Range", "Cache-Control", "Last-Modified", "ETag"] {
                if let value = upstream.value(forHTTPHeaderField: name), !value.contains("\r"), !value.contains("\n") {
                    text += "\(name): \(value)\r\n"
                }
            }
        }
        return Data((text + "\r\n").utf8)
    }

    /// Audio, text, keys, init fragments and I-frame playlists must never
    /// advance the progress indicator for the film itself.
    static func videoVariant(_ line: String) -> Bool {
        let value = line.lowercased()
        if value.contains("resolution=") || value.contains("video=") { return true }
        guard let codecs = value.range(of: "codecs=\"") else { return true }
        let list = value[codecs.upperBound...].prefix(while: { $0 != "\"" }).split(separator: ",")
        return list.contains { item in
            let code = item.trimmingCharacters(in: .whitespaces)
            return !["mp4a", "aac", "ac-3", "ec-3", "opus", "flac", "alac"].contains(where: code.hasPrefix)
        }
    }

    private static let uri = try? NSRegularExpression(pattern: #"\bURI="([^"]+)""#)

    static func rewrite(_ text: String, base: URL, video: Bool,
                        route: (URL, Bool) -> String?) -> Data? {
        guard text.utf8.count <= maxPlaylist, let uri else { return nil }
        var result = Data()
        var variant = true
        var lastSegment: (url: URL, video: Bool, route: String)?
        let usesByteRanges = text.contains("#EXT-X-BYTERANGE")
        for line in text.split(whereSeparator: \.isNewline) {
            var value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.first == "\u{FEFF}" { value.removeFirst() }
            guard !value.isEmpty else { continue }
            if value.hasPrefix("#") {
                if value.hasPrefix("#EXT-X-STREAM-INF:") { variant = videoVariant(value) }
                if value.contains("URI=\"") {
                    let source = value as NSString
                    let matches = uri.matches(in: value, range: NSRange(location: 0, length: source.length))
                    for match in matches.reversed() {
                        let range = match.range(at: 1)
                        let raw = source.substring(with: range)
                        let isVideo = video && value.hasPrefix("#EXT-X-MEDIA:") && value.contains("TYPE=VIDEO")
                        guard let url = URL(string: raw, relativeTo: base)?.absoluteURL,
                              let proxy = route(url, isVideo) else { return nil }
                        value = (value as NSString).replacingCharacters(in: range, with: proxy)
                    }
                }
            } else {
                guard let url = URL(string: value, relativeTo: base)?.absoluteURL else { return nil }
                let isVideo = video && variant && !usesByteRanges
                // Implicit HLS byte offsets refer to the preceding resource.
                // Don't issue a fresh encrypted address for the same segment.
                if let last = lastSegment, last.url == url, last.video == isVideo {
                    value = last.route
                } else {
                    guard let proxy = route(url, isVideo) else { return nil }
                    lastSegment = (url, isVideo, proxy)
                    value = proxy
                }
                variant = true
            }
            guard result.count + value.utf8.count < maxPlaylist * 3 else { return nil }
            result.append(contentsOf: value.utf8)
            result.append(10)
        }
        return result
    }
}
