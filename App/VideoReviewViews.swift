import AVFoundation
import AVKit
import Combine
import SwiftUI
import UIKit

struct SavedVideoStage<Queue: View>: View {
    let files: [URL]
    let active: Bool
    let openLibrary: () -> Void
    @ViewBuilder let queue: () -> Queue
    @Environment(\.scenePhase) private var phase
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: URL?
    @State private var player: AVPlayer?
    private var file: URL? { selected.flatMap { files.contains($0) ? $0 : nil } ?? files.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let file, let player, (player.currentItem?.asset as? AVURLAsset)?.url == file {
                VStack(alignment: .leading, spacing: 6) {
                    VideoPlayer(player: player)
                        .aspectRatio(1.37, contentMode: .fit)
                        .focusVideoPlayback(player)
                        .clipShape(RoundedRectangle(cornerRadius: FadedRadius.media))
                        .overlay { RoundedRectangle(cornerRadius: FadedRadius.media).strokeBorder(palette.border).allowsHitTesting(false) }
                        .accessibilityLabel(SavedVideoLabel.title(file))
                    StudioFrameTimeline(file: file, player: player)
                }.id(file)
            }
            queue()
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text("Projekter").font(FadedTypography.section).frame(maxWidth: .infinity, alignment: .leading)
                Button("Vis og slet", systemImage: "folder", action: openLibrary)
                    .frame(minHeight: 44)
                    .accessibilityHint("Åbn biblioteket for at se eller slette videoer")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(files, id: \.self) { url in
                        Button { selected = url } label: {
                            DashboardVideoCard(file: url)
                                .frame(width: typeSize.isAccessibilitySize ? 248 : 164)
                                .overlay {
                                    RoundedRectangle(cornerRadius: FadedRadius.card)
                                        .strokeBorder(file == url ? palette.cyan : Color.clear, lineWidth: 2)
                                }
                        }
                        .buttonStyle(MusePress())
                        .accessibilityAddTraits(file == url ? .isSelected : [])
                        .accessibilityHint("Vis videoen i afspilleren")
                    }
                }.padding(.vertical, 3)
            }
            if let file, let player, (player.currentItem?.asset as? AVURLAsset)?.url == file {
                StudioClipTransferButton(url: file, title: SavedVideoLabel.title(file), onPause: { player.pause() })
                    .id(file)
            }
        }
        .onChange(of: file, initial: true) { preparePlayer() }
        .onChange(of: active) { preparePlayer() }
        .onAppear { if player == nil { preparePlayer() } }
        .onChange(of: phase) { if phase != .active { player?.pause() } }
        .onDisappear { player?.pause(); player = nil }
    }
    private func preparePlayer() {
        player?.pause()
        guard active, let file, (try? LocalFileStore.checkedFileSize(file, maximumBytes: Int.max)) != nil else {
            player = nil
            return
        }
        if (player?.currentItem?.asset as? AVURLAsset)?.url != file { player = AVPlayer(url: file) }
    }
}

/// Read only the active, local movie. No thumbnails or temporary files persist.
struct StudioFrameTimeline: View {
    let file: URL
    let player: AVPlayer
    private struct Shot: Identifiable {
        let id: Int
        let time: Double
        let image: UIImage
    }
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @State private var frames: [Shot] = []
    @State private var duration = 0.0
    @State private var position = 0.0
    @State private var dragging = false

