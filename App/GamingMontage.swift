import AVFoundation
import CastBrowserFeature
import SwiftUI

enum GamingMontageFormat: String, CaseIterable, Identifiable {
    case landscape = "16:9", portrait = "9:16", square = "1:1"
    var id: String { rawValue }
    var size: CGSize {
        switch self {
        case .landscape: CGSize(width: 1920, height: 1080)
        case .portrait: CGSize(width: 1080, height: 1920)
        case .square: CGSize(width: 1080, height: 1080)
        }
    }
}

/// Overgang mellem klip i en montage. .none er standard og uændret adfærd.
enum GamingMontageTransition: Equatable {
    case none
    case crossfade(seconds: Double)
}

/// One user-started export. A submitted request alone does not permit background work.
@MainActor final class GamingExportWork {
    let id = UUID()
    private let kind: FadedBackgroundWork.Kind
    private(set) var interrupted = false

    init(_ kind: FadedBackgroundWork.Kind) { self.kind = kind }

    func begin(hint: @escaping @MainActor (String) -> Void, stop: @escaping @MainActor () -> Void) {
        FadedBackgroundWork.start(kind, id: id) { [weak self] state in
            guard let self else { return }
            switch state {
            case .requesting: hint("Venter på baggrundstid. Bliv i appen lidt endnu.")
            case .running: hint("Du kan skifte app. iOS bestemmer, hvor længe arbejdet kan fortsætte.")
            case .unavailable: hint("Bliv i appen, indtil arbejdet er færdigt.")
            case .expired:
                self.interrupted = true
                hint("")
                stop()
            case .finished: hint("")
            }
        }
    }

    func canContinueInBackground() -> Bool {
        guard kind.enabled, FadedBackgroundWork.isRunning(kind, id: id) else {
            interrupted = true
            return false
        }
        return true
    }

    func report(_ value: Double) {
        FadedBackgroundWork.update(kind, id: id, fraction: value)
    }

    func export(_ session: AVAssetExportSession, to output: URL,
                progress: @escaping @MainActor (Double) -> Void) async throws {
        try Task.checkCancellation()
        let reader = Task { @MainActor in
            while !Task.isCancelled {
                let fraction = Double(session.progress)
                if fraction.isFinite, (0...1).contains(fraction) {
                    progress(fraction)
                    report(fraction)
                }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
            }
        }
        defer { reader.cancel() }
        try await session.export(to: output, as: .mp4)
        try Task.checkCancellation()
    }

    func finish(success: Bool) {
        FadedBackgroundWork.finish(kind, id: id, success: success)
    }
}

