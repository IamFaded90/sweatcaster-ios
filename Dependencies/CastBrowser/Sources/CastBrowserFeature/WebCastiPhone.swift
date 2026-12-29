import SwiftUI
import WebKit
import GoogleCast
import Combine
import UIKit
import AVFoundation

public typealias CastPCRelay = @MainActor (URL, URL?) async throws -> URL
public typealias CastPCRelayWithContext = @MainActor (URL, URL?, String?) async throws -> URL

@MainActor
final class CastAppModel: NSObject, ObservableObject, @preconcurrency GCKSessionManagerListener {
    @Published var recentCasts: [RecentCast] = []
    var phoneFilmHelp: (@MainActor () -> AnyView)?
    var phoneFilmPrompt: (@MainActor (CastFilmCompanionPrompt) -> AnyView)?
    private var recordedRecentAttempt: UUID?
    @Published var selectedTab: AppTab = .home
    @Published var videos: [VideoCandidate] = []
    @Published var queue: [VideoCandidate] = [] { didSet { persist(queue, key: "queue") } }
    @Published var bookmarks: [BrowserLink] = [] { didSet { persist(bookmarks, key: "bookmarks") } }
    @Published var history: [BrowserLink] = [] { didSet { persist(history, key: "history") } }
    @Published var status = "Åbn en side — kompatible videoer vises automatisk her."
    @Published var nowPlayingTitle = "Intet afspilles"
    @Published var currentPoster: String?
    @Published var deviceName: String?
    @Published var isPlaying = false
    @Published var playbackPosition: Double = 0
    @Published var playbackDuration: Double = 0
    @Published var receiverVolume: Double = 0.5
    @Published private var selectedResumeID: String?
    @Published var hasSession = false
    @Published var receiverMuted = false
    @Published var hasSubtitleTracks = false
    @Published var diagnostics: [String] = [] { didSet { persist(diagnostics, key: "streamDiagnostics") } }
    @Published var is404TestRunning = false
    @Published var copy404TestMessage = "Start en video for at teste videokilden og kopiere fejlloggen."
    @Published var resumePromptVideo: VideoCandidate?
    @Published var resumePromptPosition: Double = 0
    let browser = BrowserController()
    lazy var filmLaunch: FilmLaunchController = {
        let value = FilmLaunchController(); value.model = self; return value
    }()
    var currentAttemptIsPlaying = false
    private var lastScanned = Set<String>()
    @Published private var verifiedAudioURLs = Set<String>()
    private var audioProbes = Set<String>()
    private var scanGeneration = UUID()

    var displayVideos: [VideoCandidate] {
        let candidates = videos.filter { $0.isDirect && ($0.hasAudioTrack == true || verifiedAudioURLs.contains($0.url)) }
        var seen = Set<String>()
        return candidates.sorted { ($0.isHLSMaster == true) && ($1.isHLSMaster != true) }.filter {
            seen.insert($0.pageURL + "|" + $0.title.lowercased()).inserted
        }
    }

    private func checkAudioTrack(_ video: VideoCandidate) {
        guard video.hasAudioTrack != true, video.isDirect,
              let url = URL(string: video.url),
              ["mp4", "webm", "mov", "m4v"].contains(url.pathExtension.lowercased()),
              audioProbes.insert(video.url).inserted else { return }
        let generation = scanGeneration
        browser.captureBrowserSession { [weak self] cookies, userAgent, _ in
            guard let self, self.scanGeneration == generation else { return }
            var options: [String: Any] = [AVURLAssetHTTPCookiesKey: cookies]
            if let userAgent { options[AVURLAssetHTTPUserAgentKey] = userAgent }
            let asset = AVURLAsset(url: url, options: options)
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { asset.cancelLoading() }
            Task { @MainActor in
                let tracks = try? await asset.loadTracks(withMediaType: .audio)
                guard self.scanGeneration == generation, tracks?.isEmpty == false else { return }
                self.verifiedAudioURLs.insert(video.url)
            }
        }
    }
    var tvChoice = CastTVChoice<VideoCandidate>()
    var pendingAutoCast: VideoCandidate? { tvChoice.pending?.video }
    private var resumePositions: [String: Double] = [:]
    private var confirmedPlayback: (video: VideoCandidate, position: Double, duration: Double)?
    private var lastPersistedProgressKey: String?
    private var lastPersistedProgressPosition: Double = 0
    var receiverErrorLogged = false
    @Published var castFeedback: String?
    @Published var canRetryCast = false
    @Published var pcSwitchID: UUID?
    @Published var pcSwitchFailure: FilmReceiverFrame.Source?
    private var observingCast = false
    var retryTarget: (video: VideoCandidate, position: Double)?
    @Published var castDelivery: CastDelivery = .automatic {
        didSet { persist(castDelivery, key: "castDelivery") }
    }
    var transferMeter: CastTransferMeter?
    var transferDeadline: Task<Void, Never>?
    var transferID: UUID?
    var lastDelivery: ContinuousClock.Instant?
    @Published var transferState: FadedBackgroundWork.State?
    @Published var transferPercent: Int?
    @Published var relayReceipt: String?
    // Changing the preference affects the next video, never a LOAD already in progress.
    private(set) var directAttemptOnly = false
    var mediaRoute = CastMediaRoute.direct
    var sentAttempt: UUID?
    var checkingReceiver: UUID?
    private var probeGeneration = UUID()
    private var probeMisses = 0
    @Published var needsStatusCheck = false
    private var remainingRoutes: [CastMediaRoute] = []
    var pcRelay: CastPCRelay?
    var pcRelayWithContext: CastPCRelayWithContext?
    var filmAnalysis: CastFilmAnalysis?
    var filmSpeech: CastFilmSpeech?
    var retryCount = 0
    var attemptID = UUID()
    var loadStarted: Date?
    var loadDelegate: CastRequestStatus?
    var castLoadPreferences = CastLoadPreferences()
    private var restoredTrackAttempt: UUID?

