import Foundation

enum CastMediaRoute: String {
    case direct, pc, phone

    var title: String {
        switch self {
        case .direct: "Direkte på TV"
        case .pc: "Via PC"
        case .phone: "Via iPhone"
        }
    }

    var backgroundGuidance: String {
        switch self {
        case .direct: "TV’et henter filmen selv. Du kan skifte app eller låse iPhone."
        case .pc: "Du kan skifte app eller låse iPhone. Lad PC’en være tændt."
        case .phone: "Hold FadedAI åben og skærmen tændt. Du kan skifte fane i FadedAI."
        }
    }

    static func referringPage(_ page: URL?) -> URL? {
        guard let page, var parts = URLComponents(url: page, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              parts.host != nil, parts.user == nil, parts.password == nil else { return nil }
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    static func order(page: URL?, browserPage: URL?, hasPC: Bool) -> [Self] {
        guard hasPC else { return [.direct, .phone] }
        let usesCinejoy = [page, browserPage].contains { url in
            guard let host = url?.host?.lowercased() else { return false }
            return host == "cinejoy.pk" || host.hasSuffix(".cinejoy.pk")
        }
        return usesCinejoy ? [.pc, .direct, .phone] : [.direct, .pc, .phone]
    }
}

enum CastResumePoint {
    static func identity(title: String, page: String, media: String) -> String? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty else { return nil }
        for raw in [page, media] {
            guard var url = URLComponents(string: raw),
                  let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
                  let host = url.host?.lowercased(), !host.isEmpty,
                  url.user == nil, url.password == nil else { continue }
            url.scheme = scheme
            url.host = host
            url.fragment = nil
            if let source = url.string { return "film|\(name)|\(source)" }
        }
        return nil
    }

    static func confirmedTime(_ reported: Double, duration: Double) -> Double? {
        guard reported.isFinite, reported >= 0 else { return nil }
        return duration.isFinite && duration > 0 ? min(reported, duration) : reported
    }

    static func savedTime(_ time: Double?, duration: Double) -> Double? {
        guard let time = time.flatMap({ confirmedTime($0, duration: duration) }), time >= 15,
              !duration.isFinite || duration <= 0 || time < duration - 20 else { return nil }
        return time
    }
}

struct CastTrack: Equatable {
    enum Kind { case audio, text }
    let id: Int
    let kind: Kind
    let language: String?
    let name: String?

    func matching(in available: [Self]) -> Self? {
        // Text IDs are assigned by our builder for the same video's subtitle
        // list. A receiver may assign different audio IDs on another route.
        if kind == .audio && language == nil && name == nil { return nil }
        let candidates = available.filter {
            $0.kind == kind && (language == nil || $0.language == language) && (name == nil || $0.name == name)
        }
        if let stable = candidates.first(where: { $0.id == id }) { return stable }
        return candidates.count == 1 && (language != nil || name != nil) ? candidates.first : nil
    }
}

struct CastLoadPreferences {
    var autoplay = true
    var keepVolume = false
    var selectedAudio: CastTrack?
    var selectedText: CastTrack?
    var textWasOff = false

    static func handoff(playing: Bool, tracks: [CastTrack], active: [Int]?) -> Self {
        var result = Self(autoplay: playing, keepVolume: true)
        if let active {
            result.selectedAudio = tracks.first { $0.kind == .audio && active.contains($0.id) }
            result.selectedText = tracks.first { $0.kind == .text && active.contains($0.id) }
            result.textWasOff = result.selectedText == nil && tracks.contains { $0.kind == .text }
        }
        return result
    }

    var hasTrackPreferences: Bool { selectedAudio != nil || selectedText != nil || textWasOff }

    func trackIDs(in available: [CastTrack], active: [Int]) -> [Int] {
        var result = active
        if let audio = selectedAudio?.matching(in: available) {
            result.removeAll { id in available.contains { $0.id == id && $0.kind == .audio } }
            result.append(audio.id)
        }
        let text = selectedText?.matching(in: available)
        if text != nil || textWasOff {
            result.removeAll { id in available.contains { $0.id == id && $0.kind == .text } }
            if let text { result.append(text.id) }
        }
        return result
    }
}
