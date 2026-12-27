import AVFoundation

struct GamingAudioMix: Equatable {
    var music: URL?
    var musicStart = 0.0
    var musicLength = 30.0
    var musicVolume: Float = 0.6
    var gameVolume: Float = 1
    var voice: URL?
    var voiceVolume: Float = 1
    var fadeSeconds = 1.0

    func validate() throws {
        guard [musicStart, musicLength, fadeSeconds].allSatisfy(\.isFinite),
              musicStart >= 0, musicLength > 0, (0...5).contains(fadeSeconds),
              [musicVolume, gameVolume, voiceVolume].allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              [music, voice].compactMap({ $0 }).allSatisfy(\.isFileURL) else { throw GamingClipError.invalidAudio }
    }
}

enum GamingAudioComposer {
    /// Distinct tracks keep game audio, music and extra voice independently adjustable.
    static func apply(_ mix: GamingAudioMix, to composition: AVMutableComposition,
                      gameTracks: [AVCompositionTrack], duration: CMTime,
                      transitions: [CMTimeRange] = []) async throws -> AVAudioMix {
        try mix.validate()
        var parameters = gameTracks.enumerated().map { trackIndex, track in
            let p = AVMutableAudioMixInputParameters(track: track)
            p.setVolume(mix.gameVolume, at: .zero)
            // Runde 05B: crossfade-ramps på spill-lyden. transitions har ét vindue pr.
            // klipgrænse i rækkefølge (nul-varighed = hårdt klip), så grænse i ramper
            // ned på spor i % 2 (udgående) og op på spor (i + 1) % 2 (indgående).
            // Kun ved præcis to spill-spor; ellers (og ved tom transitions) uændret.
            if gameTracks.count == 2 {
                for (boundary, window) in transitions.enumerated() where window.duration.seconds > 0 {
                    if boundary % 2 == trackIndex {
                        p.setVolumeRamp(fromStartVolume: mix.gameVolume, toEndVolume: 0, timeRange: window)
                        // Tilbage til fuld styrke ved vinduets slut, så næste klip på
                        // samme spor ikke arver 0, hvis dets grænse er et hårdt klip.
                        p.setVolume(mix.gameVolume, at: window.end)
                    } else {
                        p.setVolumeRamp(fromStartVolume: 0, toEndVolume: mix.gameVolume, timeRange: window)
                    }
                }
            }
            return p
        }
        for (file, start, length, gain, fade) in [
            (mix.music, mix.musicStart, mix.musicLength, mix.musicVolume, mix.fadeSeconds),
            (mix.voice, 0.0, duration.seconds, mix.voiceVolume, 0.0)
        ] {
            guard let file else { continue }
            try Task.checkCancellation()
            let asset = AVURLAsset(url: file)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first,
                  let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw GamingClipError.invalidAudio }
            let range = try await source.load(.timeRange)
            let seconds = min(length, duration.seconds, range.duration.seconds - start)
            guard seconds.isFinite, seconds > 0 else { throw GamingClipError.invalidAudio }
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            try track.insertTimeRange(CMTimeRange(start: range.start + CMTime(seconds: start, preferredTimescale: 600), duration: time), of: source, at: .zero)
            let p = AVMutableAudioMixInputParameters(track: track)
            let ramp = CMTime(seconds: min(fade, seconds / 2), preferredTimescale: 600)
            p.setVolume(gain, at: .zero)
            if ramp.seconds > 0 {
                p.setVolumeRamp(fromStartVolume: 0, toEndVolume: gain, timeRange: CMTimeRange(start: .zero, duration: ramp))
                p.setVolumeRamp(fromStartVolume: gain, toEndVolume: 0, timeRange: CMTimeRange(start: time - ramp, duration: ramp))
            }
            parameters.append(p)
        }
        let result = AVMutableAudioMix(); result.inputParameters = parameters
        return result
    }
}