    func observeCastSession() {
        guard !observingCast else { return }
        observingCast = true
        GCKCastContext.sharedInstance().sessionManager.add(self)
        refreshRemote()
    }

    func sessionManager(_ manager: GCKSessionManager, didResume session: GCKCastSession) {
        DispatchQueue.main.async { self.refreshAfterReconnect() }
    }

    var castInBackground = false

    // A reconnect is a read, never a cast attempt. Keep it out of load recovery.
    private var lastReceiver: (attempt: UUID, target: CastReturnTarget)?
    private var returnAttempt: UUID?
    private var expectedReturn: CastReturnTarget?
    private var returnRequest: UUID?
    private var screenLockRead = UUID()
    private var returnToken: UUID?
    private var returnTime: Date?
    private var returnPosition: Double?
    var observingReturn: Bool { returnAttempt == attemptID }
    var returnObservedAt: Date? { observingReturn ? returnTime : nil }

    var receiverTarget: CastReturnTarget? {
        guard let frame = filmFrame,
              let media = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus,
              let tags = media.mediaInformation?.customData as? [String: String],
              let raw = tags["fadedaiAttempt"], let token = UUID(uuidString: raw),
              let route = confirmedMediaRoute, videoConfirmed(by: token)?.title == frame.source.title
        else { return nil }
        return CastReturnTarget(token: token, source: frame.source, route: route)
    }

    var returnConfirmed: Bool {
        guard observingReturn else {
            guard let prior = lastReceiver, prior.attempt == attemptID else { return true }
            return prior.target.matches(receiverTarget)
        }
        guard let stamp = returnTime, (0..<45).contains(Date().timeIntervalSince(stamp)),
              let expectedReturn, expectedReturn.matches(receiverTarget),
              let media = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus
        else { return false }
        return (media.playerState == .playing) == isPlaying
    }

    func inspectTV(token: UUID? = nil, useCurrent: Bool = false) {
        let prior = lastReceiver?.attempt == attemptID ? lastReceiver?.target : nil
        // An Island URL is a navigation hint, never a command. An old link
        // cannot pin the current receiver to a previous movie.
        let live = receiverTarget
        let candidate = (useCurrent || token != nil) ? live : (prior ?? live)
        screenLockRead = UUID()
        returnAttempt = attemptID
        let media = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus
        let tags = media?.mediaInformation?.customData as? [String: String]
        let bufferingToken = media?.playerState == .buffering
            ? tags?["fadedaiAttempt"].flatMap(UUID.init(uuidString:)) : nil
        returnToken = candidate?.token ?? bufferingToken ?? sentAttempt ?? prior?.token
        expectedReturn = candidate
        returnTime = nil
        returnPosition = nil
        returnRequest = nil
        checkingReceiver = nil
        resetReceiverProbes()
        loadStarted = nil
        needsStatusCheck = true
        canRetryCast = false
        castFeedback = "Tjekker status på TV."
        CastLibraryBridge.update(self)
        if !castInBackground { readTVStatus() }
    }

    private func returnUnavailable() {
        returnTime = nil
        returnRequest = nil
        needsStatusCheck = true
        canRetryCast = true
        castFeedback = nil
        status = "Filmen er ikke bekræftet på dette TV. Tjek TV igen."
        CastLibraryBridge.update(self)
    }

    func invalidateTVRead() {
        if observingReturn { returnRequest = nil }
    }

    private func readTVStatus() {
        guard observingReturn, returnRequest == nil, !castInBackground else { return }
        let manager = GCKCastContext.sharedInstance().sessionManager
        guard let session = manager.currentCastSession, let client = session.remoteMediaClient else {
            hasSession = false
            returnUnavailable()
            return
        }
        let request = UUID()
        returnRequest = request
        let initial = expectedReturn ?? receiverTarget
        let attempt = attemptID
        Task { @MainActor [weak self] in
            var ok = false
            var bufferedID = client.mediaStatus?.mediaSessionID
            for delay in [0, 1, 2, 4] {
                do {
                    if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                    guard self?.returnRequest == request, self?.castInBackground == false,
                          self?.attemptID == attempt, manager.currentCastSession === session,
                          session.remoteMediaClient === client else { break }
                    try await FilmStatusCheck().verify(client)
                } catch { break }
                guard let owner = self, owner.returnRequest == request,
                      owner.attemptID == attempt, !owner.castInBackground,
                      manager.currentCastSession === session, session.remoteMediaClient === client,
                      let status = client.mediaStatus else { break }
                if let bufferedID, bufferedID > 0, status.mediaSessionID != bufferedID { break }
                if status.mediaSessionID > 0 { bufferedID = status.mediaSessionID }
                if status.playerState != .buffering { ok = true; break }
            }
            guard let self, self.attemptID == attempt, self.observingReturn,
                  self.returnRequest == request, !self.castInBackground else { return }
            self.returnRequest = nil
            if ok, manager.currentCastSession === session, session.remoteMediaClient === client,
               let initial, self.returnToken == initial.token, let ended = client.mediaStatus,
               ended.playerState == .idle, ended.idleReason == .finished,
               initial.source.session == ObjectIdentifier(session), initial.source.mediaID == ended.mediaSessionID,
               initial.source.itemID == UInt(ended.currentItemID),
               let tags = ended.mediaInformation?.customData as? [String: String],
               tags["fadedaiAttempt"] == initial.token.uuidString,
               let video = self.videoConfirmed(by: initial.token) {
                self.clearResume(for: video)
                self.cancelCastRecovery()
                self.isPlaying = false
                self.playbackPosition = 0
                self.playbackDuration = 0
                CastLibraryBridge.update(self)
                return
            }
            guard ok, manager.currentCastSession === session, session.remoteMediaClient === client,
                  let target = self.receiverTarget, initial?.matches(target) != false,
                  self.returnToken == target.token, let frame = self.filmFrame,
                  let media = client.mediaStatus, let info = media.mediaInformation,
                  let video = self.videoConfirmed(by: target.token),
                  let position = CastResumePoint.confirmedTime(frame.position, duration: info.streamDuration)
            else { self.returnUnavailable(); return }

            self.returnToken = target.token
            self.expectedReturn = target
            self.lastReceiver = (self.attemptID, target)
            self.returnTime = .now
            self.returnPosition = frame.position
            self.hasSession = true
            self.deviceName = session.device.friendlyName
            self.nowPlayingTitle = frame.source.title
            self.isPlaying = media.playerState == .playing
            self.currentAttemptIsPlaying = target.token == self.attemptID && self.isPlaying
            self.receiverVolume = Double(session.currentDeviceVolume)
            self.receiverMuted = session.currentDeviceMuted
            self.hasSubtitleTracks = info.mediaTracks?.contains(where: { $0.type == .text }) ?? false
            self.needsStatusCheck = false
            self.canRetryCast = false
            self.castFeedback = nil
            self.recordPlaybackPosition(reported: position, estimate: nil, duration: info.streamDuration,
                                        confirmedTarget: target.token == self.attemptID)
            self.confirmedPlayback = (video, position, self.playbackDuration)
            self.savePlaybackProgress(force: true)
            CastLibraryBridge.update(self, verifiedReturn: true)
        }
    }
    let castBackground = CastBackgroundMode()

