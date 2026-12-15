import AVKit
import SwiftUI

struct GamingClipChat: View {
    let clip: GamingClip
    var initialInstruction = ""
    var comparisonClip: GamingClip? = nil
    var initialHighlights = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var editor = GamingClipRevision()
    @StateObject private var audio = GamingSoundtrack()
    @State private var dictation = ChatDictation()
    @State private var player: AVPlayer?
    @State private var highlightPlayer: AVPlayer?
    @State private var highlightItemStatus: AVPlayerItem.Status = .unknown
    @State private var openedHighlights = false
    @State private var showModels = false
    @State private var listening: Task<Void, Never>?
    @State private var playsOriginal = false
    @State private var sourceRange: CMTimeRange?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(clip.title).font(.title2.bold())
                    highlightSection
                    Text("Beskriv klipning, slowmotion i slutningen eller lyd. Agenten arbejder på din iPhone og viser resultatet før gemning.").foregroundStyle(.secondary)
                    if let player { VideoPlayer(player: player).frame(height: 230).clipShape(RoundedRectangle(cornerRadius: 18)) }
                    if let preview = editor.preview, let plan = editor.plan, let range = sourceRange {
                        previewComparison(preview, plan: plan, range: range)
                    } else if comparisonClip != nil || clip.edited != nil {
                        HStack {
                            Button("Før ændringen", systemImage: "film") {
                                let url = comparisonClip.flatMap { $0.id != clip.id ? GamingClipStorage.shared.playback($0) : nil }
                                    ?? GamingClipStorage.shared.original(clip)
                                highlightPlayer?.pause()
                                player?.pause(); player = AVPlayer(url: url); playsOriginal = true
                            }
                            Button("Nyeste version", systemImage: "film.stack") {
                                highlightPlayer?.pause()
                                player?.pause(); player = AVPlayer(url: GamingClipStorage.shared.playback(editor.saved ?? clip)); playsOriginal = false
                            }
                        }.buttonStyle(.bordered).disabled(editor.busy)
                        Text(playsOriginal ? "Viser klippet før ændringen" : "Viser nyeste gemte version").font(.caption).foregroundStyle(.secondary)
                    }
                    if let range = sourceRange {
                        ClipTimelineControls(duration: range.duration.seconds, plan: editor.plan) { start, end in
                            pauseClipPlayback()
                            audio.stopPreview()
                            editor.trim(from: start, to: end, duration: range.duration.seconds, mix: audio.mix)
                        }
                        .disabled(editor.busy || audio.busy || audio.recording || dictation.active)
                    }
                    ForEach(Array(editor.history.enumerated()), id: \.offset) { _, message in
                        Text(message).padding(14).frame(maxWidth: .infinity, alignment: .leading).fadedGlassSurface(radius: 18)
                    }
                    TextField("Fx fjern de første 5 sekunder og gør de sidste 3 langsomme", text: $editor.draft, axis: .vertical)
                        .lineLimit(2...5).padding(14).fadedGlassSurface(radius: 18).disabled(editor.busy)
                    HStack {
                        Button(dictation.microphoneLabel, systemImage: dictation.active ? "stop.circle" : "mic") {
                            if dictation.active { dictation.finishInput() }
                            else {
                                pauseClipPlayback(); audio.stopPreview()
                                listening = Task { await dictation.startInChat(draft: { editor.draft }, update: { editor.draft = $0 }) }
                            }
                        }.disabled(editor.busy || audio.busy || audio.recording)
                        Spacer()
                        Button("Lav forslag", systemImage: "arrow.up") {
                            pauseClipPlayback(); audio.stopPreview(); editor.propose(for: clip, soundtrack: audio)
                        }.buttonStyle(.borderedProminent).disabled(editor.busy || audio.busy || audio.recording || dictation.active || editor.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if let problem = dictation.problem { Text(problem).font(.caption) }
                    if let status = dictation.offlineStatus { Text(status).font(.caption) }
                    if let plan = editor.plan {
                        Text(plan.summary).font(.callout.bold())
                        Toggle("Brug den valgte musik", isOn: Binding(get: { editor.plan?.useMusic ?? false }, set: { editor.useMusic($0) })).disabled(editor.busy)
                        DisclosureGroup("Musik og speak") { GamingSoundtrackView(audio: audio) }.disabled(editor.busy || dictation.active)
                        if editor.busy {
                            if let progress = editor.fraction { ProgressView(value: progress) }
                            else { ProgressView() }
                            if !editor.backgroundHint.isEmpty {
                                Text(editor.backgroundHint).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Button("Lav forhåndsvisning", systemImage: "play.rectangle") {
                            pauseClipPlayback(); audio.stopPreview(); editor.render(clip: clip, mix: audio.mix)
                        }.buttonStyle(.borderedProminent).disabled(editor.busy || audio.busy || audio.recording || dictation.active)
                    }
                    if editor.busy && !editor.highlighting { Button("Stop", role: .destructive) { editor.cancel() } }
                    if !editor.status.isEmpty { Text(editor.status).font(.callout) }
                    if !editor.visualReview.isEmpty { Text(editor.visualReview).font(.footnote).textSelection(.enabled) }
                    if editor.preview != nil && editor.saved == nil {
                        Button("Gem som ny version", systemImage: "square.and.arrow.down") { editor.save(clip: clip) }.disabled(editor.busy)
                        Button("Fortryd forhåndsvisning", role: .destructive) { player?.pause(); editor.discardPreview() }.disabled(editor.busy)
                    }
                    if let saved = editor.saved { ShareLink(item: GamingClipStorage.shared.playback(saved)) { Label("Del den nye version", systemImage: "square.and.arrow.up") } }
                }.padding(FadedSpacing.edge)
            }.background { FadedBackground(variant: .clips) }
                .navigationTitle("Ret klippet i chat").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { editor.cancel(); dismiss() } } }
        }
        .sheet(isPresented: $showModels) { PhoneModelsView() }
        .task(id: clip.id) {
            sourceRange = nil
            let asset = AVURLAsset(url: GamingClipStorage.shared.playback(clip))
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let range = try? await track.load(.timeRange),
                  range.start.seconds.isFinite, range.duration.seconds.isFinite,
                  range.duration.seconds >= 0.1, !Task.isCancelled else { return }
            sourceRange = range
        }
        .onAppear {
            if player == nil { player = AVPlayer(url: GamingClipStorage.shared.playback(clip)) }
            if !initialInstruction.isEmpty, editor.draft.isEmpty, editor.history.isEmpty {
                editor.draft = initialInstruction; editor.propose(for: clip, soundtrack: audio)
            } else if initialHighlights && !openedHighlights {
                openedHighlights = true
                editor.findHighlights(in: clip)
            }
            AssistantContextStore.shared.publish(.init(id: "clip:" + clip.id.uuidString, kind: .clip, title: clip.title,
                fields: [.init(name: "duration", value: String(clip.duration))]))
        }
        .onChange(of: editor.highlightItem) { _, item in
            highlightPlayer?.pause()
            highlightPlayer?.replaceCurrentItem(with: nil)
            highlightItemStatus = item?.status ?? .unknown
            highlightPlayer = item.map { AVPlayer(playerItem: $0) }
        }
        .onChange(of: editor.preview) { _, url in
            player?.pause(); player = AVPlayer(url: url ?? GamingClipStorage.shared.playback(clip))
            playsOriginal = false
        }
        .onChange(of: editor.saved?.id) { _, _ in
            if let saved = editor.saved {
                AssistantContextStore.shared.publish(.init(id: "clip:" + saved.id.uuidString, kind: .clip, title: saved.title,
                    fields: [.init(name: "duration", value: String(saved.duration))]))
            }
        }
        .onChange(of: audio.mix) { _, value in editor.updateAudio(value) }
        .onChange(of: phase) { _, value in
            if value == .background {
                editor.enteredBackground()
                listening?.cancel(); dictation.stop(); pauseClipPlayback(); audio.leave()
            } else if value == .active {
                editor.reviewWhenActive()
            }
        }
        .onDisappear { editor.cancel(); listening?.cancel(); dictation.stop(); pauseClipPlayback(); audio.leave() }
    }

    private func previewComparison(_ preview: URL, plan: GamingEditPlan, range: CMTimeRange) -> some View {
        Picker("Sammenlign klip", selection: Binding(
            get: { playsOriginal }, set: { source in
                guard source != playsOriginal else { return }
                let current = player?.currentTime().seconds ?? 0
                let time = GamingClipTimeline.switchTime(for: plan, current: current, sourceStart: range.start.seconds,
                                                        duration: range.duration.seconds, showingSource: playsOriginal)
                pauseClipPlayback()
                audio.stopPreview()
                let next = AVPlayer(url: source ? GamingClipStorage.shared.playback(clip) : preview)
                if let time {
                    next.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                }
                player = next
                playsOriginal = source
            }
        )) {
            Text("A · Før klipning").tag(true)
            Text("B · Resultat").tag(false)
        }.pickerStyle(.segmented).disabled(editor.busy || audio.recording || dictation.active)
    }

    private var highlightSection: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Højdepunkter").font(.headline).accessibilityAddTraits(.isHeader)
                Text("AI foreslår udsnit ud fra billedprøver af klippet. Den vurderer hverken lyden eller alt, der sker mellem billederne.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if PhoneModels.readyVisionModelIDs.isEmpty {
                    Button("Hent en lokal model til billedanalyse", systemImage: "arrow.down.circle") {
                        pauseClipPlayback(); showModels = true
                    }.buttonStyle(.bordered).frame(minHeight: 44)
                        .disabled(editor.busy || audio.recording || audio.busy || dictation.active)
                } else {
                    Button(editor.highlightScan == nil ? "Find højdepunkter på iPhone" : "Find nye forslag",
                           systemImage: "sparkles") {
                        pauseClipPlayback(); audio.stopPreview(); editor.findHighlights(in: clip)
                    }.buttonStyle(.bordered).frame(minHeight: 44)
                        .disabled(editor.busy || audio.recording || audio.busy || dictation.active)
                }
                if !editor.highlightStatus.isEmpty {
                    if editor.highlighting {
                        ProgressView(editor.highlightStatus)
                        Button("Stop", role: .destructive) { editor.cancel() }.frame(minHeight: 44)
                    }
                    else { Text(editor.highlightStatus).font(.subheadline) }
                }
                if let scan = editor.highlightScan {
                    Text("\(scan.sampleCount) billedprøver · \(scan.model)")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(scan.options) { option in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(option.timeLabel).font(.subheadline.weight(.semibold)).monospacedDigit()
                            Text(verbatim: option.observation).font(.subheadline)
                            Text(String(format: "Billedprøve ved %.1f sek.", option.frameTime))
                                .font(.caption).foregroundStyle(.secondary)
                            Button("Forhåndsvis udsnit", systemImage: "play.rectangle") {
                                pauseClipPlayback(); audio.stopPreview(); editor.openHighlight(option, from: clip)
                            }.buttonStyle(.plain).frame(minHeight: 44)
                                .disabled(editor.busy || audio.busy || audio.recording || dictation.active)
                            if let highlightPlayer, let item = editor.highlightItem, editor.highlightSelection == option {
                                highlightPreview(player: highlightPlayer, item: item)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).fadedGlassSurface(radius: 14)
                    }
                }
            }
        }
    }

    @ViewBuilder private func highlightPreview(player preview: AVPlayer, item: AVPlayerItem) -> some View {
        VideoPlayer(player: preview)
            .frame(height: 230).clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityLabel("Det foreslåede videoudsnit")
            .onReceive(preview.publisher(for: \.timeControlStatus).removeDuplicates().receive(on: RunLoop.main)) { state in
                guard editor.highlightItem === item, state == .playing, preview.timeControlStatus == .playing else { return }
                player?.pause()
                NotificationCenter.default.post(name: Notification.Name("FadedAILocalVideoPlaying"), object: nil)
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("FadedAIMusicPlaying"))) { _ in
                preview.pause()
            }
            .onReceive(item.publisher(for: \.status).receive(on: RunLoop.main)) { status in
                if editor.highlightItem === item { highlightItemStatus = status }
            }
        if highlightItemStatus == .failed {
            Text("Udsnittet kunne ikke afspilles. Prøv at åbne det igen.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        Button("Brug tidsintervallet", systemImage: "scissors") {
            preview.pause()
            editor.useHighlight()
        }.buttonStyle(.borderedProminent).frame(minHeight: 44)
            .disabled(highlightItemStatus != .readyToPlay || editor.busy || audio.busy || audio.recording || dictation.active)
    }

    private func pauseClipPlayback() {
        player?.pause()
        highlightPlayer?.pause()
    }
}

