import Foundation
import GoogleCast
import CryptoKit

/// Host access to saved pages. Media URLs with expiring signatures are never exported.
@MainActor public enum CastLibraryBridge {
    public struct Item: Identifiable {
        public let id: String
        public let title: String
        public let page: URL
        public let seconds: Double
        public let isSource: Bool
        var posterURL: URL? = nil
        /// Read only bytes already cached for a verified poster. No remote fetch or redirect.
        @MainActor public var cachedPosterData: Data? {
            let selected = CastLibraryBridge.selectedPosters.object(forKey: pageKey as NSString)
            guard let url = posterURL ?? (selected as URL?),
                  let cached = URLCache.shared.cachedResponse(for: URLRequest(url: url)),
                  let response = cached.response as? HTTPURLResponse,
                  response.statusCode == 200, response.url == url,
                  response.mimeType?.lowercased().hasPrefix("image/") == true,
                  (1...4_000_000).contains(cached.data.count) else { return nil }
            return cached.data
        }
        /// A local reference, never a copy of the page's query parameters.
        public var pageKey: String {
            let identity = String(title.utf8.count) + ":" + title + page.absoluteString
            return SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        public var canLinkPage: Bool {
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 270
                && !title.contains("://") && !title.contains("\n") && FilmSiteSearch.canLinkPage(page, on: page)
        }
        public var shelfTitle: String {
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !clean.contains("://") else { return "Gemt filmside" }
            guard let label = FilmSiteSearch.episodeLabel(for: page),
                  !clean.localizedCaseInsensitiveContains(label) else { return clean }
            return clean + " · " + label
        }
    }
    // Keep only an in-memory lookup for the artwork the user actually chose.
    // No new poster request and no image URL written to the bookmark or shelf.
    private static let selectedPosters: NSCache<NSString, NSURL> = {
        let cache = NSCache<NSString, NSURL>()
        cache.countLimit = 120
        return cache
    }()
    static func rememberPoster(_ raw: String?, for item: Item) {
        guard let raw, let url = URL(string: raw), url.scheme?.lowercased() == "https",
              item.page.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.host?.lowercased() == item.page.host?.lowercased(),
              (url.port ?? 443) == (item.page.port ?? 443), item.canLinkPage else { return }
        selectedPosters.setObject(url as NSURL, forKey: item.pageKey as NSString)
    }