    func prepareForScreenLock() {
        // Persist the last confirmed sample even if iOS grants no additional execution time.
        savePlaybackProgress(force: true)
        let route = mediaRoute
        guard sentAttempt == attemptID, route != .pc, checkingReceiver == nil,
              let session = GCKCastContext.sharedInstance().sessionManager.currentCastSession,
              let client = session.remoteMediaClient, let video = retryTarget?.video else { return }
        let id = attemptID
        let lockRead = UUID()
        screenLockRead = lockRead
        castBackground.start { [weak self] in
            // The Cast SDK may suspend its connection immediately. Never issue a LOAD here.
            do { try await FilmStatusCheck().verify(client) } catch { return }
            guard !Task.isCancelled, let self, self.attemptID == id, self.screenLockRead == lockRead,
                  GCKCastContext.sharedInstance().sessionManager.currentCastSession === session,
                  session.remoteMediaClient === client,
                  let media = client.mediaStatus, media.adBreakStatus == nil,
                  media.playerState == .playing || media.playerState == .paused,
                  let info = media.mediaInformation,
                  let tags = info.customData as? [String: String], tags["fadedaiRoute"] == route.rawValue,
                  tags["fadedaiAttempt"] == id.uuidString,
                  info.metadata?.string(forKey: kGCKMetadataKeyTitle) == video.title,
                  let position = CastResumePoint.confirmedTime(media.streamPosition, duration: info.streamDuration)
            else { return }
            self.confirmedPlayback = (video, position, info.streamDuration)
            self.retryTarget = (video, position)
            self.savePlaybackProgress(force: true)
        }
    }

    func enteredBackground() {
        castInBackground = true
        let preparing = !observingReturn && retryTarget != nil && (loadStarted != nil || castFeedback != nil)
        let interrupted = tvChoice.interrupt(attempt: &attemptID, sent: sentAttempt, preparing: preparing)
        returnRequest = nil
        returnTime = nil
        savePlaybackProgress(force: true)
        transferMeter?.beginBackground()
        resetReceiverProbes()
        checkingReceiver = nil
        if interrupted {
            // No receiver command was sent. Do not retain a target for retry or stop a session.
            retryTarget = nil
            loadStarted = nil
            castFeedback = nil
            canRetryCast = false
            needsStatusCheck = false
            status = "TV-valget blev afbrudt. Vælg filmen og TV igen."
            return
        }
        if sentAttempt == attemptID, retryTarget != nil {
            needsStatusCheck = true
            loadStarted = nil
        }
    }

    func refreshAfterReconnect() {
        guard !castInBackground, pendingAutoCast == nil else { return }
        screenLockRead = UUID()
        if observingReturn {
            inspectTV()
        } else if lastReceiver?.attempt == attemptID || sentAttempt == attemptID || receiverTarget != nil {
            inspectTV()
        } else if pendingAutoCast == nil && retryTarget == nil {
            refreshRemote()
        }
    }

    func resetReceiverProbes() {
        probeGeneration = UUID()
        probeMisses = 0
    }