    var body: some View {
        VStack(spacing: 8) {
            if duration > 0 {
                ViewThatFits(in: .horizontal) {
                    HStack { stamp(position); scrubber.frame(minWidth: 96); stamp(duration) }
                    VStack { HStack { stamp(position); Spacer(); stamp(duration) }; scrubber }
                }
                if !frames.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) { step(false); strip; step(true) }
                        ScrollView(.horizontal, showsIndicators: false) { strip }
                    }
                }
            }
        }
        .task(id: file) { await loadFrames() }
        .onReceive(Timer.publish(every: 0.3, on: .main, in: .common).autoconnect()) { _ in
            guard !dragging, duration > 0, phase == .active else { return }
            let time = player.currentTime().seconds
            if time.isFinite { position = min(duration, max(0, time)) }
        }
    }

    private func stamp(_ value: Double) -> some View {
        Text(label(value)).font(.caption.monospacedDigit()).fixedSize()
    }
    private func label(_ value: Double) -> String {
        String(format: "%02d:%02d", Int(value) / 60, Int(value) % 60)
    }
    private var scrubber: some View {
        Slider(value: $position, in: 0...max(duration, 0.001), onEditingChanged: { editing in
            dragging = editing
            if editing { player.pause() } else { seek(position) }
        })
        .tint(palette.cyan)
        .accessibilityLabel("Tid i videoen")
        .accessibilityValue("\(label(position)) af \(label(duration))")
        .accessibilityAdjustableAction { direction in
            seek(position + (direction == .increment ? 1 : -1))
        }
    }

    private var current: Int? {
        frames.min { abs($0.time - position) < abs($1.time - position) }?.id
    }
    private var strip: some View {
        HStack(spacing: 4) {
            ForEach(frames) { frame in
                let selected = current == frame.id
                Button { seek(frame.time) } label: {
                    Color.clear.frame(minWidth: 44, maxWidth: .infinity, minHeight: 56, maxHeight: 56)
                        .overlay { Image(uiImage: frame.image).resizable().scaledToFill() }
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .overlay { RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(selected ? palette.cyan : palette.border, lineWidth: selected ? 3 : 1) }
                        .animation(calm || reduceMotion ? nil : .easeInOut(duration: 0.15), value: selected)
                }
                .buttonStyle(MusePress())
                .accessibilityLabel("Gå til \(label(frame.time))")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
    private func step(_ forward: Bool) -> some View {
        let target = forward ? frames.first { $0.time > position + 0.02 } : frames.last { $0.time < position - 0.02 }
        return Button { if let target { seek(target.time) } } label: {
            Image(systemName: forward ? "chevron.right" : "chevron.left").frame(width: 44, height: 46)
        }.disabled(target == nil).accessibilityLabel(forward ? "Næste udsnit" : "Forrige udsnit")
    }
    private func seek(_ seconds: Double) {
        player.pause()
        position = min(duration, max(0, seconds))
        player.seek(to: CMTime(seconds: position, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }
    private func loadFrames() async {
        guard file.isFileURL, let asset = player.currentItem?.asset as? AVURLAsset, asset.url.standardizedFileURL == file.standardizedFileURL,
              let length = try? await asset.load(.duration), length.seconds.isFinite,
              length.seconds > 0, length.seconds < Double(Int.max), !Task.isCancelled else { return }
        duration = length.seconds
        frames = []
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 200, height: 156)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        for index in 0..<5 {
            guard !Task.isCancelled else { return }
            let time = CMTime(seconds: duration * Double(index) / 5, preferredTimescale: 600)
            if let shot = try? await generator.image(at: time), !Task.isCancelled,
               shot.actualTime.seconds.isFinite {
                frames.append(Shot(id: index, time: shot.actualTime.seconds, image: UIImage(cgImage: shot.image)))
            }
        }
    }
}

struct PCVideoReview: Decodable {
    struct Line: Decodable {
        let start: Double
        let text: String
    }
    let id, state: String
    let message: String?
    let lines: [Line]
    let previewReady: Bool
    let previewLines: [String]?

    var busy: Bool { ["analyzing", "previewing", "rendering"].contains(state) }
}

@MainActor struct VideoReviewScreen: View {
    let api: LiveAPI
    var batch: Batch? = nil
    var resumeID: String? = nil
    let onFinished: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @State private var review: PCVideoReview?
    @State private var lines: [String] = []
    @State private var previewedLines: [String]?
    @State private var player: AVPlayer?
    @State private var file: URL?
    @State private var notice: String?
    @State private var operation: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let review {
                    if review.state == "finished" {
                        FadedPrimaryButton("Vis under Jobs", icon: "checkmark.circle") {
                            onFinished()
                            dismiss()
                        }
                    } else if review.state == "ready" {
                        script(review)
                    } else if review.state == "failed", operation == nil, let batch {
                        FadedSecondaryButton("Prøv igen", icon: "arrow.clockwise") {
                            run { try await api.beginVideoReview(batch) }
                        }
                    }
                } else if operation == nil, let batch {
                    FadedPrimaryButton("Find replikker i klippet", icon: "text.bubble") {
                        run { try await api.beginVideoReview(batch) }
                    }
                } else if operation == nil, let resumeID, notice != nil {
                    FadedSecondaryButton("Prøv igen", icon: "arrow.clockwise") {
                        run(restoring: true) { try await api.videoReview(resumeID) }
                    }
                }
                if let notice {
                    FadedDetailText(notice)
                }
                if operation != nil {
                    ProgressView(progressText)
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .navigationTitle("Speak og videoprøve")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let resumeID, review == nil {
                run(restoring: true) { try await api.videoReview(resumeID) }
            }
        }
        .onDisappear {
            operation?.cancel()
            clearVideo()
        }
        .onChange(of: lines) { _, value in
            if normalizedTranscript(value) != previewedLines { player?.pause() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { player?.pause() }
        }
    }

    private var progressText: String {
        switch review?.state {
        case "previewing": "Laver prøve i lav opløsning…"
        case "rendering": "Laver den færdige video…"
        default: "Finder replikker og tidspunkter…"
        }
    }

    private func script(_ review: PCVideoReview) -> some View {
        let transcript = normalizedTranscript(lines)
        return VStack(alignment: .leading, spacing: 16) {
            if lines.isEmpty {
                FadedDetailText("PC’en fandt ingen replikker til klippet. Du kan stadig se en prøve af klipningen.")
            } else {
                FadedDetailText("Ret replikkerne. Ryd tekstfeltet for at fjerne en replik.")
                ForEach(lines.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 8) {
                        if review.lines.indices.contains(index) {
                            let start = review.lines[index].start
                            let title = "Replik \(index + 1) · \(start.formatted(.number.precision(.fractionLength(1)))) sek."
                            if let player, previewedLines == transcript, start.isFinite, start >= 0 {
                                Button(title, systemImage: "play.circle") {
                                    player.pause()
                                    player.seek(to: CMTime(seconds: Double(start), preferredTimescale: 600))
                                }.frame(minHeight: 44).accessibilityHint("Gå til replikken i videoprøven")
                            } else { FadedFieldLabel(title) }
                        }
                        TextField("Replik \(index + 1)", text: $lines[index], axis: .vertical)
                            .lineLimit(2...4)
                            .textFieldStyle(.fadedTask)
                        if lines[index].unicodeScalars.count > 280 {
                            FadedDetailText("Forkort replikken til højst 280 tegn. Den tæller nu \(lines[index].unicodeScalars.count).")
                        }
                    }
                }
            }
            if let player, previewedLines == transcript {
                VideoPlayer(player: player).frame(height: 360)
                    .focusVideoPlayback(player)
                    .clipShape(.rect(cornerRadius: FadedRadius.card))
                if let file { StudioFrameTimeline(file: file, player: player).id(file) }
            } else if review.previewReady, review.previewLines == transcript {
                FadedSecondaryButton("Åbn videoprøven", icon: "play.rectangle") {
                    let draft = lines
                    run(preview: draft) { try await api.videoReview(review.id) }
                }.disabled(operation != nil)
            } else if previewedLines != nil || review.previewReady {
                FadedDetailText("Lav en ny videoprøve for at se de ændrede replikker.")
            }
            if review.previewReady || file != nil {
                FadedSecondaryButton("Slet videoprøve", icon: "trash", role: .destructive) {
                    deletePreview(review)
                }.disabled(operation != nil)
            }
            if let index = lines.firstIndex(where: { $0.unicodeScalars.count > 280 }) {
                FadedDetailText("Ret replik \(index + 1), før du laver en videoprøve.")
            }
            FadedSecondaryButton("Lav videoprøve", icon: "play.rectangle") {
                let draft = lines
                run(preview: draft) { try await api.renderVideoReview(review.id, lines: draft, preview: true) }
            }
            .disabled(operation != nil || lines.contains { $0.unicodeScalars.count > 280 })
            if player != nil, previewedLines == transcript {
                FadedPrimaryButton("Godkend og lav færdig video", icon: "checkmark") {
                    let draft = lines
                    run { try await api.renderVideoReview(review.id, lines: draft, preview: false) }
                }
                .disabled(operation != nil)
            }
        }
    }

    private func normalizedTranscript(_ values: [String]) -> [String] {
        values.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    }

    private func run(preview draft: [String]? = nil, restoring: Bool = false,
                     work: @escaping @MainActor () async throws -> PCVideoReview) {
        guard operation == nil else { return }
        notice = nil
        if draft != nil { clearVideo() }
        operation = Task {
            defer { operation = nil }
            do {
                var current = try await work()
                try Task.checkCancellation()
                review = current
                while current.busy {
                    try await Task.sleep(for: .seconds(2))
                    current = try await api.videoReview(current.id)
                    try Task.checkCancellation()
                    review = current
                }
                notice = current.message
                if restoring {
                    if let saved = current.previewLines, saved.count == current.lines.count {
                        lines = saved
                    } else {
                        lines = current.lines.map(\.text)
                    }
                }
                if let transcript = draft.map(normalizedTranscript) ?? (restoring ? current.previewLines : nil),
                   transcript.count == current.lines.count, current.previewReady, current.message == nil,
                   current.previewLines == nil || current.previewLines == transcript {
                    let downloaded = try await api.downloadVideoReview(current.id)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: downloaded)
                        return
                    }
                    file = downloaded
                    player = AVPlayer(url: downloaded)
                    previewedLines = transcript
                } else if draft == nil && lines.isEmpty {
                    lines = current.lines.map(\.text)
                }
            } catch is CancellationError {
                return
            } catch {
                if case let APIError.http(status, problem) = error {
                    notice = status == 404 ? "Videoprøven kræver den nye PC-opdatering eller er udløbet." : problem?.message
                }
                if notice == nil { notice = "PC’en kunne ikke færdiggøre videoprøven. Prøv igen." }
            }
        }
    }

    private func deletePreview(_ current: PCVideoReview) {
        guard operation == nil else { return }
        operation = Task {
            defer { operation = nil }
            do {
                if current.previewReady { review = try await api.deleteVideoReviewPreview(current.id) }
                try removeVideoCopy()
                notice = "Videoprøven er slettet."
            } catch {
                AppDiagnostics.record(error)
                notice = "Videoprøven kunne ikke slettes. Prøv igen."
            }
        }
    }

    private func removeVideoCopy() throws {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        previewedLines = nil
        if let file { try Media(url: file, demo: false).discardTemporaryCopy() }
        file = nil
    }

    private func clearVideo() {
        do { try removeVideoCopy() }
        catch { AppDiagnostics.record(error) }
    }
}