/// Draft only. An explicit tap updates the same checked plan used by chat and highlights.
private struct ClipTimelineControls: View {
    let duration: Double
    let plan: GamingEditPlan?
    let apply: (Double, Double) -> Void
    @State private var start = 0.0
    @State private var end = 0.0

    var body: some View {
        let minimum = min(duration, max(0.11, plan?.slowLast ?? 0))
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                GeometryReader { area in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.secondary.opacity(0.24))
                        Capsule().fill(Color.accentColor)
                            .frame(width: area.size.width * CGFloat(max(0, end - start) / duration))
                            .offset(x: area.size.width * CGFloat(start / duration))
                    }
                }.frame(height: 12).accessibilityHidden(true)
                Text(String(format: "Fra %.1f til %.1f sek. · %.1f sek. valgt", start, end, max(0, end - start)))
                    .font(.subheadline.monospacedDigit())
                Slider(value: Binding(get: { start }, set: { start = max(0, min($0, end - minimum)) }),
                       in: 0...duration) { Text("Start på udsnit") }
                    .accessibilityValue(String(format: "%.1f sekunder", start))
                Slider(value: Binding(get: { end }, set: { end = min(duration, max($0, start + minimum)) }),
                       in: 0...duration) { Text("Slut på udsnit") }
                    .accessibilityValue(String(format: "%.1f sekunder", end))
                if (plan?.slowLast ?? 0) > 0 {
                    Text("Udsnittet skal være langt nok til den valgte slowmotion.").font(.caption)
                }
                Text("Vælg tiden i klippet før ændringerne. En ny markering erstatter kun dit forslag.").font(.footnote)
                HStack {
                    Button("Hele klippet") { start = 0; end = duration }
                    Spacer()
                    Button("Brug udsnit") { apply(start, end) }
                        .buttonStyle(.borderedProminent)
                        .disabled(end - start < 0.1 || (plan?.trimStart == start && plan?.trimEnd == end))
                }.frame(minHeight: 44)
            }.padding(.top, FadedSpacing.s)
        } label: {
            Label("Justér tidslinjen", systemImage: "timeline.selection").frame(minHeight: 44)
        }
        .padding(.horizontal, FadedSpacing.m)
        .fadedGlassSurface(radius: 16)
        .onChange(of: plan, initial: true) { _, next in
            start = min(duration, max(0, next?.trimStart ?? 0))
            end = min(duration, next?.trimEnd ?? duration)
        }
    }
}
