//
//  ThumbnailsSliderView.swift
//  VideoEditorKit
//
//  Created by Adriano Souza Costa on 23.03.2026.
//

import SwiftUI
import AVFoundation

private struct SourceAudioPeaks {
    var peaks = [Float](repeating: 0, count: 160)

    mutating func add(_ samples: [Int16], start: Double, rate: Double, channels: Int, duration: Double) {
        guard start.isFinite, rate.isFinite, rate > 0, channels > 0, duration.isFinite, duration > 0 else { return }
        for i in samples.indices {
            let fraction = (start + Double(i / channels) / rate) / duration
            guard fraction >= 0, fraction < 1 else { continue }
            let bin = Int(fraction * Double(peaks.count))
            peaks[bin] = max(peaks[bin], abs(Float(samples[i])) / 32768)
        }
    }

    static func read(url: URL, duration: Double) async -> [Float] {
        guard url.isFileURL, duration > 0, duration <= 300 else { return [] }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              !Task.isCancelled, let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var result = SourceAudioPeaks()
        var remaining = 64 * 1024 * 1024
        while !Task.isCancelled, let sample = output.copyNextSampleBuffer() {
            guard let format = CMSampleBufferGetFormatDescription(sample),
                  let stream = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
                  let block = CMSampleBufferGetDataBuffer(sample) else { return [] }
            let size = CMBlockBufferGetDataLength(block)
            guard size > 0, size <= min(remaining, 524288), size.isMultiple(of: 2) else { return [] }
            remaining -= size
            var pcm = [Int16](repeating: 0, count: size / 2)
            let status = pcm.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: $0.baseAddress!)
            }
            guard status == 0 else { return [] }
            result.add(pcm, start: CMSampleBufferGetPresentationTimeStamp(sample).seconds,
                       rate: stream.mSampleRate, channels: Int(stream.mChannelsPerFrame), duration: duration)
        }
        return !Task.isCancelled && reader.status == .completed && result.peaks.contains(where: { $0 > 0 })
            ? result.peaks : []
    }
}

struct ThumbnailsSliderView: View {

    // MARK: - Bindings

    @Binding private var currentTime: Double
    @Binding private var video: Video?

    // MARK: - States

    @State private var rangeDuration: ClosedRange<Double> = 0...1
    @State private var isScrubbingPlaybackIndicator = false
    @State private var playbackScrubStartSourceTime: Double?
    @State private var isSynchronizingAnchoredPlayback = false
    @State private var isEditingTrimRange = false
    @State private var audioPeaks: [Float] = []

    // MARK: - Private Properties

    private let isPlaying: Bool
    private let isChangeState: Bool?
    private let maximumSelectionDuration: Double?
    private let onPlayPauseTapped: () -> Void
    private let onChangeTimeValue: (ClosedRange<Double>) -> Void
    private let onRequestThumbnails: (CGSize) -> Void
    private let onTrimRangeInteractionStarted: () -> Void
    private let onTrimRangeInteractionEnded: (Double, ClosedRange<Double>) -> Void
    private let onPlaybackScrubStarted: (ClosedRange<Double>) -> Void
    private let onPlaybackScrubChanged: (Double, ClosedRange<Double>) -> Void
    private let onPlaybackScrubEnded: (Double, ClosedRange<Double>) -> Void

    // MARK: - Body