struct VideoQualitySource {
    let api: LiveAPI
    let jobID: String
}

@MainActor struct VideoVisualQualityReview: View {
    let url: URL
    let prompt: String?
    var onSeek: ((Double) -> Void)? = nil
    var onApplyPrompt: ((String) -> Void)? = nil

    @Environment(\.scenePhase) private var scenePhase
    @State private var request: UUID?
    @State private var result: AssistantVisualReview.VideoResult?
    @State private var status: String?
    @State private var showModels = false
    @State private var copied = false
    @State private var selectedArea: VideoVisualReport.Area?
    @State private var selectedTime: Double?

    var body: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                Label("Visuel videokontrol", systemImage: "viewfinder")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                if let result { report(result) }
                else {
                    FadedDetailText("Se efter billedstøj, afvigelser fra beskrivelsen og synlige brud mellem billedprøver. Analysen kører på din iPhone.")
                }
                if request != nil {
                    ProgressView(status ?? "Klargør billedprøver…").font(.callout)
                    FadedSecondaryButton("Stop kontrollen", icon: "stop.circle") { stop() }
                } else {
                    if let status { FadedDetailText(status) }
                    if PhoneModels.readyVisionModelIDs.isEmpty {
                        FadedDetailText("Billedkontrollen kræver en lokal model til billedanalyse.")
                        FadedSecondaryButton("Find en billedmodel", icon: "arrow.down.circle") { showModels = true }
                    } else {
                        FadedSecondaryButton(result == nil ? "Tjek videoen på iPhone" : "Vurder billedprøver igen",
                                             icon: "viewfinder") {
                            status = nil
                            request = UUID()
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showModels) { PhoneModelsView() }
        .task(id: request) {
            if let request { await analyze(request) }
        }
        .onChange(of: url) {
            result = nil
            status = nil
            copied = false
            selectedTime = nil
            request = nil
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { stop() } }
    }

    private func report(_ value: AssistantVisualReview.VideoResult) -> some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            FadedDetailText("\(value.samples.count) nedskalerede billedprøver · \(value.model)")
            ForEach(value.report.findings) { finding in
                VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                    Text(finding.area.title).font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
                    Text(finding.outcome.label).font(.caption.weight(.semibold))
                    Text(verbatim: finding.note).font(.callout)
                    if !finding.times.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: FadedSpacing.s) {
                                ForEach(finding.times, id: \.self) { time in
                                    Button {
                                        selectedArea = finding.area
                                        selectedTime = time
                                        onSeek?(time)
                                    } label: {
                                        Label(timeLabel(time), systemImage: "play.rectangle")
                                            .monospacedDigit().frame(minHeight: 44)
                                    }.buttonStyle(.bordered)
                                        .accessibilityLabel("Vis billedprøven ved " + timeLabel(time))
                                }
                            }
                        }.scrollIndicators(.hidden)
                    }
                    if selectedArea == finding.area,
                       let sample = value.samples.first(where: { $0.time == selectedTime }) {
                        Image(uiImage: sample.image)
                            .resizable().scaledToFit().frame(maxHeight: 220)
                            .clipShape(.rect(cornerRadius: FadedRadius.small))
                            .accessibilityLabel("Billedprøve ved " + timeLabel(sample.time))
                    }
                    if finding.outcome == .issue { FadedDetailText(finding.area.nextStep) }
                }
                .padding(FadedSpacing.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fadedGlassSurface(radius: FadedRadius.medium)
            }
            FadedDetailText("Billedprøverne viser enkelte tidspunkter. Lyd, bevægelse og flimmer mellem prøverne er uden for vurderingen.")
            if let correction = value.report.correction {
                Text("Forslag til næste video").font(.subheadline.bold())
                Text(verbatim: correction).font(.callout).textSelection(.enabled)
                if let revised = value.report.revisedPrompt(from: value.prompt), let onApplyPrompt {
                    FadedSecondaryButton("Brug i næste beskrivelse", icon: "text.badge.plus") { onApplyPrompt(revised) }
                }
                Button(copied ? "Forslag kopieret" : "Kopiér forslaget", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = correction
                    copied = true
                }.frame(minHeight: 44)
            }
        }
    }

    private func timeLabel(_ time: Double) -> String {
        time.formatted(.number.precision(.fractionLength(2))) + " sek."
    }

    private func stop() {
        guard request != nil else { return }
        request = nil
        status = "Vurderingen er stoppet. Videoen ligger stadig klar."
    }

    private func analyze(_ id: UUID) async {
        defer { if request == id { request = nil } }
        do {
            let checked = try await AssistantVisualReview.generatedVideo(url, prompt: prompt) {
                if request == id { status = $0 }
            }
            try Task.checkCancellation()
            guard request == id else { return }
            result = checked
            status = nil
            copied = false
            selectedTime = nil
        } catch {
            guard !Task.isCancelled, request == id else { return }
            switch error {
            case LocalComputeError.busy: status = "En anden lokal AI-opgave kører. Prøv igen, når den er færdig."
            case LocalComputeError.lowMemory: status = "iPhone har for lidt ledig arbejdshukommelse til vurderingen lige nu."
            case PhoneModelError.unavailable: status = "Hent en lokal model til billedanalyse for at kontrollere videoen."
            case AssistantVisualReview.VideoFailure.unreadableSamples:
                status = "Der kunne ikke hentes nok billedprøver fra videoen."
            case AssistantVisualReview.VideoFailure.unreadableReport:
                status = "Billedmodellen gav ingen læsbar vurdering. Du kan afspille videoen og prøve kontrollen igen."
            default:
                AppDiagnostics.record(error)
                status = "Billedkontrollen kunne ikke gennemføres lige nu. Du kan stadig afspille videoen."
            }
        }
    }
}

