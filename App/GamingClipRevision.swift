import AVFoundation
import SwiftUI

enum GamingClipComposition {
    static func make(source: URL, plan: GamingEditPlan, mix: GamingAudioMix) async throws -> (AVMutableComposition, AVAudioMix) {
        let asset = AVURLAsset(url: source)
        guard let input = try await asset.loadTracks(withMediaType: .video).first else { throw GamingClipError.noTrack }
        let range = try await input.load(.timeRange)
        let segments = try plan.segments(duration: range.duration.seconds)
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw GamingClipError.noTrack }
        video.preferredTransform = try await input.load(.preferredTransform)
        let sound = try await asset.loadTracks(withMediaType: .audio).first
        let audio = sound == nil ? nil : composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        for segment in segments {
            try Task.checkCancellation()
            let selected = CMTimeRange(start: range.start + CMTime(seconds: segment.start, preferredTimescale: 600),
                                       duration: CMTime(seconds: segment.length, preferredTimescale: 600))
            try video.insertTimeRange(selected, of: input, at: cursor)
            if let sound, let audio {
                let intersection = CMTimeRangeGetIntersection(selected, otherRange: try await sound.load(.timeRange))
                if intersection.duration.seconds > 0 {
                    try audio.insertTimeRange(intersection, of: sound, at: cursor + intersection.start - selected.start)
                }
            }
            let rendered = CMTime(seconds: segment.renderedLength, preferredTimescale: 600)
            composition.scaleTimeRange(CMTimeRange(start: cursor, duration: selected.duration), toDuration: rendered)
            cursor = cursor + rendered
        }
        let audioMix = try await GamingAudioComposer.apply(mix, to: composition, gameTracks: audio.map { [$0] } ?? [], duration: cursor)
        return (composition, audioMix)
    }
}

@MainActor final class GamingClipRevision: ObservableObject {
    @Published var draft = ""
    @Published private(set) var plan: GamingEditPlan?
    @Published private(set) var history: [String] = []
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var visualReview = ""
    @Published private(set) var fraction: Double?
    @Published private(set) var preview: URL?
    @Published private(set) var saved: GamingClip?
    private var task: Task<Void, Never>?
    private var export: AVAssetExportSession?
    private var files: [URL] = []
    deinit { for file in files { try? FileManager.default.removeItem(at: file) } }