    public static let openRequested = Notification.Name("FadedAICastOpenPage")
    public static let controlsRequested = Notification.Name("FadedAICastControls")
    public static let playbackChanged = Notification.Name("FadedAICastPlayback")
    public static let playRequested = Notification.Name("FadedAICastPlayFilm")
    typealias PlayIntent = (request: FilmPlaybackRequest, onSavePage: (@MainActor (String) -> Void)?)
    private static var pendingPlay: PlayIntent?
    public static func play(_ request: FilmPlaybackRequest, onSavePage: (@MainActor (String) -> Void)? = nil) {
        guard !request.title.isEmpty else { return }
        pending = nil; pendingPageKey = nil; wantsControls = false
        pendingPlay = (request, onSavePage)
        NotificationCenter.default.post(name: playRequested, object: nil)
    }
    static func takePlay() -> PlayIntent? { defer { pendingPlay = nil }; return pendingPlay }
    public struct Track: Identifiable {
        public let id: Int64
        public let subtitle: Bool
        public let label: String
        public let active: Bool?
    }
    private static func receiverTracks(_ model: CastAppModel) -> [Track]? {
        guard model.confirmedMediaRoute != nil,
              let media = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus,
              let tracks = media.mediaInformation?.mediaTracks else { return nil }
        return tracks.compactMap { track -> Track? in
            guard track.type == .text || track.type == .audio else { return nil }
            let title = [track.name, track.languageCode].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return Track(id: Int64(track.identifier), subtitle: track.type == .text,
                         label: title.isEmpty ? "Spor " + String(track.identifier) : title,
                         active: media.activeTrackIDs?.contains(NSNumber(value: track.identifier)))
        }
    }
    private static func episodeKey(_ model: CastAppModel) -> String? {
        guard model.confirmedMediaRoute != nil,
              let media = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus,
              let tags = media.mediaInformation?.customData as? [String: Any],
              let episode = tags["episodeID"] as? String ?? tags["episodeId"] as? String,
              !episode.isEmpty, episode.utf8.count <= 512 else { return nil }
        let series = tags["seriesID"] as? String ?? tags["seriesId"] as? String ?? ""
        let parent = series.isEmpty ? model.nowPlayingTitle : series
        guard !parent.isEmpty else { return nil }
        let value = String(parent.utf8.count) + ":" + parent + episode
        return SHA256.hash(data: Data(value.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    public struct Playback {
        public let episodeID: String?
        public let resumeID: String
        public let explicitSeek: Bool
        public let tracks: [Track]?
        public let id: String
        public let title: String
        public let position: Double
        public let duration: Double
        public let playing: Bool
        public let route: String
    }
    public struct ActivityStatus: Equatable {
        public let token: String
        public let playing: Bool?
        public let phase: String
        public let detail: String?
        public let progress: Double?
        public let observedAt: Date
        public let title: String?
    }
    public private(set) static var activity: ActivityStatus?
    public private(set) static var nowPlaying: Playback?
    private static var seekIntent: (id: String, key: String, route: String, target: Double, expires: Date)?
    static func requestedSeek(to position: Double) {
        guard let current = nowPlaying else { return }
        seekIntent = (current.id, current.resumeID, current.route, position, Date().addingTimeInterval(8))
    }
    private static var wantsControls = false
    private static var requestedToken: UUID?
    private static var activityReceiver: CastReturnTarget?
    private static weak var activeModel: CastAppModel?
    public static func recentDialogue(through position: Double? = nil, filmID: String? = nil) async throws -> String {
        guard let activeModel else { return "" }
        if let filmID, activeModel.filmFrame.map(identity(for:)) != filmID { throw FilmCompanionError.filmChanged }
        let result = try await activeModel.readFilmDialogue(question: nil, scene: false,
                                                           allowComputer: false, through: position)
        if let filmID, identity(for: result.0) != filmID { throw FilmCompanionError.filmChanged }
        return result.2.map { $0.text }.joined(separator: "\n")
    }
    private static var pending: URL?
    private static var pendingPageKey: String?
    private static func recentCasts(_ defaults: UserDefaults) -> [RecentCast] {
        defaults.data(forKey: "castbrowser.recentCasts")
            .flatMap { try? JSONDecoder().decode([RecentCast].self, from: $0) } ?? []
    }
    public static func items(defaults: UserDefaults = .standard) -> [Item] {
        var seen = Set<String>()
        return allPages(defaults).filter { seen.insert($0.id).inserted }
    }
    public static func linkableItems(defaults: UserDefaults = .standard) -> [Item] {
        var keys = Set<String>()
        return allPages(defaults).filter { $0.canLinkPage && keys.insert($0.pageKey).inserted }
    }
    public static func recentItems(defaults: UserDefaults = .standard) -> [Item] {
        var keys = Set<String>()
        return allPages(defaults).filter { !$0.isSource && keys.insert($0.pageKey).inserted }
    }
    private static func allPages(_ defaults: UserDefaults) -> [Item] {
        let recent = recentCasts(defaults)
        let bookmarks = defaults.data(forKey: "castbrowser.bookmarks")
            .flatMap { try? JSONDecoder().decode([BrowserLink].self, from: $0) } ?? []
        var values: [Item] = []
        for item in recent {
            if let url = checked(item.video.pageURL) {
                values.append(.init(id: url.absoluteString, title: item.video.title, page: url,
                                    seconds: item.video.duration.isFinite ? max(0, item.video.duration) : 0,
                                    isSource: false, posterURL: item.video.verifiedPosterURL))
            }
        }
        for item in bookmarks {
            if let url = checked(item.url) {
                values.append(.init(id: url.absoluteString, title: item.title, page: url, seconds: 0, isSource: true))
            }
        }
        return values
    }
    public static func savedItem(key: String, defaults: UserDefaults = .standard) -> Item? {
        guard key.utf8.count == 64 else { return nil }
        return allPages(defaults).first { $0.canLinkPage && $0.pageKey == key }
    }
    static func hasSavedBookmark(_ item: Item, defaults: UserDefaults = .standard) -> Bool {
        guard item.canLinkPage, let data = defaults.data(forKey: "castbrowser.bookmarks"),
              let bookmarks = try? JSONDecoder().decode([BrowserLink].self, from: data) else { return false }
        return bookmarks.contains { $0.url == item.page.absoluteString && $0.title == item.title }
    }
    /// Only a still-present, user-selected page can be reopened. Never search by its title.
    @discardableResult public static func openSavedPage(key: String) -> Bool {
        guard savedItem(key: key) != nil else { return false }
        pending = nil; pendingPlay = nil; wantsControls = false
        pendingPageKey = key
        NotificationCenter.default.post(name: openRequested, object: nil)
        return true
    }

    public static func savedPageKey(forResumeID id: String) -> String? {
        savedPageKey(forResumeID: id, defaults: .standard)
    }
    static func savedPageKey(forResumeID id: String, defaults: UserDefaults) -> String? {
        guard id.hasPrefix("media-"), id.utf8.count == 70 else { return nil }
        let matches = recentCasts(defaults).map(\.video).filter {
            resumeKey(episode: nil, content: $0.url, title: $0.title, fallback: "") == id
        }
        guard matches.count == 1, let video = matches.first else { return nil }
        return allPages(defaults).first {
            !$0.isSource && $0.canLinkPage && $0.title == video.title && $0.page.absoluteString == video.pageURL
        }?.pageKey
    }

    public static func open(_ page: URL) {
        guard let valid = checked(page.absoluteString) else { return }
        pendingPageKey = nil; pendingPlay = nil; wantsControls = false
        pending = valid
        NotificationCenter.default.post(name: openRequested, object: nil)
    }
    static func takePending() -> URL? {
        defer { pending = nil; pendingPageKey = nil }
        if let key = pendingPageKey { return savedItem(key: key)?.page }
        return pending
    }
    public static func refreshVisibility() {
        activity = nil
        if let model = activeModel {
            if model.observingReturn {
                if !model.castInBackground && model.returnConfirmed { model.inspectTV(token: activityReceiver?.token) }
            } else { update(model) }
        }
    }
    public static func showControls(token: UUID? = nil) {
        // Opening TV supersedes a queued browser or playback navigation.
        pending = nil
        pendingPageKey = nil
        pendingPlay = nil
        requestedToken = token
        wantsControls = true
        NotificationCenter.default.post(name: controlsRequested, object: nil)
    }
    static func takeControls(for model: CastAppModel) -> Bool {
        guard wantsControls else { return false }
        wantsControls = false
        let token = requestedToken
        requestedToken = nil
        model.inspectTV(token: token)
        return true
    }
    static func update(_ model: CastAppModel, verifiedReturn: Bool = false) {
        activeModel = model
        if model.observingReturn {
            guard !model.castInBackground else { return }
            guard model.returnConfirmed else {
                activity = nil
                nowPlaying = nil
                seekIntent = nil
                NotificationCenter.default.post(name: playbackChanged, object: nil)
                return
            }
            // Only a completed request can write the resume store, including a receiver rewind.
            guard verifiedReturn else { return }
        }
        updateActivity(model)
        let playbackID = model.filmFrame.map(identity(for:)) ?? model.nowPlayingTitle
        let episode = episodeKey(model)
        let resumeID = Self.resumeKey(episode: episode, content: model.filmFrame?.source.contentID,
                                      title: model.nowPlayingTitle, fallback: playbackID)
        var explicitSeek = verifiedReturn
        if let intent = seekIntent {
            if !model.hasActiveMedia || intent.expires < Date() || intent.id != playbackID ||
                intent.key != resumeID || intent.route != model.connectionTitle {
                seekIntent = nil
            } else if model.playbackPosition.isFinite && abs(model.playbackPosition - intent.target) <= 2 {
                explicitSeek = true // only the receiver's measured position is stored
                seekIntent = nil
            }
        }
        nowPlaying = model.hasActiveMedia ? Playback(episodeID: episode, resumeID: resumeID, explicitSeek: explicitSeek, tracks: receiverTracks(model), id: playbackID, title: model.nowPlayingTitle,
            position: model.playbackPosition.isFinite ? max(0, model.playbackPosition) : 0,
            duration: model.playbackDuration.isFinite ? max(0, model.playbackDuration) : 0, playing: model.isPlaying, route: model.connectionTitle) : nil
        NotificationCenter.default.post(name: playbackChanged, object: nil)
    }
    private static func updateActivity(_ model: CastAppModel) {
        // iOS supplies its own transfer activity during continued processing.
        if model.transferState == .running { activity = nil; return }
        guard !model.castInBackground, !model.needsStatusCheck else { return }
        guard model.hasActiveMedia else { activity = nil; return }
        guard let route = model.confirmedMediaRoute, let frame = model.filmFrame,
              let info = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus?.mediaInformation,
              let tags = info.customData as? [String: String], let token = tags["fadedaiAttempt"],
              let id = UUID(uuidString: token), model.videoConfirmed(by: id) != nil,
              model.canControlConfirmedPlayback else {
            activity = nil
            return
        }
        guard let target = model.receiverTarget else { activity = nil; return }
        activityReceiver = target
        let play = model.isPlaying
        let visible = UserDefaults.standard.bool(forKey: "faded.cast.showTitle")
        let title = CastActivityLabel.title(frame.source.title, visible: visible)
        let phase = play ? route.title : "På pause · " + route.title
        if !model.observingReturn, let latest = activity, latest.token == token, latest.phase == phase,
           latest.title == title, Date().timeIntervalSince(latest.observedAt) < 10 { return }
        let duration = model.playbackDuration
        let known = duration.isFinite && duration > 0 && duration < 864_000
        let progress = known ? min(1, max(0, frame.position / duration)) : nil
        let detail = known ? frame.position.clockString + " / " + duration.clockString : nil
        activity = ActivityStatus(token: token, playing: play, phase: phase, detail: detail,
                                  progress: progress, observedAt: model.returnObservedAt ?? .now, title: title)
    }

    public static func controlCast(token: String, play: Bool, allowed: @MainActor () -> Bool) async -> Bool {
        guard let model = activeModel, let snapshot = activity, snapshot.token == token,
              allowed(), let original = model.filmFrame, model.transferState != .running,
              let receiver = activityReceiver, receiver.matches(model.receiverTarget),
              model.castInBackground || !model.needsStatusCheck,
              CastControlGuard.permits(requested: token, actual: snapshot.token, observedAt: snapshot.observedAt, now: .now) else {
            return false
        }
        do {
            // Entering the background marks the cached status as unconfirmed.
            // A live status request must succeed before any command, even when locked.
            var frame = try await model.confirmedFilmFrame()
            guard allowed(), activeModel === model, frame.source.matchesCastReceiver(original.source),
                  receiver.matches(model.receiverTarget), activityReceiver?.matches(receiver) == true,
                  activity?.observedAt == snapshot.observedAt,
                  let client = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient,
                  let media = client.mediaStatus, let tags = media.mediaInformation?.customData as? [String: String],
                  media.playerState == .playing || media.playerState == .paused,
                  activity?.token == token,
                  CastControlGuard.permits(requested: token, actual: tags["fadedaiAttempt"], observedAt: snapshot.observedAt, now: .now)
            else { return false }
            if (media.playerState == .playing) != play {
                model.invalidateTVRead()
                let request = play ? client.play() : client.pause()
                try await FilmStatusCheck().waitFor(request)
                let updated = try await model.confirmedFilmFrame()
                guard frame.source.matchesCastReceiver(updated.source) else { return false }
                frame = updated
            }
            guard allowed(), activeModel === model, activity?.token == token,
                  receiver.matches(model.receiverTarget), activityReceiver?.matches(receiver) == true,
                  GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient === client,
                  client.mediaStatus?.playerState == (play ? .playing : .paused),
                  let info = client.mediaStatus?.mediaInformation, let current = info.customData as? [String: String],
                  current["fadedaiAttempt"] == token, let route = model.confirmedMediaRoute else { return false }
            if model.castInBackground || model.needsStatusCheck {
                let duration = info.streamDuration
                let known = duration.isFinite && duration > 0 && duration < 864_000
                let visible = UserDefaults.standard.bool(forKey: "faded.cast.showTitle")
                activity = ActivityStatus(token: token, playing: play, phase: play ? route.title : "På pause · " + route.title,
                    detail: known ? frame.position.clockString + " / " + duration.clockString : nil,
                    progress: known ? min(1, max(0, frame.position / duration)) : nil, observedAt: .now,
                    title: CastActivityLabel.title(frame.source.title, visible: visible))
                // Do not republish the old foreground position with a new timestamp.
                nowPlaying = nil
                NotificationCenter.default.post(name: playbackChanged, object: nil)
            } else if model.observingReturn {
                model.inspectTV(token: receiver.token)
            } else {
                model.refreshRemote()
                update(model)
            }
            return true
        } catch { return false }
    }

    private static func resumeKey(episode: String?, content: String?, title: String, fallback: String) -> String {
        if let episode { return "episode-" + episode }
        guard let content, !content.isEmpty, content.utf8.count <= 8192 else { return fallback }
        // Never persist streaming URLs or authentication parameters.
        let key = String(title.utf8.count) + ":" + title + content
        return "media-" + SHA256.hash(data: Data(key.utf8)).map { String(format:"%02x",$0) }.joined()
    }

    private static func identity(for frame: FilmReceiverFrame) -> String {
        "\(frame.source.session)|\(frame.source.mediaID)|\(frame.source.itemID)"
    }

    private static func checked(_ text: String) -> URL? {
        guard let url = URL(string: text), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil, url.user == nil, url.password == nil else { return nil }
        return url
    }
}