struct VideoQualityResultView: View {
    let source: VideoQualitySource
    @State private var receipt: VideoQualityReceipt?
    @State private var errorMessage: String?
    @State private var attempt = 0
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let receipt {
                if receipt.outcome == .unavailable {
                    FadedDetailText("Der er ingen gemt filkontrol for dette job.")
                } else {
                    DisclosureGroup(isExpanded: $expanded) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(receipt.checks.enumerated()), id: \.offset) { _, check in
                                if let label = check.label {
                                    LabeledContent(label, value: check.result)
                                }
                            }
                            if let message = receipt.message, !message.isEmpty { FadedDetailText(message) }
                        }
                        .font(.callout)
                    } label: {
                        switch receipt.outcome {
                        case .passed: Label("Videofilen er kontrolleret", systemImage: "checkmark.circle")
                        case .failed: Label("Fejl i videofilen", systemImage: "exclamationmark.circle")
                        case .partial, .unavailable: Label("Filkontrollen er ufuldstændig", systemImage: "info.circle")
                        }
                    }
                }
            } else if let errorMessage {
                FadedDetailText(errorMessage)
                Button("Hent filkontrollen igen") { attempt += 1 }
            } else {
                ProgressView("Henter filkontrol fra PC’en…").font(.callout)
            }
        }
        .task(id: "\(source.api.queueTargetID)/\(source.jobID)/\(attempt)") {
            receipt = nil
            errorMessage = nil
            do {
                guard validWireID(source.jobID) else { throw APIError.input }
                let result: VideoQualityReceipt = try await source.api.moduleJSON(
                    "video-jobs/" + source.jobID + "/quality", timeout: 12)
                try Task.checkCancellation()
                receipt = result
                expanded = result.outcome == .failed || result.outcome == .partial
            } catch {
                guard !Task.isCancelled else { return }
                if case APIError.http(404, _) = error {
                    errorMessage = "PC’en har ingen filkontrol for dette job."
                } else {
                    errorMessage = "Filkontrollen kunne ikke hentes. " + AppErrorPresentation(error).title
                }
            }
        }
    }
}