    private func statusUnavailable() {
        checkingReceiver = nil
        loadStarted = nil
        needsStatusCheck = true
        canRetryCast = true
        castFeedback = nil
        status = "TV’et svarer ikke. Filmen kan stadig spille. Tjek forbindelsen igen."
        guard let delay = CastReceiverCheck.nextProbe(misses: probeMisses) else { return }
        probeMisses += 1
        let generation = UUID()
        probeGeneration = generation
        let id = attemptID
        Task { @MainActor [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.probeGeneration == generation, self.needsStatusCheck,
                  !self.castInBackground, self.attemptID == id else { return }
            self.checkReceiver(for: id)
        }
    }

    func checkReceiver(for id: UUID, timedOut: Bool = false) {
        guard !observingReturn, id == attemptID, sentAttempt == id, checkingReceiver == nil, !castInBackground else { return }
        let manager = GCKCastContext.sharedInstance().sessionManager
        guard let session = manager.currentCastSession, let client = session.remoteMediaClient else {
            statusUnavailable()
            return
        }
        let check = UUID()
        checkingReceiver = check
        needsStatusCheck = true
        loadStarted = nil
        canRetryCast = false
        castFeedback = "Tjekker afspilning på TV…"
        Task { @MainActor [weak self] in
            let verified: Bool
            do { try await FilmStatusCheck().verify(client); verified = true }
            catch { verified = false }
            guard let self, self.attemptID == id, self.checkingReceiver == check else { return }
            self.checkingReceiver = nil
            guard manager.currentCastSession === session, session.remoteMediaClient === client else {
                self.statusUnavailable()
                return
            }
            let media = client.mediaStatus
            let tags = media?.mediaInformation?.customData as? [String: String]
            let reported = tags?["fadedaiAttempt"].flatMap(UUID.init(uuidString:))
            let state: CastReceiverCheck.State
            if media?.playerState == .playing || media?.playerState == .paused { state = .active }
            else if media?.playerState == .buffering { state = .buffering }
            else if media?.playerState == .idle && media?.idleReason == .error { state = .error }
            else if media?.playerState == .idle && media?.idleReason == .finished { state = .finished }
            else if media == nil || media?.playerState == .idle { state = .stopped }
            else { state = .unknown }
            self.needsStatusCheck = false
            if verified, state != .unknown, state != .buffering { self.resetReceiverProbes() }
            self.castFeedback = nil
            switch CastReceiverCheck.result(expected: id, reported: reported, state: state, verified: verified, timedOut: timedOut) {
            case .keep:
                self.refreshRemote()
            case .release:
                if reported == id, state == .finished, let video = self.retryTarget?.video {
                    self.endPhoneRelay(success: true)
                    self.clearResume(for: video)
                }
                self.cancelCastRecovery()
                self.refreshRemote()
            case .stopped:
                self.endPhoneRelay()
                self.sentAttempt = nil
                self.canRetryCast = true
                self.status = "TV’et afspiller ikke længere filmen. Du kan selv starte den igen."
                self.filmLaunch.refresh()
            case .mayRecover:
                self.recoverCast(id)
            case .checkAgain:
                self.statusUnavailable()
            }
        }
    }

    private func prepareRoutes(for video: VideoCandidate) {
        pcSwitchID = nil
        pcSwitchFailure = nil
        retryCount = 0
        directAttemptOnly = castDelivery == .direct
        let routes = CastMediaRoute.order(page: URL(string: video.pageURL), browserPage: browser.webView.url,
                                          hasPC: pcRelay != nil || pcRelayWithContext != nil, delivery: castDelivery)
        mediaRoute = routes[0]
        remainingRoutes = Array(routes.dropFirst())
    }

    func retryCast() {
        if observingReturn {
            inspectTV(useCurrent: true)
            return
        }
        resetReceiverProbes()
        if needsStatusCheck {
            let context = GCKCastContext.sharedInstance()
            if context.sessionManager.currentCastSession == nil { context.presentCastDialog() }
            else { checkReceiver(for: attemptID) }
            return
        }
        guard let target = retryTarget else { return }
        var preferences = castLoadPreferences
        preferences.autoplay = true
        preferences.keepVolume = true
        prepareRoutes(for: target.video)
        startCast(target.video, initialPosition: target.position, preferences: preferences)
    }

    func recoverCast(_ id: UUID) {
        guard !observingReturn, id == attemptID, let target = retryTarget, !castInBackground else { return }
        castBackground.stop()
        endPhoneRelay()
        checkingReceiver = nil
        needsStatusCheck = false
        if !remainingRoutes.isEmpty {
            mediaRoute = remainingRoutes.removeFirst()
            switch mediaRoute {
            case .direct: addDiagnostic("Prøver at lade TV’et hente filmen direkte.")
            case .pc: addDiagnostic("Prøver at lade PC’en levere filmen.")
            case .phone: addDiagnostic("TV og PC kunne ikke afspille kilden. Prøver via iPhone.")
            }
            startCast(target.video, initialPosition: target.position, preferences: castLoadPreferences)
            return
        }
        loadStarted = nil
        attemptID = UUID()
        let retryID = attemptID
        guard !directAttemptOnly, retryCount < 2, GCKCastContext.sharedInstance().sessionManager.currentCastSession != nil else {
            castFeedback = nil
            canRetryCast = true
            status = directAttemptOnly ? "TV’et kunne ikke starte direkte." : "Afspilningen kunne ikke fortsætte."
            return
        }
        retryCount += 1
        castFeedback = "Prøver igen…"
        addDiagnostic("Automatisk Cast-genforsøg \(retryCount) af 2.")
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(retryCount)) {
            guard !self.castInBackground, self.attemptID == retryID else { return }
            self.startCast(target.video, initialPosition: target.position, preferences: self.castLoadPreferences)
        }
    }

    func cancelCastRecovery() {
        castBackground.stop()
        resetReceiverProbes()
        endPhoneRelay()
        pcSwitchID = nil
        pcSwitchFailure = nil
        attemptID = UUID()
        retryTarget = nil
        sentAttempt = nil
        checkingReceiver = nil
        needsStatusCheck = false
        directAttemptOnly = false
        castLoadPreferences = CastLoadPreferences()
        tvChoice.pending = nil
        loadStarted = nil
        castFeedback = nil
        canRetryCast = false
    }

    func videoConfirmed(by receiverAttempt: UUID) -> VideoCandidate? {
        if receiverAttempt == attemptID, let retryTarget { return retryTarget.video }
        return recentCasts.first { $0.receiverAttempt == receiverAttempt }?.video
    }

