import Foundation
import GoogleCast
import UIKit

extension CastAppModel {
    var confirmedMediaRoute: CastMediaRoute? {
        guard let media = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus,
              media.playerState == .playing || media.playerState == .paused || media.playerState == .buffering,
              let tags = media.mediaInformation?.customData as? [String: String],
              let route = tags["fadedaiRoute"] else { return nil }
        return CastMediaRoute(rawValue: route)
    }

    var playbackRouteTitle: String? {
        if let route = confirmedMediaRoute { return route.title }
        if castFeedback != nil, retryTarget != nil { return "Klargør · " + mediaRoute.title }
        return hasActiveMedia ? "Ukendt rute på TV" : nil
    }

    var retryPlaybackTitle: String {
        if needsStatusCheck { return "Tjek TV igen" }
        if let position = retryTarget?.position, position.isFinite, position > 0 {
            return "Genoptag fra " + position.clockString
        }
        return "Prøv afspilning igen"
    }

    var canControlConfirmedPlayback: Bool {
        guard !castInBackground, returnConfirmed, castFeedback == nil, !canRetryCast, !needsStatusCheck,
              let media = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus
        else { return false }
        return media.playerState == .playing || media.playerState == .paused
    }

    var needsPhoneAwake: Bool {
        guard hasSession, transferState != .running else { return false }
        let media = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus
        let route = (media?.mediaInformation?.customData as? [String: String])?["fadedaiRoute"]
        return (route == "phone" && (media?.playerState == .playing || media?.playerState == .buffering))
            || (mediaRoute == .phone && castFeedback != nil)
    }

    var directCastConfirmed: Bool { canControlConfirmedPlayback && confirmedMediaRoute == .direct }

    var screenOffMessage: String {
        if needsStatusCheck { return "Afventer bekræftelse fra TV’et. Filmen kan stadig spille." }
        if canRetryCast { return "Afspilningen er ikke bekræftet. Vent med at låse iPhone." }
        guard hasActiveMedia else { return "Start en film for at se, om skærmen kan slukkes." }
        guard castFeedback == nil, !canRetryCast,
              let media = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus,
              media.playerState == .playing || media.playerState == .paused else {
            return "Vent, til TV’et er begyndt at afspille, før du slukker skærmen."
        }
        if confirmedMediaRoute == .phone, let relayMessage { return relayMessage }
        return confirmedMediaRoute?.backgroundGuidance
            ?? "TV’et oplyser ikke ruten. Lad FadedAI være åben for at undgå en afbrydelse."
    }

    func togglePlayback() {
        guard canControlConfirmedPlayback,
              let client = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient else { return }
        invalidateTVRead()
        if isPlaying {
            savePlaybackProgress(force: true)
            _ = client.pause()
        } else {
            _ = client.play()
        }
        refreshRemote()
    }
    func stopPlayback() {
        guard returnConfirmed else { return }
        cancelCastRecovery()
        savePlaybackProgress(force: true)
        _ = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.stop()
        refreshRemote()
    }
    func seek(to value: Double) {
        guard canControlConfirmedPlayback, value.isFinite, value >= 0 else { return }
        let target = playbackDuration > 0 ? min(value, playbackDuration) : value
        guard let client = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient else { return }
        invalidateTVRead()
        CastLibraryBridge.requestedSeek(to: target)
        _ = client.seek(toTimeInterval: target)
    }
    func setVolume(_ value: Double) {
        guard returnConfirmed else { return }
        _ = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.setDeviceVolume(Float(value))
        receiverVolume = value
    }
    func toggleSubtitles() {
        guard returnConfirmed else { return }
        guard let client = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient,
              let media = client.mediaStatus,
              let tracks = media.mediaInformation?.mediaTracks else {
            status = "Denne stream indeholder ingen Cast-undertekster."
            return
        }
        let textTrackIDs = tracks.filter { $0.type == .text }.map { NSNumber(value: $0.identifier) }
        guard let selection = CastSubtitleSelection.toggled(active: media.activeTrackIDs ?? [], availableText: textTrackIDs) else {
            status = "Denne stream indeholder ingen Cast-undertekster."
            return
        }
        _ = client.setActiveTrackIDs(selection.ids)
        status = selection.isOn ? "Undertekster slået til." : "Undertekster slået fra."
    }

    private var receiverMediaStatus: GCKMediaStatus? {
        GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus
    }

    var availableTextTracks: [GCKMediaTrack] {
        (receiverMediaStatus?.mediaInformation?.mediaTracks ?? []).filter { $0.type == .text }
    }

    var availableAudioTracks: [GCKMediaTrack] {
        (receiverMediaStatus?.mediaInformation?.mediaTracks ?? []).filter { $0.type == .audio }
    }

