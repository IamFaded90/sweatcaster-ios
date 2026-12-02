import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

enum StudioVideoCamera {
    enum Move: String, CaseIterable, Identifiable, Sendable {
        case dollyIn, dollyOut

        var id: String { rawValue }
        var title: String { self == .dollyIn ? "Roligt indzoom" : "Roligt udzoom" }
    }

    enum Strength: String, CaseIterable, Identifiable, Sendable {
        case subtle, medium

        var id: String { rawValue }
        var title: String { self == .subtle ? "Diskret" : "Tydelig" }
        var maximumZoom: Double { self == .subtle ? 1.07 : 1.13 }
    }

    struct Framing {
        struct Placement: Equatable {
            let scale, x, y: Double
        }

        let outputWidth, outputHeight: Int
        private let orientedWidth, orientedHeight: Double

        init?(width: Double, height: Double) {
            guard width.isFinite, height.isFinite, (2...8_192).contains(width), (2...8_192).contains(height),
                  width * height <= 4_096 * 4_096 else { return nil }
            orientedWidth = width
            orientedHeight = height
            outputWidth = 2 * Int(width / 2)
            outputHeight = 2 * Int(height / 2)
        }

        func placement(_ move: Move, strength: Strength, fraction: Double) -> Placement {
            let time = fraction.isFinite ? min(max(fraction, 0), 1) : 0
            let eased = time * time * (3 - 2 * time)
            let travel = move == .dollyIn ? eased : 1 - eased
            let zoom = 1 + (strength.maximumZoom - 1) * travel
            let width = Double(outputWidth), height = Double(outputHeight)
            let scale = max(width / orientedWidth, height / orientedHeight) * zoom
            return Placement(scale: scale, x: (width - orientedWidth * scale) / 2,
                             y: (height - orientedHeight * scale) / 2)
        }
    }
}

#if canImport(AVFoundation)
extension StudioVideoCamera {
    enum Failure: LocalizedError {
        case invalidSource, cannotExport, invalidResult

        var errorDescription: String? {
            switch self {
            case .invalidSource: "Videoens format kunne ikke bruges til kamerabevægelse."
            case .cannotExport: "Din iPhone kunne ikke lave en ny kopi med kamerabevægelsen."
            case .invalidResult: "Kopien bestod ikke kontrollen af billede, lyd eller længde."
            }
        }
    }