/// Local AVFoundation montage: keeps the supplied order and each clip's audio.
/// Edits already saved by VideoEditorKit become the montage inputs.
@MainActor final class GamingMontage: ObservableObject {
    /// Delt instans (Runde 05B): klassen har ingen init-parametre (implicit init()),
    /// så en delt instans kan oprettes direkte. Kø/status læser de @Published-værdier nedenfor.
    static let shared = GamingMontage()
    @Published private(set) var working = false
    @Published private(set) var fraction: Double = 0
    @Published private(set) var status = ""
    @Published private(set) var backgroundHint = ""
    @Published var result: URL?
    private var task: Task<Void, Never>?
    private var export: AVAssetExportSession?
    private var work: GamingExportWork?
    func start(clips: [GamingClip], format: GamingMontageFormat, mix: GamingAudioMix = .init(), matchMusic: Bool = false, transition: GamingMontageTransition = .none) {
        guard !working else { return }
        guard (2...12).contains(clips.count) else { status = GamingClipError.selection.localizedDescription; return }
        working = true; fraction = 0; status = "Forbereder klippene …"; result = nil
        let operation = GamingExportWork(.montage)
        work = operation
        operation.begin(hint: { [weak self] in self?.backgroundHint = $0 }, stop: { [weak self] in self?.cancel() })
        task = Task {
            let output = FileManager.default.temporaryDirectory.appendingPathComponent("montage-" + UUID().uuidString + ".mp4")
            defer {
                try? FileManager.default.removeItem(at: output)
                operation.finish(success: result != nil)
                backgroundHint = ""; work = nil; working = false; export = nil; task = nil
            }
            do {
                let composition = AVMutableComposition()
                var instructions: [AVMutableVideoCompositionInstruction] = []
                var transitionWindows: [CMTimeRange] = []
                var gameTracks: [AVCompositionTrack] = []
                var cursor = CMTime.zero
                var attacks = [Double]()
                var adjustedCount = 0
                try mix.validate()
                if matchMusic, let music = mix.music, mix.voice == nil, mix.musicLength >= 0.5 {
                    status = "Finder tydelige slag i musikuddraget…"
                    let measured = try await AssistantAudioAnalysis.read(music, maximumSeconds: min(mix.musicLength, 180),
                                                                         startSeconds: mix.musicStart, detectCuts: true)
                    attacks = measured.attacks ?? []
                }
                switch transition {
                case .none:
                    do {
                        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw GamingClipError.noTrack }
                        let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                    for (index, clip) in clips.enumerated() {
                        try Task.checkCancellation()
                        let asset = AVURLAsset(url: GamingClipStorage.shared.playback(clip))
                        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw GamingClipError.noTrack }
                        var range = try await track.load(.timeRange)
                        guard range.duration.seconds.isFinite, range.duration.seconds > 0 else { throw GamingClipError.invalidVideo }
                        if index < clips.count - 1,
                           let seconds = AssistantAudioMetrics.cutDuration(start: cursor.seconds, length: range.duration.seconds,
                                                                          musicEnd: min(mix.musicLength, 180), points: attacks) {
                            range.duration = CMTime(seconds: seconds, preferredTimescale: 60_000)
                            adjustedCount += 1
                        }
                        try video.insertTimeRange(range, of: track, at: cursor)
                        if let sound = try await asset.loadTracks(withMediaType: .audio).first, let audio {
                            let audioRange = try await sound.load(.timeRange)
                            let intersection = CMTimeRangeGetIntersection(range, otherRange: audioRange)
                            if intersection.duration.seconds > 0 {
                                try audio.insertTimeRange(intersection, of: sound, at: cursor + (intersection.start - range.start))
                            }
                        }
                        let natural = try await track.load(.naturalSize)
                        let transform = try await track.load(.preferredTransform)
                        let bounds = CGRect(origin: .zero, size: natural).applying(transform)
                        guard bounds.width > 0, bounds.height > 0 else { throw GamingClipError.invalidVideo }
                        let target = format.size
                        let scale = min(target.width / bounds.width, target.height / bounds.height)
                        let fitted = transform.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
                            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                            .concatenating(CGAffineTransform(translationX: (target.width - bounds.width * scale) / 2, y: (target.height - bounds.height * scale) / 2))
                        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
                        layer.setTransform(fitted, at: cursor)
                        let instruction = AVMutableVideoCompositionInstruction()
                        instruction.timeRange = CMTimeRange(start: cursor, duration: range.duration)
                        instruction.layerInstructions = [layer]
                        instructions.append(instruction); cursor = cursor + range.duration
                    }
                        gameTracks = audio.map { [$0] } ?? []
                    }
                case .crossfade(let chosenSeconds):
                    do {
                        var videoTracks: [AVMutableCompositionTrack] = []
                        var audioTracks: [AVMutableCompositionTrack] = []
                        for _ in 0..<2 {
                            guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw GamingClipError.noTrack }
                            videoTracks.append(videoTrack)
                            if let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) { audioTracks.append(audioTrack) }
                        }
                        gameTracks = audioTracks
                        // 1) Indlæs alle klip og trim til musikken FØR overgange beregnes.
                        //    Trimningen bruger den nominelle sekventielle cursor (summen af
                        //    de foregående trimmede varigheder), som i .none-grenen.
                        var ranges: [CMTimeRange] = []
                        var fittedTransforms: [CGAffineTransform] = []
                        var sourceVideos: [AVAssetTrack] = []
                        var sourceAudios: [(track: AVAssetTrack, range: CMTimeRange)?] = []
                        var nominalCursor = CMTime.zero
                        for (index, clip) in clips.enumerated() {
                            try Task.checkCancellation()
                            let asset = AVURLAsset(url: GamingClipStorage.shared.playback(clip))
                            guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw GamingClipError.noTrack }
                            var range = try await track.load(.timeRange)
                            guard range.duration.seconds.isFinite, range.duration.seconds > 0 else { throw GamingClipError.invalidVideo }
                            if index < clips.count - 1,
                               let seconds = AssistantAudioMetrics.cutDuration(start: nominalCursor.seconds, length: range.duration.seconds,
                                                                              musicEnd: min(mix.musicLength, 180), points: attacks) {
                                range.duration = CMTime(seconds: seconds, preferredTimescale: 60_000)
                                adjustedCount += 1
                            }
                            nominalCursor = nominalCursor + range.duration
                            ranges.append(range); sourceVideos.append(track)
                            var soundPiece: (track: AVAssetTrack, range: CMTimeRange)? = nil
                            if let sound = try await asset.loadTracks(withMediaType: .audio).first {
                                let audioRange = try await sound.load(.timeRange)
                                let intersection = CMTimeRangeGetIntersection(range, otherRange: audioRange)
                                if intersection.duration.seconds > 0 { soundPiece = (track: sound, range: intersection) }
                            }
                            sourceAudios.append(soundPiece)
                            let natural = try await track.load(.naturalSize)
                            let transform = try await track.load(.preferredTransform)
                            let bounds = CGRect(origin: .zero, size: natural).applying(transform)
                            guard bounds.width > 0, bounds.height > 0 else { throw GamingClipError.invalidVideo }
                            let target = format.size
                            let scale = min(target.width / bounds.width, target.height / bounds.height)
                            let fitted = transform.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
                                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                                .concatenating(CGAffineTransform(translationX: (target.width - bounds.width * scale) / 2, y: (target.height - bounds.height * scale) / 2))
                            fittedTransforms.append(fitted)
                        }
                        // 2) Overgange: D_i = min(valgt, 0,5 × min(varighed_i, varighed_i+1)); under 0,1 s = hårdt klip.
                        let durations = ranges.map(\.duration)
                        var fades: [CMTime] = []
                        for index in 0..<(clips.count - 1) {
                            var seconds = chosenSeconds.isFinite ? chosenSeconds : 0
                            seconds = min(seconds, 0.5 * min(durations[index].seconds, durations[index + 1].seconds))
                            if !(seconds >= 0.1) { seconds = 0 }
                            fades.append(CMTime(seconds: seconds, preferredTimescale: 600))
                        }
                        var starts: [CMTime] = [.zero]
                        for index in 0..<(clips.count - 1) { starts.append(starts[index] + durations[index] - fades[index]) }
                        // Slut-cursoren er slutningen af sidste klip, ikke summen af varigheder.
                        cursor = starts[clips.count - 1] + durations[clips.count - 1]
                        // 3) Indsæt video og lyd på alternerende spor (klip i på spor i % 2),
                        //    med samme kildeudsnit og samme at:-tid for lyd som for video.
                        for index in clips.indices {
                            try Task.checkCancellation()
                            try videoTracks[index % 2].insertTimeRange(ranges[index], of: sourceVideos[index], at: starts[index])
                            if let soundPiece = sourceAudios[index], audioTracks.indices.contains(index % 2) {
                                try audioTracks[index % 2].insertTimeRange(soundPiece.range, of: soundPiece.track, at: starts[index] + (soundPiece.range.start - ranges[index].start))
                            }
                        }
                        // 4) Instruktioner: solo-afsnit (ét lag) og overgangsvinduer (to lag med
                        //    opacity-ramps). Hvert lag får klippets fitted-transform ved segmentstart.
                        //    transitionWindows får ét vindue pr. grænse i rækkefølge — også
                        //    nul-varighed ved hårde klip — så lyd-rampenes grænseindeks bevarer pariteten.
                        for index in clips.indices {
                            let soloStart = index == 0 ? CMTime.zero : starts[index] + fades[index - 1]
                            let soloEnd = index == clips.count - 1 ? cursor : starts[index] + durations[index] - fades[index]
                            if soloEnd.seconds > soloStart.seconds {
                                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracks[index % 2])
                                layer.setTransform(fittedTransforms[index], at: soloStart)
                                layer.setOpacity(1, at: soloStart)
                                let instruction = AVMutableVideoCompositionInstruction()
                                instruction.timeRange = CMTimeRange(start: soloStart, duration: soloEnd - soloStart)
                                instruction.layerInstructions = [layer]
                                instructions.append(instruction)
                            }
                            if index < clips.count - 1 {
                                let window = CMTimeRange(start: starts[index + 1], duration: fades[index])
                                transitionWindows.append(window)
                                if fades[index].seconds > 0 {
                                    let outLayer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracks[index % 2])
                                    outLayer.setTransform(fittedTransforms[index], at: window.start)
                                    outLayer.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: window)
                                    let inLayer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracks[(index + 1) % 2])
                                    inLayer.setTransform(fittedTransforms[index + 1], at: window.start)
                                    inLayer.setOpacityRamp(fromStartOpacity: 0, toEndOpacity: 1, timeRange: window)
                                    let instruction = AVMutableVideoCompositionInstruction()
                                    instruction.timeRange = window
                                    instruction.layerInstructions = [outLayer, inLayer]
                                    instructions.append(instruction)
                                }
                            }
                        }
                    }
                }
                let rendering = AVMutableVideoComposition()
                rendering.renderSize = format.size; rendering.frameDuration = CMTime(value: 1, timescale: 30)
                rendering.instructions = instructions
                guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { throw GamingClipError.exportFailed }
                session.audioMix = try await GamingAudioComposer.apply(mix, to: composition, gameTracks: gameTracks, duration: cursor, transitions: transitionWindows)
                session.videoComposition = rendering; session.shouldOptimizeForNetworkUse = true
                export = session; status = "Samler din montage på iPhone …"
                try await operation.export(session, to: output) { self.fraction = $0 }
                export = nil
                status = "Kontrollerer og gemmer montagen i dit bibliotek …"
                try await AssistantMediaCheck.media(at: output, video: true, expectedDuration: cursor.seconds)
                // Persist before advertising success. Keep montage as its own new project.
                let library = try await GamingClipStorage.shared.importClip(output, title: "Min montage", id: operation.id)
                guard let stored = library.first(where: { $0.id == operation.id }) else { throw GamingClipError.invalidLibrary }
                result = GamingClipStorage.shared.playback(stored)
                fraction = 1
                await GamingClipLibrary.shared.refresh()
                let timing = adjustedCount > 0 ? "\(adjustedCount) klippeskift følger musikken." : "Ingen tydelige slag tæt på klippeskift. Længderne er bevaret."
                status = "Din montage er klar. " + (matchMusic ? timing : "Du kan åbne den i editoren og redigere videre.")
            } catch {
                if operation.interrupted {
                    status = "Baggrundsarbejdet stoppede. Dine klip er bevaret. Prøv igen med appen åben."
                } else {
                    status = Task.isCancelled ? "Montagen blev afbrudt. Dine klip er bevaret." : error.localizedDescription
                }
            }
        }
    }
    func enteredBackground() {
        if working, work?.canContinueInBackground() != true { cancel() }
    }
    func cancel() { task?.cancel(); export?.cancelExport() }
}