    func commitPCSwitch(video: VideoCandidate, relay: URL, session: GCKCastSession, formats: HLSFormats?,
                        position: Double, preferences: CastLoadPreferences) {
        castBackground.stop()
        endPhoneRelay()
        attemptID = UUID()
        castLoadPreferences = preferences
        retryTarget = (video, position)
        directAttemptOnly = false
        checkingReceiver = nil
        needsStatusCheck = false
        remainingRoutes = [.phone]
        retryCount = 0
        receiverErrorLogged = false
        mediaRoute = .pc
        castFeedback = "Skifter til PC…"
        load(video, from: relay, on: session, hlsFormats: formats, initialPosition: position)
    }

    override init() {
        super.init()
        castDelivery = restore(CastDelivery.self, key: "castDelivery")
            ?? (restore(Bool.self, key: "directCastOnly") == true ? .direct : .automatic)
        queue = restore([VideoCandidate].self, key: "queue") ?? []
        bookmarks = restore([BrowserLink].self, key: "bookmarks") ?? [BrowserLink(title: "FMHY Video", url: "https://fmhy.net/video")]
        history = restore([BrowserLink].self, key: "history") ?? []
        diagnostics = restore([String].self, key: "streamDiagnostics") ?? []
        resumePositions = restore([String: Double].self, key: "resumePositions") ?? [:]
        recentCasts = restore([RecentCast].self, key: "recentCasts") ?? []
        if !UserDefaults.standard.bool(forKey: "castbrowser.fmhyStarterBookmarksV1") {
            let starters = [
                BrowserLink(title: "Movy", url: "https://www.movy.sx/"),
                BrowserLink(title: "Cinejoy", url: "https://cinejoy.pk/"),
                BrowserLink(title: "PopcornMovies", url: "https://popcornmovies.ac/"),
                BrowserLink(title: "7Movies", url: "https://7movies.ac/"),
                BrowserLink(title: "Atlantic", url: "https://atlantic.st/"),
                BrowserLink(title: "P-Stream Forks", url: "https://fmhy.net/video#p-stream-forks")
            ]
            for link in starters where !bookmarks.contains(where: { $0.url.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == link.url.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }) {
                bookmarks.append(link)
            }
            persist(bookmarks, key: "bookmarks")
            UserDefaults.standard.set(true, forKey: "castbrowser.fmhyStarterBookmarksV1")
        }
        browser.onVideo = { [weak self] video in self?.receive(video) }
        browser.onPageStarted = { [weak self] in self?.clearPageVideos() }
        browser.onPageLoaded = { [weak self] url, title in self?.recordPage(url: url, title: title) }
    }

    func openHome() {
        guard browser.webView.url == nil else { return }
        browser.load("https://fmhy.net/video")
    }

    func receive(_ video: VideoCandidate) {
        checkAudioTrack(video)
        if let index = videos.firstIndex(where: { $0.url == video.url }) {
            let current = videos[index]
            videos[index] = VideoCandidate(url: current.url, mime: current.mime.isEmpty ? video.mime : current.mime,
                                           title: current.title, pageTitle: current.pageTitle, pageURL: current.pageURL,
                                           poster: current.poster ?? video.poster, duration: max(current.duration, video.duration),
                                           isDirect: current.isDirect || video.isDirect,
                                           subtitles: current.subtitles.isEmpty ? video.subtitles : current.subtitles,
                                           isHLSMaster: current.isHLSMaster == true || video.isHLSMaster == true,
                                           hasAudioTrack: current.hasAudioTrack == true || video.hasAudioTrack == true)
            return
        }
        guard !lastScanned.contains(video.url) else { return }
        lastScanned.insert(video.url)
        videos.insert(video, at: 0)
        if videos.count > 100 { videos.removeLast(videos.count - 100) }
        status = "Fandt video på siden."
    }

    func clearPageVideos() {
        scanGeneration = UUID()
        videos.removeAll()
        lastScanned.removeAll()
        verifiedAudioURLs.removeAll()
        audioProbes.removeAll()
    }

    func addBookmark() {
        guard let url = browser.webView.url?.absoluteString else { return }
        let bookmark = BrowserLink(title: browser.webView.title?.trimmedOr("Bogmærke") ?? "Bogmærke", url: url)
        bookmarks.removeAll { $0.url == url }
        bookmarks.insert(bookmark, at: 0)
    }

    func removeBookmark(_ bookmark: BrowserLink) { bookmarks.removeAll { $0.id == bookmark.id } }
    func open(_ link: BrowserLink) { selectedTab = .browser; browser.load(link.url) }