struct Preview: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let media: Media
    var savedFolder: URL? = nil
    var onDelete: (() -> Void)? = nil
    // An inspection borrows an existing clip and never manages its file.
    var inspectionTitle: String? = nil
    var inspectionOriginal: URL? = nil
    @State private var player: AVPlayer?
    @State private var invalid = false
    @State private var audioReady = false
    @State private var inspectionRatio: CGFloat = 16.0 / 9.0
    @State private var showingOriginal = false
    @State private var attempt = 0
    @State private var confirmDeletion = false
    @State private var deletionError = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if inspectionTitle != nil { FadedDetailText("Forhåndsvisning · Klip") }
                Text(inspectionTitle ?? (media.demo ? "Testvideo · Demo" : "Din video"))
                    .font(.title.bold()).accessibilityAddTraits(.isHeader)
                Button("Luk") { dismiss() }.frame(minHeight: 48)
                if let source = media.quality { VideoQualityResultView(source: source) }
                if invalid {
                    FadedEmptyState(icon: "exclamationmark.circle", title: "Videoen kan ikke afspilles",
                                    detail: "Kontrollér, at videoen ligger på iPhone, og prøv igen.",
                                    actionTitle: "Prøv igen") {
                        invalid = false
                        attempt += 1
                    }
                }
                else if let player {
                    if showingOriginal {
                        FadedDetailText("Den redigerede version kunne ikke åbnes. Du ser originalen.")
                    }
                    VideoPlayer(player: player).aspectRatio(inspectionTitle == nil ? 9.0 / 16.0 : inspectionRatio, contentMode: .fit)
                        .frame(maxHeight: 540).accessibilityLabel("Videoafspiller")
                        .focusVideoPlayback(player)
                    if inspectionTitle == nil { managedPlaybackControls(player) }
                    if inspectionTitle == nil, !media.demo {
                        StudioFrameTimeline(file: media.url, player: player).id(media.url)
                        VideoVisualQualityReview(url: media.url, prompt: nil, onSeek: { seconds in
                            player.pause()
                            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                                        toleranceBefore: .zero, toleranceAfter: .zero)
                        })
                    }
                } else { LoadingSkeleton(label: "Åbner video…") }
                if inspectionTitle == nil, !media.demo {
                    FadedSecondaryButton(savedFolder == nil ? "Slet preview fra telefonen" : "Slet video fra telefonen",
                                         icon: "trash", role: .destructive) { confirmDeletion = true }
                }
            }.padding(FadedSpacing.edge)
        }
        .background { if inspectionTitle != nil { FadedBackground() } }
        .task(id: attempt) {
            do {
                let source: (asset: AVURLAsset, track: AVAssetTrack)
                let original: Bool
                do {
                    source = try await playableAsset(at: media.url)
                    original = false
                } catch is CancellationError {
                    return
                } catch {
                    try Task.checkCancellation()
                    guard inspectionTitle != nil, let inspectionOriginal, inspectionOriginal != media.url else { throw error }
                    source = try await playableAsset(at: inspectionOriginal)
                    original = true
                }
                if inspectionTitle != nil {
                    if let size = try? await source.track.load(.naturalSize),
                       let transform = try? await source.track.load(.preferredTransform) {
                        let oriented = CGRect(origin: .zero, size: size).applying(transform)
                        let ratio = abs(oriented.width / oriented.height)
                        if ratio.isFinite, ratio > 0 { inspectionRatio = ratio }
                    }
                }
                try Task.checkCancellation()
                showingOriginal = original
                let preview = AVPlayer(playerItem: AVPlayerItem(asset: source.asset))
                preview.isMuted = false
                preview.volume = 1
                player = preview
                if inspectionTitle == nil { activateAudio() }
            } catch is CancellationError {
                return
            } catch {
                AppDiagnostics.record(error)
                if !Task.isCancelled { invalid = true }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { player?.pause() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notice in
            guard let raw = notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began { player?.pause(); audioReady = false }
            if type == .ended, inspectionTitle == nil { activateAudio() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notice in
            if notice.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ==
                AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { player?.pause() }
        }
        .onDisappear {
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            if inspectionTitle == nil, !media.demo, savedFolder == nil {
                do { try media.discardTemporaryCopy() }
                catch { AppDiagnostics.record(error) }
            }
            if inspectionTitle == nil, !MusicPlayer.shared.canPause {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
        .confirmationDialog("Slet kopien fra telefonen?", isPresented: $confirmDeletion) {
            Button("Slet fra telefonen", role: .destructive) { deleteCopy() }
        }
        .alert("Videoen kunne ikke slettes.", isPresented: $deletionError) {
            Button("OK", role: .cancel) { }
        }
    }

    private func playableAsset(at url: URL) async throws -> (asset: AVURLAsset, track: AVAssetTrack) {
        try LocalFileStore.checkedFileSize(url, maximumBytes: Int.max)
        let asset = AVURLAsset(url: url)
        let playable = try await asset.load(.isPlayable)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        try Task.checkCancellation()
        guard playable, let track = tracks.first else { throw CocoaError(.fileReadCorruptFile) }
        return (asset, track)
    }

    @ViewBuilder private func managedPlaybackControls(_ player: AVPlayer) -> some View {
        if !audioReady { Text("Lydudgangen kunne ikke aktiveres. Prøv igen.") }
        Button("Afspil fra starten") {
            activateAudio()
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { completed in
                if completed { player.play() }
            }
        }.frame(minHeight: 48)
        ShareLink(item: media.url) { Text("Del video").frame(minHeight: 48) }
            .buttonStyle(.bordered)
    }

    private func deleteCopy() {
        guard inspectionTitle == nil, !media.demo else { return }
        player?.pause()
        do {
            if savedFolder?.standardizedFileURL == LumiVideoLibrary.folder.standardizedFileURL {
                try LumiVideoLibrary.remove(media.url)
                SavedVideoFavorites.remove(media.url)
            } else if let savedFolder {
                try LocalFileStore(root: savedFolder).delete(media.url)
                if savedFolder.standardizedFileURL.path == PhoneVideoStudio.publicOutput.standardizedFileURL.path {
                    PhoneVideoStudio.forgetRecipe(media.url)
                }
            }
            else { try media.discardTemporaryCopy() }
            onDelete?()
            dismiss()
        } catch {
            AppDiagnostics.record(error)
            deletionError = true
        }
    }

    private func activateAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
            audioReady = true
        } catch { AppDiagnostics.record(error); audioReady = false }
    }
}

@MainActor private extension View {
    func focusVideoPlayback(_ player: AVPlayer) -> some View {
        onReceive(player.publisher(for: \.timeControlStatus).removeDuplicates().receive(on: RunLoop.main)) { status in
            guard status == .playing, player.timeControlStatus == .playing else { return }
            NotificationCenter.default.post(name: Notification.Name("FadedAILocalVideoPlaying"), object: nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("FadedAIMusicPlaying"))) { _ in
            player.pause()
        }
    }
}

extension Home {
    func videoJobShareSheet(_ result: Media) -> some View {
        VStack {
            ShareLink(item: result.url) {
                Label("Del video", systemImage: "square.and.arrow.up").frame(minHeight: 48)
            }.buttonStyle(FadedButtonStyle(kind: .secondary))
            if !result.demo {
                FadedSecondaryButton("Slet preview fra telefonen", icon: "trash", role: .destructive) {
                    do {
                        try result.discardTemporaryCopy()
                        shareResult = nil
                    } catch { AppDiagnostics.record(error); localDeletionError = true }
                }
            }
        }
        .padding()
        .alert("Previewet kunne ikke slettes.", isPresented: $localDeletionError) {
            Button("OK", role: .cancel) { }
        }
        .onDisappear {
            if !result.demo {
                do { try result.discardTemporaryCopy() }
                catch { AppDiagnostics.record(error) }
            }
        }
    }
}
