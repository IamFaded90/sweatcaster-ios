import SwiftUI

@MainActor final class MusicHost {
    static let shared = MusicHost()
    private let speech = ChristelPlayer()
    private var announcements: [String: String] = [:]
    private var voiceID = ""
    private var announcementID: UUID?
    private var operation: Task<Void, Never>?
    private var originalVolume: Float?
    func configure(_ values: [String: String], voice: String) { announcements = values; voiceID = voice }
    var hasAnnouncements: Bool { !announcements.isEmpty || announcementID != nil }
    func clear() { announcements = [:]; stop() }
    func stop() {
        announcementID = nil; operation?.cancel(); operation = nil; speech.stop()
        if let originalVolume { MusicPlayer.shared.player.volume = originalVolume }
        originalVolume = nil
    }
    func accompany(_ track: MusicTrack) {
        guard let text = announcements.removeValue(forKey: track.id),
              let voice = DownloadedAgentVoice.selected(voiceID), AgentVoiceDownload.available(voice) else { return }
        stop()
        let id = UUID(); announcementID = id
        // Never block the queue on synthesis. Drop slow/obsolete speech before it can surprise the user.
        operation = Task {
            defer { if announcementID == id { stop() } }
            speech.playDownloaded(text: String(text.prefix(180)), voice: voice, agentID: nil,
                                  language: "da-DK", rate: 1, pausesMusic: false)
            let clock = ContinuousClock(); let started = clock.now
            while announcementID == id && (speech.loading || speech.playing) {
                guard !Task.isCancelled, MusicPlayer.shared.canPause, MusicPlayer.shared.current?.id == track.id else { return }
                let elapsed = started.duration(to: clock.now)
                if originalVolume == nil, !speech.playing, elapsed >= .seconds(8) {
                    MusicPlayer.shared.notice = "Værtsindslaget blev sprunget over, fordi stemmen ikke blev klar i tide."
                    return
                }
                if elapsed >= .seconds(25) { return }
                if speech.playing && originalVolume == nil {
                    originalVolume = MusicPlayer.shared.player.volume
                    MusicPlayer.shared.player.volume *= 0.22
                }
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            if announcementID == id, let problem = speech.notice { MusicPlayer.shared.notice = "Værten kunne ikke læse op. " + problem }
        }
    }
}