    func searchOrLoad(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        if let url = URL(string: value), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            browser.load(value)
        } else if value.contains(".") && !value.contains(" "), let url = URL(string: "https://" + value) {
            browser.load(url.absoluteString)
        } else if let query = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            browser.load("https://www.google.com/search?q=" + query)
        }
    }

    func recordPage(url: URL?, title: String?) {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        let item = BrowserLink(title: title?.trimmedOr(url.host ?? "Website") ?? (url.host ?? "Website"), url: url.absoluteString)
        history.removeAll { $0.url == item.url }
        history.insert(item, at: 0)
        if history.count > 50 { history.removeLast(history.count - 50) }
    }

    func addToQueue(_ video: VideoCandidate) {
        guard video.isDirect else { return }
        if !queue.contains(where: { $0.url == video.url }) { queue.append(video) }
    }

    func removeFromQueue(at offsets: IndexSet) { queue.remove(atOffsets: offsets) }
    func moveInQueue(from source: IndexSet, to destination: Int) { queue.move(fromOffsets: source, toOffset: destination) }
    func clearQueue() { queue.removeAll() }

    /// Settings deletion: browser history and the recent-cast list only.
    /// Bookmarks, queue and resume positions are untouched. `history`
    /// persists itself via didSet; `recentCasts` is persisted explicitly,
    /// mirroring `rememberSuccessfulCast`.
    func clearHistoryAndRecentCasts() {
        history.removeAll()
        selectedResumeID = nil
        recentCasts.removeAll()
        persist(recentCasts, key: "recentCasts")
    }

    /// Settings deletion: saved resume positions only. The in-memory
    /// checkpoint is dropped too, so the position is not saved again
    /// on the next progress update.
    func clearResumePositions() {
        selectedResumeID = nil
        resumePositions.removeAll()
        persist(resumePositions, key: "resumePositions")
        confirmedPlayback = nil
        lastPersistedProgressKey = nil
        lastPersistedProgressPosition = 0
    }

    /// Capture the receiver shown to the user. A device picker only selects
    /// the device. It never schedules a cast on some later connection.
    var resumeReceiver: ObjectIdentifier? {
        guard hasSession, let session = GCKCastContext.sharedInstance().sessionManager.currentCastSession,
              session.remoteMediaClient != nil else { return nil }
        return ObjectIdentifier(session)
    }

    func castRecent(_ item: RecentCast, position expected: Double?, receiver: ObjectIdentifier?) {
        guard pendingAutoCast == nil, !canRetryCast, castFeedback == nil, !needsStatusCheck,
              recentCasts.contains(where: { $0.id == item.id && $0.video == item.video && $0.castAt == item.castAt }),
              savedCastPosition(for: item.video) == expected else {
            status = "Afspilningen har ændret sig. Vælg filmen igen."
            return
        }
        guard let receiver, resumeReceiver == receiver else {
            if expected != nil { selectedResumeID = item.id }
            let context = GCKCastContext.sharedInstance()
            context.discoveryManager.startDiscovery()
            context.presentCastDialog()
            return
        }
        selectedResumeID = nil
        cancelResumePrompt()
        prepareRoutes(for: item.video)
        let position = expected ?? 0
        startCast(item.video, initialPosition: position, preferences: .init(keepVolume: position > 0))
    }

    var lastResumableCast: (item: RecentCast, position: Double)? {
        if let selectedResumeID, let selected = recentCasts.first(where: { $0.id == selectedResumeID }),
           let position = savedCastPosition(for: selected.video) { return (selected, position) }
        for item in recentCasts {
            if let position = savedCastPosition(for: item.video) { return (item, position) }
        }
        return nil
    }

    private func rememberSuccessfulCast() {
        guard recordedRecentAttempt != attemptID, let target = retryTarget else { return }
        recordedRecentAttempt = attemptID
        selectedResumeID = nil
        let item = RecentCast(video: target.video, castAt: Date(), receiverAttempt: attemptID)
        recentCasts.removeAll { $0.id == item.id }
        recentCasts.insert(item, at: 0)
        recentCasts = Array(recentCasts.prefix(10))
        persist(recentCasts, key: "recentCasts")
    }

    func cast(_ video: VideoCandidate) {
        currentAttemptIsPlaying = false
        guard video.isDirect, let mediaURL = URL(string: video.url), ["http", "https"].contains(mediaURL.scheme?.lowercased() ?? "") else {
            status = "Denne afspiller har ikke et direkte videolink, der kan sendes til Chromecast."
            return
        }
        if let saved = savedCastPosition(for: video) {
            resumePromptVideo = video
            resumePromptPosition = saved
            return
        }
        prepareRoutes(for: video)
        startCast(video, initialPosition: 0)
    }

    func chooseResume(continueFromSaved: Bool) {
        guard let video = resumePromptVideo else { return }
        let position = continueFromSaved ? resumePromptPosition : 0
        if !continueFromSaved { clearResume(for: video) }
        resumePromptVideo = nil
        resumePromptPosition = 0
        prepareRoutes(for: video)
        startCast(video, initialPosition: position, preferences: .init(keepVolume: position > 0))
    }

    func cancelResumePrompt() {
        resumePromptVideo = nil
        resumePromptPosition = 0
    }

    func castNextQueued() {
        guard let next = queue.first else { status = "Køen er tom."; return }
        queue.removeFirst()
        cast(next)
    }

    func refreshRemote(tick: Date? = nil) {
        guard !castInBackground, checkingReceiver == nil else { return }
        if pendingAutoCast != nil, UIApplication.shared.applicationState != .active { return }
        if observingReturn {
            guard returnRequest == nil, let stamp = returnTime else { return }
            if !returnConfirmed || filmFrame?.position != returnPosition || Date().timeIntervalSince(stamp) >= 30 {
                readTVStatus()
            }
            return
        }
        currentAttemptIsPlaying = false
        defer { filmLaunch.refresh() }
        let session = GCKCastContext.sharedInstance().sessionManager.currentCastSession
        let connectedNow = !hasSession && session != nil
        hasSession = session != nil
        deviceName = session?.device.friendlyName
        if needsStatusCheck {
            if connectedNow { checkReceiver(for: attemptID) }
            return
        }
        if let choice = tvChoice.pending, CastReceiverCheck.pendingExpired(since: choice.created, now: Date()) {
            tvChoice.pending = nil
            castFeedback = nil
            canRetryCast = retryTarget != nil
            status = "Valget af TV udløb. Vælg filmen igen, når du er klar."
        }
        if let session {
            if pendingAutoCast != nil {
                guard let choice = tvChoice.take(attempt: attemptID, tick: tick, now: Date()) else { return }
                startCast(choice.video, initialPosition: choice.position, preferences: castLoadPreferences)
                return
            }
            receiverVolume = Double(session.currentDeviceVolume)
            receiverMuted = session.currentDeviceMuted
            if let client = session.remoteMediaClient, let media = client.mediaStatus {
                hasSubtitleTracks = media.mediaInformation?.mediaTracks?.contains(where: { $0.type == .text }) ?? false
                let receivedAttempt = ((media.mediaInformation?.customData as? [String: String])?["fadedaiAttempt"])
                    .flatMap(UUID.init(uuidString:))
                let matchesAttempt = retryTarget == nil || receivedAttempt == attemptID
                if transferMeter != nil, loadStarted == nil, !matchesAttempt,
                   media.playerState == .playing || media.playerState == .paused {
                    endPhoneRelay()
                }
                isPlaying = media.playerState == .playing
                let confirmedState = isPlaying || media.playerState == .paused
                if confirmedState, matchesAttempt, let target = receiverTarget,
                   lastReceiver?.attempt != attemptID { lastReceiver = (attemptID, target) }
                currentAttemptIsPlaying = retryTarget != nil && receivedAttempt == attemptID && isPlaying
                if matchesAttempt, confirmedState, let target = retryTarget,
                   media.mediaInformation?.metadata?.string(forKey: kGCKMetadataKeyTitle) == target.video.title {
                    rememberSuccessfulCast()
                }
                let title = media.mediaInformation?.metadata?.string(forKey: kGCKMetadataKeyTitle)
                let verifiedVideo = media.adBreakStatus == nil && matchesAttempt
                    ? receivedAttempt.flatMap(videoConfirmed(by:)).flatMap { $0.title == title ? $0 : nil } : nil
                recordPlaybackPosition(reported: media.streamPosition,
                                       estimate: isPlaying ? client.approximateStreamPosition() : nil,
                                       duration: media.mediaInformation?.streamDuration ?? 0,
                                       confirmedTarget: confirmedState && verifiedVideo != nil && receivedAttempt == attemptID)
                if let verifiedVideo {
                    if confirmedState, let position = CastResumePoint.confirmedTime(media.streamPosition, duration: playbackDuration) {
                        confirmedPlayback = (verifiedVideo, position, playbackDuration)
                        savePlaybackProgress()
                    } else if media.playerState == .idle, media.idleReason == .finished {
                        endPhoneRelay(success: true)
                        clearResume(for: verifiedVideo)
                    }
                }
                if matchesAttempt && confirmedState {
                    if loadStarted != nil || castFeedback == "Bufferer…" || castFeedback == "Forbinder til TV…" { castFeedback = nil }
                    loadStarted = nil
                    if receivedAttempt == attemptID {
                        canRetryCast = false
                        castLoadPreferences.autoplay = isPlaying
                        castLoadPreferences.keepVolume = true
                        if verifiedVideo != nil { restorePreferredTracks(client, media: media) }
                    }
                } else if matchesAttempt && media.playerState == .buffering {
                    if receivedAttempt == sentAttempt, sentAttempt == attemptID, loadStarted == nil { loadStarted = Date() }
                    castFeedback = "Bufferer…"
                }
                if receivedAttempt == sentAttempt, sentAttempt == attemptID, media.playerState == .idle,
                   media.idleReason != .error, loadStarted == nil, !canRetryCast {
                    endPhoneRelay(success: media.idleReason == .finished)
                    sentAttempt = nil
                    castFeedback = nil
                    if media.idleReason == .finished { retryTarget = nil }
                }
                if matchesAttempt && media.playerState == .idle && media.idleReason == .error {
                    if !receiverErrorLogged && sentAttempt == attemptID && castFeedback != "Prøver igen…" && (loadStarted.map { Date().timeIntervalSince($0) > 2 } ?? true) {
                        receiverErrorLogged = true
                        let contentType = media.mediaInformation?.contentType ?? "ukendt"
                        addDiagnostic("Chromecast afspilningsfejl: idleReason=\(String(describing: media.idleReason)), playerState=\(String(describing: media.playerState)), contentType=\(contentType).")
                        recoverCast(attemptID)
                    }
                }
                if let title = media.mediaInformation?.metadata?.string(forKey: kGCKMetadataKeyTitle), !title.isEmpty {
                    nowPlayingTitle = title
                }
            }
            if let started = loadStarted, Date().timeIntervalSince(started) > 45 {
                addDiagnostic("TV’et bekræftede ikke afspilningen inden for 45 sekunder.")
                if sentAttempt == attemptID { checkReceiver(for: attemptID, timedOut: true) }
                else { recoverCast(attemptID) }
            }
        } else {
            savePlaybackProgress(force: true)
            if retryTarget != nil && pendingAutoCast == nil && !canRetryCast {
                loadStarted = nil
                castFeedback = nil
                canRetryCast = true
                if sentAttempt == attemptID { statusUnavailable() }
                else { status = "Forbindelsen til TV’et blev afbrudt." }
            }
            receiverMuted = false
            hasSubtitleTracks = false
            isPlaying = false
            playbackPosition = 0
            playbackDuration = 0
        }
    }

    func recordPlaybackPosition(reported: Double, estimate: Double?, duration: Double, confirmedTarget: Bool) {
        playbackDuration = duration.isFinite ? max(0, duration) : 0
        let advancing = estimate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let time = advancing ?? reported
        guard time.isFinite, time >= 0 else { return }
        playbackPosition = playbackDuration > 0 ? min(time, playbackDuration) : time
        if confirmedTarget, let target = retryTarget,
           let confirmed = CastResumePoint.confirmedTime(reported, duration: playbackDuration) {
            retryTarget = (target.video, confirmed)
        }
    }

    private func legacyResumeKey(for title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func resumeKey(for video: VideoCandidate) -> String? {
        CastResumePoint.identity(title: video.title, page: video.pageURL, media: video.url)
    }

    func savedCastPosition(for video: VideoCandidate) -> Double? {
        guard let key = resumeKey(for: video) else { return nil }
        if let saved = resumePositions[key] { return CastResumePoint.savedTime(saved, duration: video.duration) }
        let legacy = legacyResumeKey(for: video.title)
        let candidates = recentCasts.filter { legacyResumeKey(for: $0.video.title) == legacy }
        guard candidates.count == 1, resumeKey(for: candidates[0].video) == key else { return nil }
        return CastResumePoint.savedTime(resumePositions[legacy], duration: video.duration)
    }

    /// Plan 11 (Film #21): "Start forfra" pr. titel i fortsæt-rækken bruger
    /// samme oprydning som de interne flows, så den er åbnet for UI'et.
    func clearResume(for video: VideoCandidate) {
        var changed = false
        if let key = resumeKey(for: video) {
            changed = resumePositions.removeValue(forKey: key) != nil
            if lastPersistedProgressKey == key { lastPersistedProgressKey = nil }
            if let confirmedPlayback, resumeKey(for: confirmedPlayback.video) == key {
                self.confirmedPlayback = nil
            }
        }
        if resumePositions.removeValue(forKey: legacyResumeKey(for: video.title)) != nil || changed {
            persist(resumePositions, key: "resumePositions")
        }
    }

    func savePlaybackProgress(force: Bool = false) {
        guard let checkpoint = confirmedPlayback, let key = resumeKey(for: checkpoint.video) else { return }
        guard let position = CastResumePoint.savedTime(checkpoint.position, duration: checkpoint.duration) else {
            let old = resumePositions.removeValue(forKey: key)
            let legacy = resumePositions.removeValue(forKey: legacyResumeKey(for: checkpoint.video.title))
            if old != nil || legacy != nil { persist(resumePositions, key: "resumePositions") }
            if lastPersistedProgressKey == key { lastPersistedProgressKey = nil }
            return
        }
        guard resumePositions[key] != position else { return }
        if !force, lastPersistedProgressKey == key,
           abs(position - lastPersistedProgressPosition) < 5 { return }
        resumePositions[key] = position
        resumePositions.removeValue(forKey: legacyResumeKey(for: checkpoint.video.title))
        persist(resumePositions, key: "resumePositions")
        lastPersistedProgressKey = key
        lastPersistedProgressPosition = position
    }

    private func restorePreferredTracks(_ client: GCKRemoteMediaClient, media: GCKMediaStatus) {
        guard restoredTrackAttempt != attemptID, castLoadPreferences.hasTrackPreferences,
              let tracks = media.mediaInformation?.mediaTracks?.compactMap(CastTrack.init),
              !tracks.isEmpty else { return }
        let active = media.activeTrackIDs?.map(\.intValue) ?? []
        let preferred = castLoadPreferences.trackIDs(in: tracks, active: active)
        restoredTrackAttempt = attemptID
        if Set(active) != Set(preferred) {
            _ = client.setActiveTrackIDs(preferred.map { NSNumber(value: $0) })
        }
    }

    func addDiagnostic(_ message: String) {
        status = message
        let entry = "\(Date.now.formatted(date: .omitted, time: .shortened))  \(message)"
        diagnostics.insert(entry, at: 0)
        if diagnostics.count > 80 { diagnostics.removeLast(diagnostics.count - 80) }
    }

    func hlsAudioFormatName(_ rawValue: Int) -> String {
        switch rawValue {
        case 1: return "AAC"
        case 2: return "AC3"
        case 3: return "MP3"
        case 4: return "TS"
        case 5: return "TS_AAC"
        case 6: return "E_AC3"
        case 7: return "FMP4"
        default: return "ukendt"
        }
    }

    func hlsVideoFormatName(_ rawValue: Int) -> String {
        switch rawValue {
        case 1: return "MPEG2_TS"
        case 2: return "FMP4"
        default: return "ukendt"
        }
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: "castbrowser." + key)
    }
    private func restore<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: "castbrowser." + key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

