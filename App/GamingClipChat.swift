import AVKit
import Combine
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
    @State private var restoredPlan = false
    @State private var pendingPlanSave: Task<Void, Never>?
    @State private var showModels = false
    @State private var listening: Task<Void, Never>?
    @State private var playsOriginal = false
    @State private var showSound = false
    @State private var sourceRange: CMTimeRange?
    @State private var clipFrameRate: Float = 0
    // Plan 5 (07B): klippets kapitler, redigeret i tidslinjekontrollen og
    // gemt på selve klippet via GamingClipLibrary.
    @State private var chapters: [GamingClip.Chapter] = []
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(clip.title).font(.title2.bold())
                    if let player {
                        VideoPlayer(player: player).aspectRatio(1.25, contentMode: .fit)
                            .frame(maxHeight: 420).clipShape(RoundedRectangle(cornerRadius: 14))
                            .disabled(audio.recording || audio.busy || dictation.active)
                    }
                    if initialHighlights { highlightSection }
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
                        }.buttonStyle(.bordered).disabled(editor.busy || audio.recording || audio.busy || dictation.active)
                        Text(playsOriginal ? "Viser klippet før ændringen" : "Viser nyeste gemte version").font(.caption).foregroundStyle(.secondary)
                    }
                    if let range = sourceRange {
                        ClipTimelineControls(duration: range.duration.seconds, plan: editor.plan,
                                             source: GamingClipStorage.shared.playback(clip),
                                             frameRate: clipFrameRate,
                                             chapters: chapters,
                                             highlights: editor.highlightScan?.options ?? [],
                                             onChaptersChange: { updated in
                                                 chapters = updated
                                                 Task { await GamingClipLibrary.shared.setChapters(updated, for: clip) }
                                             }, soundOpen: $showSound) { start, end, rate in
                            pauseClipPlayback()
                            audio.stopPreview()
                            editor.trim(from: start, to: end, duration: range.duration.seconds, mix: audio.mix, rate: rate)
                        }
                        .disabled(editor.busy || audio.busy || audio.recording || dictation.active)
                    }
                    if showSound || sourceRange == nil || audio.recording {
                        DisclosureGroup("Musik og speak", isExpanded: Binding(
                            get: { showSound || audio.recording },
                            set: { if !audio.recording && !audio.busy { showSound = $0 } }
                        )) {
                            GamingSoundtrackView(audio: audio)
                        }.disabled(editor.busy || dictation.active)
                    }
                    if !initialHighlights { highlightSection }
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
                        FadedPrimaryButton("Gem som ny version", icon: "square.and.arrow.down") { editor.save(clip: clip) }
                            .disabled(editor.busy || audio.busy || audio.recording || dictation.active)
                        Button("Fortryd forhåndsvisning", role: .destructive) { player?.pause(); editor.discardPreview() }.disabled(editor.busy)
                    }
                    if let saved = editor.saved { ShareLink(item: GamingClipStorage.shared.playback(saved)) { Label("Del den nye version", systemImage: "square.and.arrow.up") } }
                }.padding(FadedSpacing.edge)
            }.background { FadedBackground(variant: .clips) }
                .navigationTitle("Klip").navigationBarTitleDisplayMode(.inline)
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
            clipFrameRate = (try? await track.load(.nominalFrameRate)) ?? 0
            sourceRange = range
            if !restoredPlan {
                audio.restoreMusic(clip)
                restoredPlan = true
            }
            // Plan 11 (05B): gendan den autosavede chat-plan som startplan
            // i stedet for en tom plan, når chatten åbnes igen.
            if editor.plan == nil, let savedPlan = clip.chatPlan {
                editor.restoreChatPlan(savedPlan, duration: range.duration.seconds)
            }
            if showSound && editor.plan == nil && !editor.busy {
                editor.trim(from: 0, to: range.duration.seconds, duration: range.duration.seconds, mix: audio.mix)
            }
        }
        .onAppear {
            chapters = clip.chapters ?? []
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
        .onChange(of: audio.mix) { _, value in
            editor.updateAudio(value)
            schedulePlanSave()
        }
        .onChange(of: editor.plan) { _, _ in schedulePlanSave() }
        .onChange(of: showSound) { _, _ in
            pauseClipPlayback()
            audio.stopPreview()
        }
        .onChange(of: audio.recording || audio.busy) { _, active in
            if active { pauseClipPlayback() }
        }
        .onChange(of: phase) { _, value in
            if value == .background {
                schedulePlanSave(immediate: true)
                editor.enteredBackground()
                listening?.cancel(); dictation.stop(); pauseClipPlayback(); audio.leave()
            } else if value == .active {
                editor.reviewWhenActive()
            }
        }
        .onDisappear { schedulePlanSave(immediate: true); editor.cancel(); listening?.cancel(); dictation.stop(); pauseClipPlayback(); audio.leave() }
    }

    private func schedulePlanSave(immediate: Bool = false) {
        guard restoredPlan else { return }
        pendingPlanSave?.cancel()
        let plan = editor.plan
        let track = audio.chatMusic
        let file = audio.mix.music
        pendingPlanSave = Task { @MainActor [audio] in
            if !immediate { try? await Task.sleep(for: .milliseconds(500)) }
            guard !Task.isCancelled else { return }
            // Keep the scratch-file owner alive until storage finishes copying.
            defer { withExtendedLifetime(audio) {} }
            await GamingClipLibrary.shared.setChatPlan(plan, for: clip, music: track, source: file)
        }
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
                    // QoL 07-3 (Plan 5): dansk hovedtekst, modellen kun som detalje.
                    Text("Undersøgte \(scan.sampleCount) billeder fra klippet")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Model: \(scan.model)")
                        .font(.caption2).foregroundStyle(.secondary)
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
    var source: URL? = nil
    var frameRate: Float = 0
    // Plan 5 (07B): kapitler er valgfrie — uden callback vises sektionen ikke.
    var chapters: [GamingClip.Chapter] = []
    var highlights: [GamingHighlight] = []
    var onChaptersChange: (([GamingClip.Chapter]) -> Void)? = nil
    @Binding var soundOpen: Bool
    let apply: (Double, Double, Double?) -> Void
    private func tool(_ name: String, _ symbol: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.title3)
            Text(name).font(.caption).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, minHeight: 66).fadedGlassSurface(radius: 12)
    }
    @Environment(\.fadedPalette) private var palette
    @State private var start = 0.0
    @State private var end = 0.0
    @State private var draggingStart: Bool?
    @State private var fineTune = false
    // Runde D (07A): rigtige billedprøver fra klippet selv, ikke dekoration.
    @State private var frames: [UIImage] = []
    // Plan 5 (07B): lydtoppe fra klippets eget lydspor; tom = intet lydspor.
    @State private var peaks: [Float] = []
    // QoL 07-2 (Plan 5): sidst brugte udsnitslængde som genvej.
    @AppStorage("fadedai.clips.lastTrimLength") private var lastTrimLength = 0.0

    var body: some View {
        let minimum = min(duration, max(0.11, plan?.slowsEntireSelection == true ? 0 : (plan?.slowLast ?? 0)))
        return VStack(alignment: .leading, spacing: 8) {
            if frames.count == 6 {
                GeometryReader { area in
                    let width = max(1, area.size.width - 16)
                    let left = width * CGFloat(start / duration)
                    let right = width * CGFloat(end / duration)
                    HStack(spacing: 0) {
                        ForEach(Array(frames.enumerated()), id: \.offset) { _, image in
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: width / 6, height: 56).clipped()
                        }
                    }.clipShape(.rect(cornerRadius: 8))
                    .overlay(alignment: .leading) {
                        HStack(spacing: 0) {
                            Color.black.opacity(0.55).frame(width: left)
                            Rectangle().strokeBorder(palette.cyan, lineWidth: 3).frame(width: max(0, right - left))
                            Color.black.opacity(0.55).frame(width: max(0, width - right))
                        }
                    }
                    .overlay(alignment: .leading) {
                        ForEach(0..<2, id: \.self) { i in
                            Capsule().fill(.white).frame(width: 14, height: 64)
                                .overlay { Capsule().fill(.black).frame(width: 3, height: 16) }
                                .offset(x: (i == 0 ? left : right) - 7)
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 8).onChanged { drag in
                        if draggingStart == nil {
                            draggingStart = abs(drag.startLocation.x - 8 - left) < abs(drag.startLocation.x - 8 - right)
                            fineTune = true
                        }
                        let time = Double((drag.location.x - 8) / width) * duration
                        if draggingStart == true { start = max(0, min(time, end - minimum)) }
                        else { end = min(duration, max(time, start + minimum)) }
                    }.onEnded { _ in draggingStart = nil })
                }
                .frame(height: 64).accessibilityHidden(true)
            }
                // Plan 5 (07B): lydbølge fra klippets eget lydspor — kun
                // når sporet findes og gav toppe; ellers vises ingenting.
                if !peaks.isEmpty {
                    HStack(alignment: .center, spacing: 2) {
                        ForEach(Array(peaks.enumerated()), id: \.offset) { _, peak in
                            RoundedRectangle(cornerRadius: 1).fill(palette.cyan.opacity(0.7))
                                .frame(maxWidth: .infinity).frame(height: max(2, CGFloat(peak) * 26))
                        }
                    }.frame(height: 28).accessibilityLabel("Lydbølge fra klippet")
                }
            HStack(spacing: 8) {
                Button { fineTune.toggle() } label: { tool("Klip", "scissors") }
                Menu {
                    ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { rate in
                        Button(rate == 1 ? "Normal" : "\(rate.formatted())×") {
                            apply(start, end, rate)
                        }
                    }
                } label: {
                    tool(plan?.slowsEntireSelection == true ? "\(plan?.slowRate.formatted() ?? "")×" : "Hastighed", "speedometer")
                }.accessibilityLabel("Hastighed")
                    .disabled(end - start < 0.1)
                Button {
                    if !soundOpen && (plan?.trimStart != start || plan?.trimEnd != end) { apply(start, end, nil) }
                    soundOpen.toggle()
                } label: { tool("Speak", "mic") }
            }.buttonStyle(MusePress())
            DisclosureGroup(isExpanded: $fineTune) {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                // Plan 5 (07B): kapitelrække under billedstrimlen. Spring
                // sætter udsnittets start til kapitlets rigtige tidskode.
                if let onChaptersChange {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Kapitler").font(.subheadline.weight(.semibold))
                        ForEach(Array(chapters.enumerated()), id: \.offset) { index, chapter in
                            HStack(spacing: 8) {
                                Button {
                                    start = min(max(0, chapter.time), max(0, duration - minimum))
                                    end = min(duration, max(end, start + minimum))
                                } label: {
                                    Text(AudioTranscript.clock(chapter.time)).font(.caption.monospacedDigit())
                                }.frame(minHeight: 44)
                                TextField("Kapitelnavn", text: Binding(
                                    get: { chapter.name },
                                    set: { value in
                                        var updated = chapters
                                        updated[index].name = String(value.prefix(120))
                                        onChaptersChange(updated)
                                    })).font(.subheadline)
                                Button("Slet kapitel", systemImage: "trash") {
                                    var updated = chapters
                                    updated.remove(at: index)
                                    onChaptersChange(updated)
                                }.labelStyle(.iconOnly).frame(width: 44, height: 44)
                            }
                        }
                        Button("Tilføj kapitel ved aktuel start", systemImage: "bookmark") {
                            let nearest = highlights.min { abs($0.frameTime - start) < abs($1.frameTime - start) }
                            let suggested = nearest.map { String($0.observation.prefix(120)) } ?? "Kapitel \(chapters.count + 1)"
                            onChaptersChange(chapters + [.init(time: start, name: suggested)])
                        }.frame(minHeight: 44)
                    }
                }
                Text(String(format: "Fra %.1f til %.1f sek. · %.1f sek. valgt", start, end, max(0, end - start)))
                    .font(.subheadline.monospacedDigit())
                Slider(value: Binding(get: { start }, set: { start = max(0, min($0, end - minimum)) }),
                       in: 0...duration) { Text("Start på udsnit") }
                    .accessibilityValue(String(format: "%.1f sekunder", start))
                Slider(value: Binding(get: { end }, set: { end = min(duration, max($0, start + minimum)) }),
                       in: 0...duration) { Text("Slut på udsnit") }
                    .accessibilityValue(String(format: "%.1f sekunder", end))
                if (plan?.slowLast ?? 0) > 0 && plan?.slowsEntireSelection == false {
                    Text("Udsnittet skal være langt nok til den valgte slowmotion.").font(.caption)
                }
                Text("Vælg tiden i klippet før ændringerne. En ny markering erstatter kun dit forslag.").font(.footnote)
                // Runde D (07E): flyt klippepunktet ét rigtigt billede ad gangen
                // (trin = 1 / klippets egen billedhastighed fra videosporet).
                if frameRate > 0 {
                    let step = 1.0 / Double(frameRate)
                    HStack(spacing: 12) {
                        // Plan 5 (S15): brug skydernes rigtige minimum i
                        // stedet for den hårdkodede 0,1-grænse.
                        Button("Start −1 billede") { start = max(0, start - step) }
                        Button("Start +1 billede") { start = min(end - minimum, start + step) }
                        Spacer()
                        Button("Slut −1 billede") { end = max(start + minimum, end - step) }
                        Button("Slut +1 billede") { end = min(duration, end + step) }
                    }.font(.caption.weight(.semibold)).frame(minHeight: 44)
                }
                HStack {
                    Button("Hele klippet") { start = 0; end = duration }
                    // Ekstra friktion (07): ét tryk vælger et 10-sekunders
                    // udsnit fra den aktuelle start i stedet for to skydere.
                    if duration > 15 {
                        Button("Vælg 10 sek.") { end = start + 10 }.disabled(minimum > 10 || duration - start < 10)
                    }
                    // QoL 07-2 (Plan 5): sidst brugte længde som første genvej.
                    if lastTrimLength > 0, abs(lastTrimLength - 10) > 0.5, duration > lastTrimLength {
                        Button("Vælg \(Int(lastTrimLength.rounded())) sek.") { end = min(duration, start + lastTrimLength) }
                            .disabled(lastTrimLength < minimum || duration - start < lastTrimLength)
                    }
                    Spacer()
                    Button("Brug udsnit") { lastTrimLength = end - start; apply(start, end, nil) }
                        .buttonStyle(.borderedProminent)
                        .disabled(end - start < 0.1 || (plan?.trimStart == start && plan?.trimEnd == end))
                }.frame(minHeight: 44)
            }.padding(.top, FadedSpacing.s)
        } label: {
                Label(String(format: "Klip · %.1f–%.1f sek.", start, end), systemImage: "scissors")
                    .frame(minHeight: 44)
            }
        }
        .padding(10)
        .fadedGlassSurface(radius: 16)
        .onChange(of: plan, initial: true) { previous, next in
            guard end == 0 || previous?.trimStart != next?.trimStart || previous?.trimEnd != next?.trimEnd
                    || previous?.slowLast != next?.slowLast || previous?.slowRate != next?.slowRate else { return }
            start = min(duration, max(0, next?.trimStart ?? 0))
            end = min(duration, next?.trimEnd ?? duration)
        }
        .task(id: source) {
            // Plan 5 (07B): lydtoppe caches i hukommelsen pr. fil (klip) i
            // LocalAudioPeaks; intet lydspor giver en tom liste = ingen bølge.
            peaks = []
            if let source { peaks = await LocalAudioPeaks.peaks(file: source, count: 48) }
            frames = []
            guard let source, duration >= 0.5 else { return }
            let asset = AVURLAsset(url: source)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 160, height: 160)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
            var found: [UIImage] = []
            for index in 0..<6 {
                if Task.isCancelled { return }
                let time = duration * (Double(index) + 0.5) / 6
                if let frame = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)) {
                    found.append(UIImage(cgImage: frame.image))
                }
            }
            if !Task.isCancelled { frames = found }
        }
    }
}