    var body: some View {
        VideoEditorPlaybackTimelineView(
            badgeHeight: playheadLabelHeight,
            trackHeight: timelineHeight
        ) {
            Button {
                onPlayPauseTapped()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: timelineHeight, height: timelineHeight)
                    .circleControl()
            }
        } badge: { size, badgeWidth in
            if let video {
                playheadBadge(
                    size: size,
                    badgeWidth: badgeWidth,
                    video: video
                )
            }
        } track: { size in
            timelineTrack(size)
        } footer: {
            footerSection
        }
        .onChange(of: isChangeState) { _, isChange in
            guard let isChange, !isChange else { return }
            setVideoRange()
        }
        .onChange(of: video?.id) { _, _ in
            setVideoRange()
        }
        .task(id: video?.id) {
            audioPeaks = []
            guard let url = video?.url, let duration = video?.originalDuration else { return }
            let worker = Task.detached(priority: .utility) { await SourceAudioPeaks.read(url: url, duration: duration) }
            let peaks = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            if !Task.isCancelled { audioPeaks = peaks }
        }
        .onChange(of: video?.rangeDuration) { _, _ in
            guard !isEditingTrimRange else { return }
            setVideoRange()
        }
        .onChange(of: rangeDuration) { oldRange, newRange in
            syncAnchoredPlaybackIfNeeded(from: oldRange, to: newRange)
        }
    }

    // MARK: - Private Properties

    private let handleInnerInset: CGFloat = 4
    private let playheadLineWidth: CGFloat = 2
    private let playheadLabelHeight: CGFloat = 28
    private let timelineHeight: CGFloat = 60
    private let timelineCornerRadius = RangeSliderMaskedRegionStyle.cornerRadius

    // MARK: - Initializer

    init(
        _ currentTime: Binding<Double>,
        video: Binding<Video?>,
        isPlaying: Bool,
        isChangeState: Bool? = nil,
        maximumSelectionDuration: Double? = nil,
        onPlayPauseTapped: @escaping () -> Void,
        onChangeTimeValue: @escaping (ClosedRange<Double>) -> Void,
        onRequestThumbnails: @escaping (CGSize) -> Void,
        onTrimRangeInteractionStarted: @escaping () -> Void,
        onTrimRangeInteractionEnded: @escaping (Double, ClosedRange<Double>) -> Void,
        onPlaybackScrubStarted: @escaping (ClosedRange<Double>) -> Void,
        onPlaybackScrubChanged: @escaping (Double, ClosedRange<Double>) -> Void,
        onPlaybackScrubEnded: @escaping (Double, ClosedRange<Double>) -> Void
    ) {
        _currentTime = currentTime
        _video = video
        _rangeDuration = State(
            initialValue: Self.resolvedVideoRange(
                from: video.wrappedValue
            )
        )

        self.isPlaying = isPlaying
        self.isChangeState = isChangeState
        self.maximumSelectionDuration = maximumSelectionDuration
        self.onPlayPauseTapped = onPlayPauseTapped
        self.onChangeTimeValue = onChangeTimeValue
        self.onRequestThumbnails = onRequestThumbnails
        self.onTrimRangeInteractionStarted = onTrimRangeInteractionStarted
        self.onTrimRangeInteractionEnded = onTrimRangeInteractionEnded
        self.onPlaybackScrubStarted = onPlaybackScrubStarted
        self.onPlaybackScrubChanged = onPlaybackScrubChanged
        self.onPlaybackScrubEnded = onPlaybackScrubEnded
    }

}

extension ThumbnailsSliderView {

    private var footerSection: some View {
        HStack(spacing: 8) {
            if let video {
                let playbackRange = outputRange(for: video, sourceRange: rangeDuration)

                footerTime(playbackRange.lowerBound)
                Spacer()
                let duration = (playbackRange.upperBound - playbackRange.lowerBound).formatterPreciseTimeString()
                ViewThatFits(in: .horizontal) {
                    Label(duration, systemImage: "scissors").fixedSize()
                    Text(duration).fixedSize()
                    Image(systemName: "scissors")
                }
                .font(.caption2.weight(.semibold)).monospacedDigit()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Valgt varighed")
                .accessibilityValue(Text(duration))
                Spacer()
                footerTime(playbackRange.upperBound)
            }
        }
        .padding(.horizontal, 4)
    }

    private var timelineBackground: some View {
        Rectangle()
            .fill(Color(uiColor: .secondarySystemBackground).opacity(0.5))
    }