struct CastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> GCKUICastButton {
        let button = GCKUICastButton(frame: .zero)
        updateUIView(button, context: context)
        return button
    }
    func updateUIView(_ uiView: GCKUICastButton, context: Context) {
        let scheme = context.environment.colorScheme
        uiView.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        uiView.tintColor = UIColor(Style.accent.color(in: scheme))
    }
}

final class CastRequestStatus: NSObject, GCKRequestDelegate {
    static let shared = CastRequestStatus()
    var onComplete: (() -> Void)?
    var onFailure: ((GCKError) -> Void)?
    var onAbort: (() -> Void)?
    func request(_ request: GCKRequest, didAbortWith reason: GCKRequestAbortReason) { onAbort?() }
    func requestDidComplete(_ request: GCKRequest) { onComplete?() }
    func request(_ request: GCKRequest, didFailWithError error: GCKError) { onFailure?(error) }
}

extension String {
    func trimmedOr(_ fallback: String) -> String { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension Double {
    var clockString: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let seconds = Int(self.rounded())
        return seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60) : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct CastReturnTarget {
    let token: UUID
    let source: FilmReceiverFrame.Source
    let route: CastMediaRoute

    func matches(_ other: Self?) -> Bool {
        guard let other else { return false }
        return token == other.token && route == other.route && source.matchesCastReceiver(other.source)
    }
}

/// A picker authorizes one handoff during the same foreground attempt.
struct CastTVChoice<Video> {
    struct Pending {
        let video: Video
        let position: Double
        let attempt: UUID
        let created: Date
    }
    var pending: Pending?

    mutating func take(attempt: UUID, tick: Date?, now: Date) -> Pending? {
        guard let choice = pending, choice.attempt == attempt,
              (tick ?? now) >= choice.created,
              !CastReceiverCheck.pendingExpired(since: choice.created, now: now) else { return nil }
        pending = nil
        return choice
    }

    mutating func interrupt(attempt: inout UUID, sent: UUID?, preparing: Bool) -> Bool {
        let waiting = pending?.attempt == attempt
        pending = nil
        guard sent != attempt, waiting || preparing else { return false }
        // Invalidate callbacks even if the timer already handed off to format probing.
        attempt = UUID()
        return true
    }
}