    /// Re-encodes only to a new temporary result, with the original asset's time range and source audio.
    static func render(_ move: Move, source: URL, strength: Strength = .subtle) async throws -> URL {
        try Task.checkCancellation()
        guard source.isFileURL else { throw Failure.invalidSource }
        try LocalFileStore.checkedFileSize(source, maximumBytes: Int.max)
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.invalidSource }
        let duration = try await asset.load(.duration)
        guard duration.seconds.isFinite, duration.seconds > 0 else { throw Failure.invalidSource }
        let assetRange = CMTimeRange(start: .zero, duration: duration)
        let trackRange = try await track.load(.timeRange)
        let videoRange = CMTimeRangeGetIntersection(assetRange, otherRange: trackRange)
        guard videoRange.duration.seconds.isFinite, videoRange.duration.seconds > 0 else { throw Failure.invalidSource }
        let (sourceBounds, sourceTransform) = try await orientedFrame(track)
        guard let framing = Framing(width: Double(sourceBounds.width), height: Double(sourceBounds.height)) else {
            throw Failure.invalidSource
        }
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio)
        try Task.checkCancellation()
        let frameDuration = try await exportFrameDuration(track)

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        let origin = sourceTransform.concatenating(
            CGAffineTransform(translationX: -sourceBounds.minX, y: -sourceBounds.minY))
        func transform(fraction: Double) -> CGAffineTransform {
            let place = framing.placement(move, strength: strength, fraction: fraction)
            return origin.concatenating(CGAffineTransform(scaleX: CGFloat(place.scale), y: CGFloat(place.scale)))
                .concatenating(CGAffineTransform(translationX: CGFloat(place.x), y: CGFloat(place.y)))
        }
        if videoRange.start > .zero { layer.setTransform(transform(fraction: 0), at: .zero) }
        // The compositor interpolates each segment linearly. Dense ramps approximate smooth acceleration and braking.
        let segments = min(16, max(1, Int((min(videoRange.duration.seconds, 2) / frameDuration.seconds).rounded(.down))))
        for index in 0..<segments {
            let start = Double(index) / Double(segments), end = Double(index + 1) / Double(segments)
            let startTime = index == 0 ? videoRange.start : videoRange.start + offset(videoRange.duration, fraction: start)
            let endTime = index == segments - 1 ? videoRange.end : videoRange.start + offset(videoRange.duration, fraction: end)
            guard endTime > startTime else { throw Failure.invalidSource }
            layer.setTransformRamp(fromStart: transform(fraction: start), toEnd: transform(fraction: end),
                                   timeRange: CMTimeRange(start: startTime, duration: endTime - startTime))
        }
        if videoRange.end < duration { layer.setTransform(transform(fraction: 1), at: videoRange.end) }

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = assetRange
        instruction.layerInstructions = [layer]
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = CGSize(width: CGFloat(framing.outputWidth), height: CGFloat(framing.outputHeight))
        videoComposition.frameDuration = frameDuration
        videoComposition.instructions = [instruction]

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality),
              session.supportedFileTypes.contains(.mp4) else { throw Failure.cannotExport }
        session.videoComposition = videoComposition
        session.timeRange = assetRange
        session.shouldOptimizeForNetworkUse = true
        let result = FileManager.default.temporaryDirectory.appendingPathComponent("Sweat-\(UUID().uuidString).mp4")
        var accepted = false
        defer { if !accepted { try? FileManager.default.removeItem(at: result) } }
        try await withTaskCancellationHandler {
            try await session.export(to: result, as: .mp4)
        } onCancel: {
            session.cancelExport()
        }
        try Task.checkCancellation()
        try await validate(result, framing: framing, originalDuration: duration.seconds,
                           videoDuration: videoRange.duration.seconds, frameDuration: frameDuration.seconds,
                           hasAudio: !sourceAudio.isEmpty)
        try Task.checkCancellation()
        accepted = true
        return result
    }

    private static func offset(_ duration: CMTime, fraction: Double) -> CMTime {
        CMTime(seconds: duration.seconds * fraction, preferredTimescale: 60_000)
    }

    private static func orientedFrame(_ track: AVAssetTrack) async throws -> (CGRect, CGAffineTransform) {
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: size).applying(transform)
        guard [bounds.minX, bounds.minY, bounds.width, bounds.height].allSatisfy(\.isFinite),
              bounds.width > 0, bounds.height > 0, abs(transform.a * transform.d - transform.b * transform.c) > 0.000_001 else {
            throw Failure.invalidSource
        }
        return (bounds, transform)
    }

    private static func exportFrameDuration(_ track: AVAssetTrack) async throws -> CMTime {
        let minimum = try await track.load(.minFrameDuration)
        if minimum.seconds.isFinite, (1.0 / 120...1.0 / 8).contains(minimum.seconds) { return minimum }
        let nominal = Double(try await track.load(.nominalFrameRate))
        return (8...120).contains(nominal)
            ? CMTime(seconds: 1 / nominal, preferredTimescale: 60_000) : CMTime(value: 1, timescale: 30)
    }

    private static func validate(_ url: URL, framing: Framing, originalDuration: Double, videoDuration: Double,
                                 frameDuration: Double, hasAudio: Bool) async throws {
        let length = try LocalFileStore.checkedFileSize(url, maximumBytes: Int.max)
        let file = AVURLAsset(url: url)
        guard length > 0, try await file.load(.isPlayable),
              let track = try await file.loadTracks(withMediaType: .video).first else { throw Failure.invalidResult }
        let (bounds, _) = try await orientedFrame(track)
        let actualDuration = try await file.load(.duration).seconds
        let actualVideoDuration = try await track.load(.timeRange).duration.seconds
        let audio = try await file.loadTracks(withMediaType: .audio)
        let tolerance = 2 * frameDuration + 0.015
        guard abs(Double(bounds.width) - Double(framing.outputWidth)) < 0.5,
              abs(Double(bounds.height) - Double(framing.outputHeight)) < 0.5,
              actualDuration.isFinite, abs(actualDuration - originalDuration) <= tolerance,
              actualVideoDuration.isFinite, actualVideoDuration >= videoDuration - tolerance,
              !audio.isEmpty == hasAudio else { throw Failure.invalidResult }
    }
}
#endif