    // MARK: - Private Methods

    private func footerTime(_ value: Double) -> some View {
        Text(value.formatterPreciseTimeString())
            .foregroundStyle(Theme.primary)
            .font(.caption2.weight(.medium))
    }

    private func syncAnchoredPlaybackIfNeeded(
        from oldRange: ClosedRange<Double>,
        to newRange: ClosedRange<Double>
    ) {
        guard let video else { return }
        guard video.rangeDuration != newRange else { return }
        guard oldRange != newRange else { return }

        let previousOutputRange = outputRange(for: video, sourceRange: oldRange)
        let newOutputRange = outputRange(for: video, sourceRange: newRange)

        if currentTime < newOutputRange.lowerBound {
            beginAnchoredPlaybackSynchronizationIfNeeded(previousOutputRange)
            currentTime = newOutputRange.lowerBound
            onPlaybackScrubChanged(newOutputRange.lowerBound, newOutputRange)
            return
        }

        if currentTime > newOutputRange.upperBound {
            beginAnchoredPlaybackSynchronizationIfNeeded(previousOutputRange)
            currentTime = newOutputRange.upperBound
            onPlaybackScrubChanged(newOutputRange.upperBound, newOutputRange)
        }
    }

    private func beginAnchoredPlaybackSynchronizationIfNeeded(_ range: ClosedRange<Double>) {
        guard !isSynchronizingAnchoredPlayback else { return }

        isSynchronizingAnchoredPlayback = true
        onPlaybackScrubStarted(range)
    }

    private func beginTrimRangeInteraction() {
        guard !isEditingTrimRange else { return }

        isEditingTrimRange = true
        onTrimRangeInteractionStarted()
    }

    private func setVideoRange() {
        if let video {
            rangeDuration = Self.resolvedVideoRange(from: video)
        }
    }

    private func commitRangeChange() {
        guard let video else { return }

        self.video?.rangeDuration = rangeDuration

        guard let updatedVideo = self.video else { return }
        let updatedOutputRange = updatedVideo.outputRangeDuration

        if isSynchronizingAnchoredPlayback {
            onPlaybackScrubEnded(currentTime, updatedOutputRange)
            isSynchronizingAnchoredPlayback = false
        }

        guard video.rangeDuration != rangeDuration else {
            finishTrimRangeInteractionIfNeeded(updatedOutputRange)
            return
        }

        onChangeTimeValue(updatedOutputRange)
        finishTrimRangeInteractionIfNeeded(updatedOutputRange)
    }

    private func finishTrimRangeInteractionIfNeeded(_ updatedOutputRange: ClosedRange<Double>) {
        guard isEditingTrimRange else { return }

        isEditingTrimRange = false
        onTrimRangeInteractionEnded(currentTime, updatedOutputRange)
    }