    var activeTextTrackID: Int? {
        guard let media = receiverMediaStatus,
              let tracks = media.mediaInformation?.mediaTracks else { return nil }
        let textIDs = Set(tracks.filter { $0.type == .text }.map(\.identifier))
        return (media.activeTrackIDs ?? []).map(\.intValue).first { textIDs.contains($0) }
    }

    var activeAudioTrackID: Int? {
        guard let media = receiverMediaStatus,
              let tracks = media.mediaInformation?.mediaTracks else { return nil }
        let audioIDs = Set(tracks.filter { $0.type == .audio }.map(\.identifier))
        return (media.activeTrackIDs ?? []).map(\.intValue).first { audioIDs.contains($0) }
    }

    func trackLabel(_ track: GCKMediaTrack) -> String {
        let parts = [track.name, track.languageCode]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "Spor \(track.identifier)" : parts.joined(separator: " · ")
    }

    /// Replaces only the active text track; active audio track IDs are preserved.
    func selectTextTrack(id: Int?) {
        guard returnConfirmed else { return }
        guard let client = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient,
              let media = client.mediaStatus,
              let tracks = media.mediaInformation?.mediaTracks else {
            status = "Denne stream indeholder ingen Cast-undertekster."
            return
        }
        let textIDs = Set(tracks.filter { $0.type == .text }.map(\.identifier))
        if let id, !textIDs.contains(id) {
            status = "Undertekstsporet findes ikke længere."
            return
        }
        var next = (media.activeTrackIDs ?? []).map(\.intValue).filter { !textIDs.contains($0) }
        if let id { next.append(id) }
        _ = client.setActiveTrackIDs(next.map { NSNumber(value: $0) })
        status = id == nil ? "Undertekster slået fra." : "Undertekster valgt."
    }

    /// Replaces only the active audio track; active text track IDs are preserved.
    func selectAudioTrack(id: Int) {
        guard returnConfirmed else { return }
        guard let client = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient,
              let media = client.mediaStatus,
              let tracks = media.mediaInformation?.mediaTracks else {
            status = "Denne stream indeholder ingen Cast-lydspor."
            return
        }
        let audioIDs = Set(tracks.filter { $0.type == .audio }.map(\.identifier))
        guard audioIDs.contains(id) else {
            status = "Lydsporet findes ikke længere."
            return
        }
        var next = (media.activeTrackIDs ?? []).map(\.intValue).filter { !audioIDs.contains($0) }
        next.append(id)
        _ = client.setActiveTrackIDs(next.map { NSNumber(value: $0) })
        status = "Lydspor valgt."
    }

    var hasActiveMedia: Bool {
        if observingReturn && !returnConfirmed { return false }
        guard hasSession else { return false }
        let state = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus?.playerState
        return state == .playing || state == .paused || state == .buffering || castFeedback != nil
    }

    var connectionTitle: String {
        if observingReturn && !returnConfirmed { return "Tjek TV" }
        if !hasSession { return "Forbind til TV" }
        return hasActiveMedia ? (isPlaying ? "Afspiller på TV" : "Forbundet til afspilleren") : "TV forbundet"
    }

    var playbackMessage: String {
        if observingReturn && !returnConfirmed { return castFeedback ?? status }
        if let feedback = castFeedback { return feedback }
        if canRetryCast {
            if needsStatusCheck { return "Forbindelsen er usikker. Tjek TV’et uden at starte filmen igen." }
            if directAttemptOnly && castDelivery == .direct {
                return "TV’et kunne ikke starte direkte. Prøv en anden kilde, eller vælg “Via iPhone” og prøv igen."
            }
            return status
        }
        if !hasSession { return "Vælg din Chromecast på samme Wi-Fi." }
        if isPlaying { return "Afspiller på " + (deviceName ?? "Chromecast") }
        if hasActiveMedia && playbackDuration > 0 { return "Afspilningen er sat på pause." }
        return "Vælg en video i browseren for at starte."
    }

    func toggleMute() {
        guard returnConfirmed else { return }
        guard let session = GCKCastContext.sharedInstance().sessionManager.currentCastSession else { return }
        _ = session.setDeviceMuted(!receiverMuted)
        receiverMuted.toggle()
    }

    func saveFavorite(title: String, address: String) -> Bool {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = input.contains("://") ? input : "https://" + input
        guard let url = URL(string: normalized), let host = url.host, !host.isEmpty,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil else { return false }
        let link = BrowserLink(title: title.trimmedOr(host), url: url.absoluteString)
        bookmarks.removeAll { $0.url == link.url }
        bookmarks.insert(link, at: 0)
        return true
    }

