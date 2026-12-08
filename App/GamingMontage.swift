import AVFoundation
import SwiftUI
import PhoneAgentCore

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

/// Local AVFoundation montage: keeps the supplied order and each clip's audio.
/// Edits already saved by VideoEditorKit become the montage inputs.
@MainActor final class GamingMontage: ObservableObject {
    @Published private(set) var working = false
    @Published private(set) var exportProgress: AgentMediaExportProgress?
    @Published private(set) var status = ""
    @Published var result: URL?
    private var task: Task<Void, Never>?
    private var export: AVAssetExportSession?
    func start(clips: [GamingClip], format: GamingMontageFormat, mix: GamingAudioMix = .init()) {
        guard !working else { return }
        guard (2...12).contains(clips.count) else { status = GamingClipError.selection.localizedDescription; return }
        working = true; exportProgress = nil; status = "Forbereder klippene …"; result = nil
        task = Task {
            let output = FileManager.default.temporaryDirectory.appendingPathComponent("montage-" + UUID().uuidString + ".mp4")
            defer { working = false; export = nil; exportProgress = nil; task = nil }
            do {
                let composition = AVMutableComposition()
                guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw GamingClipError.noTrack }
                let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                var cursor = CMTime.zero
                var instructions: [AVMutableVideoCompositionInstruction] = []
                for clip in clips {
                    try Task.checkCancellation()
                    let asset = AVURLAsset(url: GamingClipStorage.shared.playback(clip))
                    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw GamingClipError.noTrack }
                    let range = try await track.load(.timeRange)
                    guard range.duration.seconds.isFinite, range.duration.seconds > 0 else { throw GamingClipError.invalidVideo }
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
                let rendering = AVMutableVideoComposition()
                rendering.renderSize = format.size; rendering.frameDuration = CMTime(value: 1, timescale: 30)
                rendering.instructions = instructions
                guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { throw GamingClipError.exportFailed }
                session.audioMix = try await GamingAudioComposer.apply(mix, to: composition, gameTracks: audio.map { [$0] } ?? [], duration: cursor)
                session.videoComposition = rendering; session.shouldOptimizeForNetworkUse = true
                export = session; status = "Samler din montage på iPhone …"
                let progress = Task { @MainActor in
                    while !Task.isCancelled {
                        exportProgress = AgentMediaExportProgress(Double(session.progress))
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                }
                defer { progress.cancel() }
                try await session.export(to: output, as: .mp4)
                try Task.checkCancellation()
                progress.cancel(); exportProgress = nil; status = "Gemmer montagen i dit bibliotek …"
                // Persist before advertising success. Keep montage as its own new project.
                _ = try await GamingClipStorage.shared.importClip(output, title: "Min montage")
                await GamingClipLibrary.shared.refresh()
                result = output; status = "Din montage er klar. Du kan åbne den i editoren og redigere videre."
            } catch {
                try? FileManager.default.removeItem(at: output)
                status = Task.isCancelled ? "Montagen blev afbrudt. Dine klip er bevaret." : error.localizedDescription
            }
        }
    }
    func cancel() { task?.cancel(); export?.cancelExport() }
}