    private func timelineTrack(_ size: CGSize) -> some View {
        ZStack {
            timelineSurface(size)
                .overlay(alignment: .bottom) {
                    if !audioPeaks.isEmpty, video?.audio == nil, (video?.volume ?? 0) > 0 {
                        Canvas { context, canvas in
                            let step = canvas.width / CGFloat(audioPeaks.count)
                            var path = Path()
                            for (i, peak) in audioPeaks.enumerated() where peak > 0 {
                                let x = (CGFloat(i) + 0.5) * step
                                let height = CGFloat(peak.squareRoot()) * canvas.height / 2
                                path.move(to: CGPoint(x: x, y: canvas.height / 2 - height))
                                path.addLine(to: CGPoint(x: x, y: canvas.height / 2 + height))
                            }
                            context.stroke(path, with: .color(.cyan), lineWidth: max(1, step * 0.7))
                        }
                        .frame(height: 15).background(.black.opacity(0.65))
                        .padding(.bottom, 10).allowsHitTesting(false)
                        .accessibilityLabel("Originalens lydspor")
                    }
                }
                .overlay(alignment: .bottom) {
                    Canvas { context, canvas in
                        let divisions = max(1, Int(canvas.width / 45)) * 5
                        var marks = Path()
                        for index in 1..<divisions {
                            let x = canvas.width * CGFloat(index) / CGFloat(divisions)
                            marks.move(to: CGPoint(x: x, y: canvas.height))
                            marks.addLine(to: CGPoint(x: x, y: canvas.height - (index.isMultiple(of: 5) ? 9 : 4)))
                        }
                        context.stroke(marks, with: .color(.white.opacity(0.9)), lineWidth: 1)
                    }
                    .frame(height: 12)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }

            if let video {
                RangedSliderView(
                    $rangeDuration,
                    bounds: 0...video.originalDuration,
                    step: 0.001,
                    minimumDistance: EditorPlaybackEditingCoordinator.minimumTrimDuration(
                        for: video.originalDuration
                    ),
                    maximumDistance: maximumSelectionDuration,
                    onStartChange: beginTrimRangeInteraction,
                    onEndChange: commitRangeChange
                )

                playbackIndicator(
                    size: size,
                    video: video
                )
                .zIndex(999)
            }
        }
        .onAppear {
            setVideoRange()
        }
        .task(id: thumbnailRequestID(for: size)) {
            guard size.width > 0, size.height > 0 else { return }
            // Avoid decoding each transient layout size while rotating the phone.
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            guard !Task.isCancelled else { return }
            onRequestThumbnails(size)
        }
    }

    private static func resolvedVideoRange(
        from video: Video?
    ) -> ClosedRange<Double> {
        guard let video else { return 0...1 }

        let rangeDuration = video.rangeDuration
        let hasValidTrimRange = rangeDuration.upperBound > rangeDuration.lowerBound

        guard max(video.originalDuration, 0) > 0, !hasValidTrimRange else {
            return rangeDuration
        }

        return 0...video.originalDuration
    }

    @ViewBuilder
    private func timelineSurface(_ size: CGSize) -> some View {
        ZStack {
            timelineBackground
            thumbnailsImagesSection(size)
        }
        .clipShape(
            RoundedRectangle(
                cornerRadius: timelineCornerRadius,
                style: .continuous
            )
        )
    }

    @ViewBuilder
    private func thumbnailsImagesSection(_ size: CGSize) -> some View {
        if let video {
            if video.thumbnailsImages.isEmpty {
                ProgressView()
            } else {
                HStack(spacing: 0) {
                    ForEach(video.thumbnailsImages) { trimData in
                        thumbnailCell(
                            trimData,
                            in: size,
                            thumbnailCount: video.thumbnailsImages.count
                        )
                    }
                }
            }
        }
    }

    private func playbackIndicator(
        size: CGSize,
        video: Video
    ) -> some View {
        let metrics = timelineMetrics(for: video, width: size.width)

        return Capsule(style: .continuous)
            .fill(.blue)
            .frame(width: playheadLineWidth, height: size.height + 10)
            .position(
                x: metrics.playbackPositionX(),
                y: size.height / 2
            )
            .allowsHitTesting(false)
    }

    private func playheadBadge(
        size: CGSize,
        badgeWidth: CGFloat,
        video: Video
    ) -> some View {
        let metrics = timelineMetrics(for: video, width: size.width)
        let clampedX = metrics.badgePositionX(for: badgeWidth)
        let playbackRange = video.outputRangeDuration
        let currentClipTime = max(currentTime.clamped(to: playbackRange) - playbackRange.lowerBound, 0)
        let clipDuration = playbackRange.upperBound - playbackRange.lowerBound

        return Text(
            "\(currentClipTime.formatterPreciseTimeString()) / \(clipDuration.formatterPreciseTimeString())"
        )
        .font(.caption2)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .capsuleControl()
        .position(x: clampedX, y: 12)
        .gesture(
            playbackIndicatorGesture(
                video: video,
                width: size.width
            )
        )
    }