    func prepareDirectDiagnostics() {
        savePlaybackProgress(force: true)
        cancelCastRecovery()
    }

    func endSession() {
        guard returnConfirmed else { return }
        cancelCastRecovery()
        savePlaybackProgress(force: true)
        GCKCastContext.sharedInstance().sessionManager.endSession()
    }

    /// The original upstream URL from the latest cast, never the iPhone proxy address.
    var directDiagnosticSourceURL: URL? {
        guard let retryTarget, let url = URL(string: retryTarget.video.url),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    var canRun404Test: Bool { retryTarget != nil && !is404TestRunning }

    /// Compares the same active upstream master URL with and without the proxy's
    /// browser context. No URL query, cookie, token or header value is copied.
    func copy404Test() {
        guard !is404TestRunning, let target = retryTarget,
              let sourceURL = URL(string: target.video.url),
              ["http", "https"].contains(sourceURL.scheme?.lowercased() ?? "") else {
            copy404TestMessage = "Start en video først, og prøv igen."
            return
        }
        is404TestRunning = true
        copy404TestMessage = "Tester den aktuelle videokilde…"
        Task {
            let contextRequest = await PhoneStreamProxy.shared.diagnosticRequest(for: sourceURL)
            var report = [
                "WEB CAST 404-TEST",
                "Kilde: \(sourceURL.host ?? "ukendt") / .\(sourceURL.pathExtension.lowercased()) (sti og query skjult)",
                "Samme URL og iPhone-netværk i alle forsøg. Testen beviser ikke adgang fra Chromecast eller en ekstern server."
            ]
            if let contextRequest {
                report.append(await self.probe404(contextRequest, label: "MED browserkontekst (før)"))
                let headerNames = (contextRequest.allHTTPHeaderFields ?? [:]).keys.sorted()
                for name in headerNames {
                    var variant = contextRequest
                    if name.caseInsensitiveCompare("User-Agent") == .orderedSame {
                        variant.setValue("WebCastDiagnostic/1.0", forHTTPHeaderField: name)
                    } else {
                        variant.setValue(nil, forHTTPHeaderField: name)
                    }
                    let label = name.caseInsensitiveCompare("User-Agent") == .orderedSame
                        ? "MED generisk User-Agent" : "UDEN \(name)"
                    report.append(await self.probe404(variant, label: label))
                }
                report.append(await self.probe404(contextRequest, label: "MED browserkontekst (efter)"))
            } else {
                report.append("MED browserkontekst: proxyens session er ikke klar; start casting og prøv igen.")
            }
            var bare = URLRequest(url: sourceURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            bare.httpMethod = "GET"
            bare.httpShouldHandleCookies = false
            bare.setValue("WebCastDiagnostic/1.0", forHTTPHeaderField: "User-Agent")
            bare.setValue("*/*", forHTTPHeaderField: "Accept")
            bare.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            report.append(await self.probe404(bare, label: "UDEN browserkontekst"))
            await MainActor.run {
                UIPasteboard.general.string = report.joined(separator: "\n")
                self.is404TestRunning = false
                self.copy404TestMessage = "Fejllog kopieret. Indsæt teksten i din besked."
            }
        }
    }

    private func probe404(_ original: URLRequest, label: String) async -> String {
        var request = original
        request.httpShouldHandleCookies = false
        let headers = request.allHTTPHeaderFields ?? [:]
        let present = ["Cookie", "Referer", "Origin", "User-Agent"].map { name in
            "\(name)=\(headers.keys.contains { $0.caseInsensitiveCompare(name) == .orderedSame } ? "ja" : "nej")"
        }.joined(separator: ", ")
        // Ephemeral session prevents the "without" request from inheriting shared cookies.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return "\(label): Intet HTTP-svar; requestheaders: \(present)"
            }
            let mime = http.value(forHTTPHeaderField: "Content-Type") ?? "mangler"
            let declared = http.value(forHTTPHeaderField: "Content-Length") ?? "mangler"
            let magic = data.prefix(8).map { String(format: "%02X", $0) }.joined(separator: " ")
            let finalHost = http.url?.host ?? "ukendt"
            return "\(label): HTTP=\(http.statusCode); MIME=\(mime); declared=\(declared); body=\(data.count); magic=\(magic); finalHost=\(finalHost); requestheaders: \(present)"
        } catch {
            let nsError = error as NSError
            return "\(label): netværksfejl \(nsError.domain)/\(nsError.code); requestheaders: \(present)"
        }
    }

    func copyDiagnostics() {
        UIPasteboard.general.string = diagnostics.reversed().joined(separator: "\n")
        status = "Log kopieret — indsæt den i din besked."
    }
}
