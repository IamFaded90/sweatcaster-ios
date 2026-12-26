import AVFAudio
import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

// Native adaptation of Spotube's iOS playback and media-session behaviour.
// Source: team-spotube/spotube, IosMediaSession.kt and AudioPlayerQueue.kt.
@MainActor final class MusicPlayer: ObservableObject {
    static let shared = MusicPlayer()
    @Published private(set) var queue: [MusicTrack] = []
    @Published private(set) var index = 0
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published private(set) var loadingStatus = "Åbner sang…"
    @Published private(set) var position = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var repeatAll = false
    /// Plan 11 (M2): gentag den aktuelle sang ved naturlig afslutning.
    /// Gensidigt udelukkende med `repeatAll`; snapshot gemmer begge flag.
    @Published private(set) var repeatOne = false
    /// Plan 11 (M1): shuffle som tilstand. Den oprindelige kø gemmes ved
    /// første blanding, så den kan gendannes nøjagtigt, når der slås fra.
    @Published private(set) var isShuffled = false
    private var queueBeforeShuffle: [MusicTrack]?
    @Published private(set) var playlistID: UUID?
    @Published var notice: String?
    @Published private(set) var sleepUntil: Date?
    /// Runde D (04E): senest fjernede kønummer, så fjernelse kan fortrydes.
    @Published private(set) var lastRemoved: (track: MusicTrack, index: Int)?
    /// Runde D (04F): stop når det aktuelle nummer slutter.
    @Published private(set) var sleepAfterCurrentTrack = false
    /// Runde D (04F): det senest valgte sovetimer-valg huskes på enheden.
    static var rememberedSleepMinutes: Int? {
        get { let v = UserDefaults.standard.integer(forKey: "fadedai.music.sleepMinutes"); return v > 0 ? v : nil }
        set { if let newValue, newValue > 0 { UserDefaults.standard.set(newValue, forKey: "fadedai.music.sleepMinutes") } }
    }
    @Published private(set) var miniPlayerDismissed = false
    let player = AVPlayer()
    private var operation: Task<Void, Never>?
    private var loadingID: UUID?
    private var observer: Any?
    private var status: NSKeyValueObservation?
    private var completionWatch: Task<Void, Never>?
    private var notifications: [NSObjectProtocol] = []
    private var commands: [(MPRemoteCommand, Any)] = []
    private var sleep: Task<Void, Never>?
    private var restoreAt: Double?
    private var seekID: UUID?
    private var lastSavedPosition = -10.0
    private var preparedTrackID: String?
    private var preparedAt: Date?
    /// Plan 11 (K3): det aktuelle nummers cover til låseskærmen, hentet én
    /// gang pr. sang-id og genbrugt ved hver Now Playing-opdatering.
    private var nowPlayingArtwork: MPMediaItemArtwork?
    private var nowPlayingArtworkID: String?
    private var nowPlayingArtworkFetch: Task<Void, Never>?
    private var preparation: Task<URL, Error>?
    private var transitionBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var transitionID: UUID?
    @Published private var playbackIntent = MusicPlaybackIntent.paused
    var canPause: Bool { playbackIntent == .requested }
    var current: MusicTrack? { queue.indices.contains(index) ? queue[index] : nil }
    var showsMiniPlayer: Bool { current != nil && !miniPlayerDismissed }