    private func playbackIndicatorGesture(
        video: Video,
        width: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                if !isScrubbingPlaybackIndicator {
                    isScrubbingPlaybackIndicator = true
                    playbackScrubStartSourceTime = sourceTime(for: video, timelineTime: currentTime)
                    onPlaybackScrubStarted(video.outputRangeDuration)
                }

                let scrubTime = playbackTime(
                    for: gesture.translation.width,
                    startingAt: playbackScrubStartSourceTime ?? sourceTime(for: video, timelineTime: currentTime),
                    video: video,
                    width: width
                )
                currentTime = scrubTime
                onPlaybackScrubChanged(scrubTime, video.outputRangeDuration)
            }
            .onEnded { gesture in
                let scrubTime = playbackTime(
                    for: gesture.translation.width,
                    startingAt: playbackScrubStartSourceTime ?? sourceTime(for: video, timelineTime: currentTime),
                    video: video,
                    width: width
                )
                currentTime = scrubTime
                isScrubbingPlaybackIndicator = false
                playbackScrubStartSourceTime = nil
                onPlaybackScrubEnded(scrubTime, video.outputRangeDuration)
            }
    }

    private func playbackTime(
        for translationWidth: CGFloat,
        startingAt startSourceTime: Double,
        video: Video,
        width: CGFloat
    ) -> Double {
        guard width > 0, video.originalDuration > 0 else {
            return video.outputRangeDuration.lowerBound
        }

        let deltaSourceTime = Double(translationWidth / width) * video.originalDuration
        let sourceTime = (startSourceTime + deltaSourceTime).clamped(to: rangeDuration)

        return PlaybackTimeMapping.timelineTime(fromSourceTime: sourceTime, rate: video.rate)
    }

    private func thumbnailRequestID(for size: CGSize) -> String {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        let videoID = video?.id.uuidString ?? "none"
        return "\(videoID)-\(width)-\(height)"
    }

    @ViewBuilder
    private func thumbnailCell(
        _ trimData: ThumbnailImage,
        in size: CGSize,
        thumbnailCount: Int
    ) -> some View {
        let width = size.width / CGFloat(max(thumbnailCount, 1))
        let height = size.height

        Group {
            if let image = trimData.image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(.tertiary)
            }
        }
        .frame(
            width: width,
            height: height
        )
        .clipped()
    }

    private func timelineMetrics(
        for video: Video,
        width: CGFloat
    ) -> TimelineMetrics {
        TimelineMetrics(
            duration: video.originalDuration,
            playbackRange: rangeDuration,
            currentTime: sourceTime(for: video, timelineTime: currentTime),
            width: width,
            handleInset: handleInnerInset,
            playbackIndicatorWidth: playheadLineWidth
        )
    }

    private func outputRange(
        for video: Video,
        sourceRange: ClosedRange<Double>
    ) -> ClosedRange<Double> {
        PlaybackTimeMapping.scaledTimelineRange(
            sourceRange: sourceRange,
            rate: video.rate,
            originalDuration: video.originalDuration
        )
    }

    private func sourceTime(
        for video: Video,
        timelineTime: Double
    ) -> Double {
        PlaybackTimeMapping.sourceTime(
            forTimelineTime: timelineTime,
            rate: video.rate,
            originalDuration: video.originalDuration
        )
        .clamped(to: rangeDuration)
    }
}

#Preview {
    ThumbnailsSliderView(
        .constant(0),
        video: .constant(Video.mock),
        isPlaying: false,
        isChangeState: nil,
        onPlayPauseTapped: {},
        onChangeTimeValue: { _ in },
        onRequestThumbnails: { _ in },
        onTrimRangeInteractionStarted: {},
        onTrimRangeInteractionEnded: { _, _ in },
        onPlaybackScrubStarted: { _ in },
        onPlaybackScrubChanged: { _, _ in },
        onPlaybackScrubEnded: { _, _ in }
    )
}