    func propose(for clip: GamingClip, soundtrack: GamingSoundtrack) {
        let request = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy else { return }
        guard (1...1200).contains(request.count) else { status = "Skriv en ændring på højst 1.200 tegn."; return }
        discardPreview(); busy = true; status = "Forstår din ændring på iPhone …"
        task = Task {
            defer { busy = false; task = nil }
            do {
                let asset = AVURLAsset(url: GamingClipStorage.shared.playback(clip))
                guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw GamingClipError.noTrack }
                let duration = try await track.load(.timeRange).duration.seconds
                let initial = plan ?? .initial(duration: duration)
                let current = String(data: try JSONEncoder().encode(initial), encoding: .utf8) ?? ""
                var answer = ""
                try await PhoneModels.reply(modelID: UserDefaults.standard.string(forKey: AppStorageKeys.phoneModel) ?? "apple", prompt: "Video duration: \(duration) seconds. Current plan: \(current)\nRequest: \(request)", instructions: """
                You translate video editing requests into JSON. No prose, markdown or additional keys.
                Required keys: trimStart (number), trimEnd (number), slowLast (number), slowRate (number), gameVolume (0..1), musicVolume (0..1), useMusic (boolean), question (string).
                Times are seconds in the input video. trimStart/trimEnd select a nonempty range. slowLast is the last N SOURCE seconds of the selected range, slowed to slowRate (0.25..1, default 0.5). 0 means no slow motion.
                Support ONLY trimming start/end, slowing the ending, game/music volume and adding the selected/newest local song. Preserve existing plan fields unless requested otherwise.
                If the request needs visual understanding (find a kill, best moment, person etc.), another effect, or an unspecified trim amount, put a short Danish clarification in question; do not guess or claim to have watched the video.
                question must be empty for a supported, unambiguous request. Never invent URLs or tools. Return all fields.
                """) { answer = $0 }
                try Task.checkCancellation()
                let proposed = try GamingEditPlan.decode(answer, duration: duration)
                plan = proposed; draft = ""; history.append("Dig: " + request); history.append("Forslag: " + proposed.summary)
                if proposed.useMusic && soundtrack.mix.music == nil {
                    let music = MusicLibrary.shared
                    if let latest = music.saved.downloads.last(where: { $0.id.hasPrefix("faded-song-") && music.localURL($0) != nil }), let url = music.localURL(latest) {
                        soundtrack.choose(url, title: latest.title)
                    }
                }
                soundtrack.mix.gameVolume = Float(proposed.gameVolume)
                soundtrack.mix.musicVolume = Float(proposed.musicVolume)
                status = proposed.useMusic && soundtrack.mix.music == nil ? "Vælg en sang nedenfor, og lav en forhåndsvisning." : "Forslaget er klar. Se forhåndsvisningen, før du gemmer."
            } catch { status = Task.isCancelled ? "Stoppet. Dit klip er bevaret." : error.localizedDescription }
        }
    }

    func render(clip: GamingClip, mix: GamingAudioMix) {
        guard !busy, let plan else { return }
        if plan.useMusic && mix.music == nil { status = "Vælg en sang først."; return }
        discardPreview(); busy = true; fraction = 0; status = "Laver din forhåndsvisning …"
        var selected = mix
        if !plan.useMusic { selected.music = nil }
        task = Task {
            defer { busy = false; fraction = nil; export = nil; task = nil }
            let output = FileManager.default.temporaryDirectory.appendingPathComponent("clip-preview-\(UUID().uuidString).mp4")
            files.append(output)
            do {
                let (composition, audio) = try await GamingClipComposition.make(source: GamingClipStorage.shared.playback(clip), plan: plan, mix: selected)
                try Task.checkCancellation()
                guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { throw GamingClipError.exportFailed }
                session.audioMix = audio; export = session
                let progress = Task { @MainActor in
                    while !Task.isCancelled { fraction = Double(session.progress); try? await Task.sleep(for: .milliseconds(250)) }
                }
                defer { progress.cancel() }
                try await session.export(to: output, as: .mp4)
                try Task.checkCancellation()
                status = "Kontrollerer den eksporterede video…"
                try await AssistantMediaCheck.media(at: output, video: true, expectedDuration: composition.duration.seconds)
                status = "Ser tre billedprøver fra resultatet igennem…"
                visualReview = await AssistantVisualReview.video(output, instruction: history.suffix(2).joined(separator: "\n"), api: nil)
                preview = output; status = "Forhåndsvisningen er klar. Gem den som en ny version, eller ret forslaget."
            } catch { try? FileManager.default.removeItem(at: output); status = Task.isCancelled ? "Stoppet. Dit klip er bevaret." : error.localizedDescription }
        }
    }
    func save(clip: GamingClip) {
        guard !busy, let preview, saved == nil else { return }
        busy = true; status = "Gemmer en ny version …"
        task = Task {
            defer { busy = false; task = nil }
            do {
                let id = UUID()
                let clips = try await GamingClipStorage.shared.importClip(preview, title: clip.title + " · ny version", parentID: clip.id, id: id)
                saved = clips.first { $0.id == id }
                await GamingClipLibrary.shared.refresh()
                status = "Ny version gemt i Klip og Fortsæt. Den tidligere version er bevaret."
            } catch { status = error.localizedDescription }
        }
    }
    func discardPreview() {
        preview = nil; saved = nil; visualReview = ""
    }
    func useMusic(_ enabled: Bool) { guard !busy else { return }; plan?.useMusic = enabled; discardPreview() }
    func updateAudio(_ mix: GamingAudioMix) {
        guard !busy else { return }
        plan?.gameVolume = Double(mix.gameVolume); plan?.musicVolume = Double(mix.musicVolume)
        discardPreview()
    }
    func cancel() { task?.cancel(); export?.cancelExport() }
}