    private init() {
        if let saved = try? MusicPlaybackSnapshot.load() {
            queue = saved.queue; index = saved.index; position = saved.resumePosition
            duration = saved.queue[saved.index].duration; repeatAll = saved.repeats; repeatOne = saved.repeatsOne; restoreAt = saved.resumePosition
            miniPlayerDismissed = saved.miniPlayerDismissed
            playlistID = saved.playlistID
        }
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let item = self.player.currentItem else { return }
                let wasPlaying = self.playing
                let previousDuration = self.duration
                let time = self.player.currentTime().seconds
                // @Published invalidates every subscriber even on equal assignment.
                // Keep the 0.5 s playback clock, only publish actual changes.
                if self.restoreAt == nil, time.isFinite, self.position != max(0, time) {
                    self.position = max(0, time)
                }
                let isPlaying = self.player.rate > 0
                if wasPlaying != isPlaying { self.playing = isPlaying }
                if isPlaying { self.finishTransition() }
                let length = item.duration.seconds
                let seconds = length.isFinite ? max(0, length) : self.current?.duration ?? 0
                if previousDuration != seconds { self.duration = seconds }
                if self.playing { self.prepareNextTrack() }
                if wasPlaying != self.playing || previousDuration != self.duration { self.updateNowPlaying() }
                if self.playing && self.restoreAt == nil && abs(self.position - self.lastSavedPosition) >= 10 { self.savePlayback() }
            }
        }
        notifications.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                                     object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let item = note.object as? AVPlayerItem else { return }
                self?.playbackDidEnd(item)
            }
        })
        notifications.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                                                                     object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
                self.pause()
                self.notice = "Lyden blev afbrudt, før sangen var færdig. Prøv sangen igen, eller vælg Næste."
            }
        })
        notifications.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                     object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor in
                guard let self else { return }
                if raw == AVAudioSession.InterruptionType.began.rawValue {
                    if self.playbackIntent.beginInterruption() { self.suspendPlayback() }
                } else if raw == AVAudioSession.InterruptionType.ended.rawValue {
                    let allowed = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
                    if self.playbackIntent.endInterruption(allowed: allowed) { self.resume() }
                }
            }
        })
        notifications.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                                     object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            if raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                Task { @MainActor in self?.pause() }
            }
        })
        configureCommands()
        notifications.append(NotificationCenter.default.addObserver(forName: Notification.Name("FadedAILocalVideoPlaying"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in if self?.canPause == true { self?.pause() } }
        })
    }

    func play(_ track: MusicTrack) { play([track]) }
    func play(_ tracks: [MusicTrack], at selected: Int = 0, playlistID: UUID? = nil) {
        guard tracks.indices.contains(selected) else { return }
        MusicHost.shared.clear()
        cancelPreparation()
        resetShuffle()
        self.playlistID = playlistID
        queue = tracks
        restoreAt = nil
        index = selected
        load()
    }
    func playMix(_ tracks: [MusicTrack], announcements: [String: String], voice: String) {
        guard !tracks.isEmpty else { return }
        MusicHost.shared.configure(announcements, voice: voice)
        playlistID = nil
        resetShuffle()
        cancelPreparation()
        restoreAt = nil; queue = tracks; index = 0; load()
    }
    /// Applying a revised mix must never reload or seek the current track.
    func replaceUpcoming(_ tracks: [MusicTrack], announcements: [String: String], voice: String) {
        guard current != nil else { return }
        queue = MusicRadioPlan.replacingUpcoming(queue: queue, index: index, with: tracks)
        playlistID = nil
        MusicHost.shared.configure(announcements, voice: voice)
        cancelPreparation()
        prepareNextTrack()
        savePlayback()
    }
    func selectQueueTrack(at selected: Int) {
        guard queue.indices.contains(selected) else { return }
        if selected == index {
            if !canPause { resume() }
            return
        }
        restoreAt = nil
        index = selected
        load()
    }
    func setRepeatAll(_ enabled: Bool) {
        repeatAll = enabled
        if enabled { repeatOne = false }
        prepareNextTrack()
        savePlayback()
    }
    /// Plan 11 (M2): gentag-sang til/fra. Slår gentag-kø fra, så de to
    /// tilstande aldrig er aktive samtidig.
    func setRepeatOne(_ enabled: Bool) {
        repeatOne = enabled
        if enabled { repeatAll = false }
        prepareNextTrack()
        savePlayback()
    }
    /// Plan 11 (M2): tretrins-vælgeren fra boardets transport —
    /// fra → gentag kø → gentag sang → fra.
    func cycleRepeat() {
        if repeatOne { setRepeatOne(false) }
        else if repeatAll { setRepeatOne(true) }
        else { setRepeatAll(true) }
    }
    /// Only edits to the playlist being played affect this listening session.
    /// Append without replacing the queue, preserving shuffle and the current position.
    func playlistAdded(_ track: MusicTrack, to id: UUID) {
        guard playlistID == id, !queue.contains(where: { $0.id == track.id }) else { return }
        if queue.isEmpty {
            // Editing a saved list must not restart a listening session the user stopped.
            queue = [track]; index = 0; duration = track.duration
            savePlayback()
            return
        }
        enqueue(track)
    }
    func playlistRemoved(_ track: MusicTrack, from id: UUID) {
        guard playlistID == id else { return }
        for selected in queue.indices.reversed() where queue[selected].id == track.id { remove(at: selected) }
    }
    func playlistDeleted(_ id: UUID) {
        guard playlistID == id else { return }
        playlistID = nil
        savePlayback()
    }
    func enqueue(_ track: MusicTrack) {
        let startsPlayback = queue.isEmpty
        queue.append(track)
        if startsPlayback { index = 0; load() }
        else { prepareNextTrack() }
        savePlayback()
    }
    func remove(at selected: Int) {
        guard queue.indices.contains(selected) else { return }
        lastRemoved = (queue[selected], selected)
        let wasCurrent = selected == index
        if wasCurrent { restoreAt = nil }
        queue.remove(at: selected)
        if selected < index { index -= 1 }
        if wasCurrent {
            if queue.isEmpty { stop() }
            else {
                index = min(index, queue.count - 1)
                if canPause { load() }
                else {
                    clearPlaybackItem()
                    duration = current?.duration ?? 0
                    updateNowPlaying(showSelection: true)
                }
            }
        }
        prepareNextTrack()
        savePlayback()
    }
    /// Runde D (04E): sæt det senest fjernede nummer tilbage på sin gamle plads.
    /// Spiller det ikke automatisk, medmindre køen var tom.
    func restoreRemoved() {
        guard let removed = lastRemoved else { return }
        // Plan 5 (S20): ryd først fortrydelsesdata, når gendannelsen faktisk
        // sker — ellers forsvinder Fortryd-knappen uden at noget er gendannet,
        // hvis nummeret i mellemtiden er kommet tilbage i køen ad anden vej.
        guard !queue.contains(where: { $0.id == removed.track.id }) else { return }
        let target = min(removed.index, queue.count)
        let wasEmpty = queue.isEmpty
        queue.insert(removed.track, at: target)
        lastRemoved = nil
        if wasEmpty { index = 0; duration = removed.track.duration }
        else if target <= index { index += 1 }
        prepareNextTrack()
        savePlayback()
    }
    /// Plan 11 (M1): shuffle er nu en tilstand, ikke en engangs-omrokering.
    /// Første tryk gemmer den oprindelige rækkefølge og blander resten af
    /// køen efter det aktuelle nummer; næste tryk gendanner rækkefølgen.
    func shuffle() {
        if isShuffled { restoreQueueOrder(); return }
        guard queue.count > 1, let current else { return }
        queueBeforeShuffle = queue
        queue = [current] + queue.enumerated().filter { $0.offset != index }.map(\.element).shuffled()
        index = 0
        isShuffled = true
        prepareNextTrack()
        savePlayback()
    }
    private func restoreQueueOrder() {
        guard let original = queueBeforeShuffle, let current else {
            isShuffled = false
            queueBeforeShuffle = nil
            return
        }
        // Numre fjernet under blandingen udelades; numre tilføjet under
        // blandingen beholdes til sidst i den rækkefølge, de står i køen.
        let kept = original.filter { track in queue.contains { $0.id == track.id } }
        let added = queue.filter { track in !original.contains { $0.id == track.id } }
        queue = kept + added
        index = queue.firstIndex { $0.id == current.id } ?? 0
        isShuffled = false
        queueBeforeShuffle = nil
        prepareNextTrack()
        savePlayback()
    }
    private func resetShuffle() {
        isShuffled = false
        queueBeforeShuffle = nil
    }
    func pause() {
        playbackIntent = .paused
        suspendPlayback()
        savePlayback()
    }

    private func suspendPlayback() {
        MusicHost.shared.stop()
        operation?.cancel()
        operation = nil
        loadingID = nil
        loading = false
        completionWatch?.cancel()
        completionWatch = nil
        cancelPreparation()
        finishTransition()
        player.pause()
        playing = false
        updateNowPlaying()
    }
    func toggle() { if canPause { pause() } else { resume() } }
    func retry() { restoreAt = position; load() }
    func resume() {
        guard current != nil, !loading else { return }
        miniPlayerDismissed = false
        guard let item = player.currentItem, item.status != .failed else { restoreAt = position; load(); return }
        do {
            try activateAudio()
            playbackIntent = .requested
            watchCompletion(of: item)
            prepareNextTrack()
            if restoreAt != nil {
                if item.status == .readyToPlay, seekID == nil { applyPendingSeek(to: item) }
            } else { playRequestedItem() }
        } catch { notice = "Musikken kunne ikke starte. " + error.localizedDescription }
    }

    private func playRequestedItem() {
        guard canPause else { return }
        player.play()
        playing = player.rate > 0
        updateNowPlaying()
    }
    func playbackDidEnd(_ item: AVPlayerItem) {
        // A queued notification must not undo Pause, the sleep timer or a new selection.
        guard canPause, item === player.currentItem else { return }
        // Runde D (04F): "stop efter nummeret" har forrang for køens næste nummer.
        if sleepAfterCurrentTrack {
            sleepAfterCurrentTrack = false
            pause()
            return
        }
        // Plan 11 (M2): gentag-sang starter samme nummer forfra i stedet
        // for at gå videre i køen. seek(0) genbruger den eksisterende
        // spolesti, som genoptager afspilningen, når der spilles.
        if repeatOne {
            seek(0)
            return
        }
        next(recordSkip: false)
    }

    private func watchCompletion(of item: AVPlayerItem) {
        completionWatch?.cancel()
        completionWatch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.player.currentItem === item, self.canPause else { return }
                // AVPlayer's periodic time callback can stop with the audio. Check the
                // actual media clock independently, even if its end notification is missed.
                if item.status == .readyToPlay,
                   MusicPlaybackCompletion.reachedEnd(position: item.currentTime().seconds,
                                                       duration: item.duration.seconds,
                                                       requested: self.canPause,
                                                       paused: self.player.timeControlStatus == .paused,
                                                       seeking: self.restoreAt != nil || self.seekID != nil) {
                    self.playbackDidEnd(item)
                    return
                }
            }
        }
    }
    func next(recordSkip: Bool = true) {
        guard !queue.isEmpty else { return }
        if recordSkip, let current { MusicMix.update { $0.skip(current.id, position: position, duration: duration) } }
        restoreAt = nil
        if index + 1 < queue.count { index += 1; load() }
        else if repeatAll { index = 0; load() }
        else { pause(); seek(0) }
    }
    func previous() {
        if position > 3 { seek(0) }
        else if index > 0 { restoreAt = nil; index -= 1; load() }
        else if repeatAll, !queue.isEmpty { restoreAt = nil; index = queue.count - 1; load() }
        else { seek(0) }
    }
    func seek(_ seconds: Double) {
        guard current != nil, seconds.isFinite, duration.isFinite, duration > 0 else { return }
        position = min(max(0, seconds), duration)
        restoreAt = position
        if let item = player.currentItem, item.status == .readyToPlay { applyPendingSeek(to: item) }
        updateNowPlaying()
        savePlayback()
    }

    private func applyPendingSeek(to item: AVPlayerItem) {
        guard let requested = restoreAt else { return }
        let length = item.duration.seconds
        let target = length.isFinite && length > 0 ? min(requested, length) : requested
        let id = UUID()
        seekID = id
        position = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600)) { [weak self] completed in
            Task { @MainActor in
                guard let self, self.player.currentItem === item, self.seekID == id else { return }
                self.seekID = nil
                self.restoreAt = nil
                let actual = self.player.currentTime().seconds
                if !completed, actual.isFinite { self.position = max(0, actual) }
                if self.canPause { self.playRequestedItem() }
                else { self.updateNowPlaying() }
                self.savePlayback()
            }
        }
    }
    func stop() {
        playbackIntent = .paused
        MusicHost.shared.stop()
        clearPlaybackItem()
        restoreAt = nil; savePlayback()
    }

    /// Close this listening session, while keeping the queue and resume point.
    /// Cancelling pending work prevents a late stream response from restarting it.
    func dismissMiniPlayer() {
        let resumePosition = position, resumeDuration = duration
        playbackIntent = .paused
        MusicHost.shared.stop()
        setSleep(minutes: nil)
        clearPlaybackItem()
        position = resumePosition
        duration = resumeDuration
        restoreAt = resumePosition
        miniPlayerDismissed = true
        savePlayback()
    }

    private func clearPlaybackItem() {
        operation?.cancel()
        operation = nil
        loadingID = nil
        seekID = nil
        status = nil
        completionWatch?.cancel()
        completionWatch = nil
        cancelPreparation()
        finishTransition()
        player.pause()
        player.replaceCurrentItem(with: nil)
        playing = false
        loading = false
        position = 0
        duration = 0
        notice = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
    /// Runde D (04F): slå stop-efter-nummeret til eller fra uden at røre sovetimeren.
    func setSleepAfterCurrentTrack(_ enabled: Bool) { sleepAfterCurrentTrack = enabled }
    func setSleep(minutes: Int?) {
        if let minutes, minutes > 0 { Self.rememberedSleepMinutes = minutes }
        sleep?.cancel()
        sleep = nil
        sleepUntil = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        guard let minutes else { return }
        sleep = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(minutes * 60)) } catch { return }
            self?.pause()
            self?.sleepUntil = nil
        }
    }

    private func load() {
        guard let track = current else { return }
        miniPlayerDismissed = false
        MusicHost.shared.stop()
        let resumePosition = restoreAt ?? 0
        restoreAt = resumePosition > 0 ? resumePosition : nil
        seekID = nil
        playbackIntent = .requested
        operation?.cancel()
        completionWatch?.cancel()
        completionWatch = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        status = nil
        loading = true
        loadingStatus = "Åbner sang…"
        let requestID = UUID()
        loadingID = requestID
        beginTransition(requestID)
        playing = false
        notice = nil
        position = resumePosition
        duration = track.duration
        savePlayback()
        operation = Task {
            defer {
                if loadingID == requestID {
                    loadingID = nil
                    loading = false
                    operation = nil
                    prepareNextTrack()
                }
            }
            do {
                try Task.checkCancellation()
                let source: URL
                if let local = MusicLibrary.shared.localURL(track) { cancelPreparation(); source = local }
                else if let prepared = takePreparedSource(for: track) {
                    do {
                        source = try await withTaskCancellationHandler {
                            try await prepared.value
                        } onCancel: { prepared.cancel() }
                    }
                    catch {
                        try Task.checkCancellation()
                        source = try await MusicCatalog.audio(track)
                    }
                } else {
                    source = try await MusicCatalog.audio(track) { [weak self] message in
                        Task { @MainActor in
                            guard let self, self.loading, self.loadingID == requestID else { return }
                            self.loadingStatus = message
                        }
                    }
                }
                try Task.checkCancellation()
                guard loadingID == requestID else { return }
                try activateAudio()
                let item = AVPlayerItem(url: source)
                status = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                    if item.status == .readyToPlay {
                        Task { @MainActor in
                            guard let self, self.player.currentItem === item else { return }
                            MusicLibrary.shared.recordPlayback(track)
                            self.applyPendingSeek(to: item)
                            self.prepareNextTrack()
                            if self.canPause { MusicHost.shared.accompany(track) }
                        }
                    } else if item.status == .failed {
                        Task { @MainActor in
                            guard let self, self.player.currentItem === item else { return }
                            self.notice = "Sangen kunne ikke afspilles. Prøv en anden udgave eller en ny søgning."
                            self.playing = false
                            self.playbackIntent = .paused
                            self.completionWatch?.cancel()
                            self.completionWatch = nil
                            self.cancelPreparation()
                            self.finishTransition()
                        }
                    }
                }
                player.replaceCurrentItem(with: item)
                watchCompletion(of: item)
                if restoreAt == nil { playRequestedItem() }
                else { updateNowPlaying() }
            } catch is CancellationError {
                if transitionID == requestID { finishTransition() }
                return
            }
            catch {
                guard !Task.isCancelled else { return }
                playbackIntent = .paused
                notice = error.localizedDescription
                finishTransition()
            }
        }
    }
    private func prepareNextTrack() {
        guard canPause, !loading, player.currentItem != nil else { return }
        // Long mixes can last hours: resolve near the end so signed URLs stay fresh.
        guard duration <= 180 || duration - position <= 150 else { cancelPreparation(); return }
        let nextIndex = index + 1 < queue.count ? index + 1 : (repeatAll && !queue.isEmpty ? 0 : nil)
        guard let nextIndex else { cancelPreparation(); return }
        let track = queue[nextIndex]
        // Once the next stream is prepared, avoid checking the filesystem on
        // every tick. load() always prefers a download that appeared meanwhile.
        if preparedTrackID == track.id { return }
        guard MusicLibrary.shared.localURL(track) == nil else { cancelPreparation(); return }
        cancelPreparation()
        preparedTrackID = track.id
        preparedAt = Date()
        // Resolve just one upcoming stream while audio still keeps the app active.
        // Do not download the rest of the playlist or surface speculative failures.
        preparation = Task { try await MusicCatalog.audio(track) }
    }

    private func takePreparedSource(for track: MusicTrack) -> Task<URL, Error>? {
        guard preparedTrackID == track.id, let preparedAt,
              Date().timeIntervalSince(preparedAt) < 600 else { cancelPreparation(); return nil }
        let task = preparation
        preparation = nil; preparedTrackID = nil; self.preparedAt = nil
        return task
    }

    private func cancelPreparation() {
        preparation?.cancel()
        preparation = nil; preparedTrackID = nil; preparedAt = nil
    }

    private func beginTransition(_ id: UUID) {
        finishTransition()
        transitionID = id
        transitionBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "FadedAI næste sang") { [weak self] in
            Task { @MainActor in
                guard let self, self.transitionID == id else { return }
                self.pause()
                self.notice = "Næste sang blev ikke klar i baggrunden. Tryk Afspil for at fortsætte."
            }
        }
    }

    private func finishTransition() {
        transitionID = nil
        guard transitionBackgroundTask != .invalid else { return }
        let task = transitionBackgroundTask
        transitionBackgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(task)
    }

    private func activateAudio() throws {
        VillageSpeechMotion.shared.stopSpeaking()
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try audio.setActive(true)
        NotificationCenter.default.post(name: Notification.Name("FadedAIMusicPlaying"), object: nil)
    }
    private func savePlayback() {
        do {
            guard current != nil else {
                if FileManager.default.fileExists(atPath: MusicPlaybackSnapshot.file.path) { try FileManager.default.removeItem(at: MusicPlaybackSnapshot.file) }
                return
            }
            let first = max(0, min(index, queue.count - 200))
            let savedQueue = Array(queue.dropFirst(first).prefix(200))
            try MusicPlaybackSnapshot(queue: savedQueue, index: index - first, position: position,
                                      repeats: repeatAll, repeatsOne: repeatOne, miniPlayerDismissed: miniPlayerDismissed,
                                      playlistID: playlistID).save()
            lastSavedPosition = position
        } catch { notice = "Afspilningen kunne ikke gemmes til næste gang." }
    }
    private func updateNowPlaying(showSelection: Bool = false) {
        guard !miniPlayerDismissed, let track = current, showSelection || player.currentItem != nil else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title, MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0
        ]
        // Plan 11 (K3): samme cover som appen viser (track.artwork). Er det
        // ikke hentet endnu, startes ét hent for sangen, og Now Playing
        // opdateres igen, når billedet er klar — afspilningen venter ikke.
        // Fejler hentningen, udelades coveret; der vises aldrig et forkert.
        if nowPlayingArtworkID == track.id, let artwork = nowPlayingArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        } else {
            fetchNowPlayingArtwork(for: track)
        }
        if let album = track.album, !album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
    private func fetchNowPlayingArtwork(for track: MusicTrack) {
        guard nowPlayingArtworkID != track.id else { return }
        nowPlayingArtworkID = track.id
        nowPlayingArtwork = nil
        nowPlayingArtworkFetch?.cancel()
        guard let url = track.artwork else { return }
        let id = track.id
        nowPlayingArtworkFetch = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data), !Task.isCancelled else { return }
            let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            guard let self, self.nowPlayingArtworkID == id, self.current?.id == id else { return }
            self.nowPlayingArtwork = artwork
            self.updateNowPlaying()
        }
    }
    private func configureCommands() {
        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor () -> Void) {
            let token = command.addTarget { _ in
                Task { @MainActor in action() }
                return .success
            }
            commands.append((command, token))
        }
        add(center.playCommand) { [weak self] in if self?.showsMiniPlayer == true { self?.resume() } }
        add(center.pauseCommand) { [weak self] in if self?.showsMiniPlayer == true { self?.pause() } }
        add(center.togglePlayPauseCommand) { [weak self] in if self?.showsMiniPlayer == true { self?.toggle() } }
        add(center.nextTrackCommand) { [weak self] in if self?.showsMiniPlayer == true { self?.next() } }
        add(center.previousTrackCommand) { [weak self] in if self?.showsMiniPlayer == true { self?.previous() } }
        let seek = center.changePlaybackPositionCommand
        let token = seek.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in if self?.showsMiniPlayer == true { self?.seek(event.positionTime) } }
            return .success
        }
        commands.append((seek, token))
    }
}

enum MusicPlaybackIntent {
    case paused, requested, interrupted

    mutating func beginInterruption() -> Bool {
        guard self == .requested else { return false }
        self = .interrupted
        return true
    }

    mutating func endInterruption(allowed: Bool) -> Bool {
        guard self == .interrupted else { return false }
        self = .paused
        return allowed
    }
}
