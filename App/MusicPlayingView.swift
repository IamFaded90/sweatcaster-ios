import AVFoundation
import AVKit
import SwiftUI

/// Plan 5 (04B): lydtoppe fra nummerets EGEN lokale fil med AVAssetReader
/// (samme mønster som PhoneVideoStudio bruger til videorammer). Numre uden
/// lokal fil (streams) får ingen kurve — der opfindes ingen bølgeform.
/// Resultater caches i hukommelsen pr. filsti, så klip-tidslinjen (07B) kan
/// genbruge hjælperen uden at læse filen igen.
enum LocalAudioPeaks {
    @MainActor private static var cache: [String: [Float]] = [:]

    static func peaks(file: URL, count: Int = 56) async -> [Float] {
        if let cached = await MainActor.run(body: { cache[file.path] }) { return cached }
        let result: [Float] = await Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: file)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return [] }
            let reader: AVAssetReader
            do { reader = try AVAssetReader(asset: asset) } catch { return [] }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return [] }
            reader.add(output)
            guard reader.startReading() else { return [] }
            defer { if reader.status == .reading { reader.cancelReading() } }
            // Adaptiv nedskalering: slå naboværdier sammen (maks), hver gang
            // bufferen vokser over 4096, så lange numre ikke fylder hukommelsen.
            var raw: [Float] = []
            raw.reserveCapacity(4096)
            while let buffer = output.copyNextSampleBuffer() {
                if Task.isCancelled { return [] }
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                let length = CMBlockBufferGetDataLength(block)
                var data = Data(count: length)
                let copied = data.withUnsafeMutableBytes { pointer -> Bool in
                    guard let base = pointer.baseAddress else { return false }
                    return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base) == kCMBlockBufferNoErr
                }
                guard copied else { continue }
                data.withUnsafeBytes { pointer in
                    let samples = pointer.bindMemory(to: Int16.self)
                    var index = 0
                    // Spring kanaler/frames over i faste skridt; toppene bevares som maks.
                    while index < samples.count {
                        var peak: Float = 0
                        for step in 0..<32 where index + step < samples.count {
                            peak = max(peak, abs(Float(samples[index + step]) / Float(Int16.max)))
                        }
                        raw.append(peak)
                        index += 32
                        if raw.count > 4096 {
                            var merged: [Float] = []
                            merged.reserveCapacity(2048)
                            var at = 0
                            while at < raw.count {
                                merged.append(at + 1 < raw.count ? max(raw[at], raw[at + 1]) : raw[at])
                                at += 2
                            }
                            raw = merged
                        }
                    }
                }
            }
            guard reader.status == .completed, !raw.isEmpty else { return [] }
            let buckets = max(8, count)
            var found: [Float] = []
            found.reserveCapacity(buckets)
            for bucket in 0..<buckets {
                let start = raw.count * bucket / buckets
                let end = max(start + 1, raw.count * (bucket + 1) / buckets)
                found.append(raw[start..<min(end, raw.count)].max() ?? 0)
            }
            let top = found.max() ?? 0
            if top > 0 { found = found.map { $0 / top } }
            return found
        }.value
        if !result.isEmpty { await MainActor.run { cache[file.path] = result } }
        return result
    }
}

@MainActor struct MusicPlayingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var player = MusicPlayer.shared
    @State private var position = 0.0
    // Plan 5 (04B): bølgeform kun for numre med en lokal fil på telefonen.
    @State private var peaks: [Float] = []
    @State private var scrubTrackID: String?
    @State private var showMix = false
    private var scrubbing: Bool { player.current?.id == scrubTrackID && scrubTrackID != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let track = player.current {
                        // Færdiggørelsesrunde (22.12.2026): statusboblen fra
                        // board 02 forbundet til MusicPlayer.shared's reelle
                        // tilstand — samme kilde som resten af skærmen.
                        // Vises kun ved indlæsning eller aktiv afspilning.
                        if player.loading {
                            FadedStatusBubble(status: player.loadingStatus, tone: .working)
                        } else if player.playing {
                            FadedStatusBubble(status: "Spiller nu", tone: .music)
                        }
                        Group {
                            MusicCover(url: track.artwork)
                                .aspectRatio(1, contentMode: .fit)
                                .frame(maxWidth: 360)
                                .clipShape(.rect(cornerRadius: 18))
                                .padding(6)
                                .background(MusicEdition.surface(palette), in: .rect(cornerRadius: 24))
                                .shadow(color: MusicEdition.ink.opacity(0.24), radius: 12, y: 6)
                                .id("artwork-" + String(describing: track.id))
                                .transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
                        }
                        .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: player.current?.id)
                        VStack(spacing: 4) {
                            Text(track.title).font(.system(.title, design: .serif, weight: .bold))
                                .multilineTextAlignment(.center)
                            Text(track.artist).foregroundStyle(palette.secondary)
                        }
                        // Plan 5 (04B): bølgeform over skyderen, når nummeret
                        // ligger som lokal fil. Tryk/træk søger i nummeret
                        // via MusicPlayer.seek; streams viser kun skyderen.
                        if !peaks.isEmpty, player.duration > 0 {
                            GeometryReader { area in
                                HStack(alignment: .center, spacing: 2) {
                                    ForEach(Array(peaks.enumerated()), id: \.offset) { index, peak in
                                        RoundedRectangle(cornerRadius: 1)
                                            .fill((scrubbing ? position : player.position) / max(1, player.duration) >= Double(index) / Double(max(1, peaks.count)) ? MusicEdition.accent(palette) : palette.secondary.opacity(0.45))
                                            .frame(maxWidth: .infinity)
                                            .frame(height: max(3, CGFloat(peak) * area.size.height))
                                    }
                                }.frame(maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                    guard player.current?.id == track.id else { return }
                                    player.seek(min(max(0, value.location.x / max(1, area.size.width)), 1) * player.duration)
                                })
                            }.frame(height: 38)
                            .accessibilityLabel("Bølgeform for sangen")
                            .accessibilityHint("Tryk eller træk for at springe i sangen.")
                        }
                        let seekLimit = max(1, player.duration)
                        Slider(value: Binding(get: { min(scrubbing ? position : player.position, seekLimit) },
                                              set: { value in
                            guard player.current?.id == track.id else { return }
                            if scrubbing { position = value } else { player.seek(value) }
                        }), in: 0...seekLimit) { editing in
                            if editing {
                                position = player.position
                                scrubTrackID = track.id
                            } else {
                                if scrubbing { player.seek(position) }
                                scrubTrackID = nil
                            }
                        }.disabled(player.duration <= 0)
                            .accessibilityLabel("Hvor langt sangen er nået")
                            .accessibilityValue(time(scrubbing ? position : player.position) + " af " + time(player.duration))
                        HStack {
                            Text(time(scrubbing ? position : player.position))
                            Spacer()
                            Text(time(player.duration))
                        }.font(.caption.monospacedDigit())
                        HStack(spacing: 28) {
                            Button { player.previous() } label: {
                                Label("Forrige", systemImage: "backward.end.fill").frame(minWidth: 44, minHeight: 44)
                            }
                            Button(player.canPause ? "Pause" : "Afspil", systemImage: player.canPause ? "pause.circle.fill" : "play.circle.fill") {
                                player.toggle()
                            }.font(.system(size: 52)).foregroundStyle(MusicEdition.accent(palette))
                            Button { player.next() } label: {
                                Label("Næste", systemImage: "forward.end.fill").frame(minWidth: 44, minHeight: 44)
                            }
                        }.labelStyle(.iconOnly).buttonStyle(.plain).font(.title).frame(minHeight: 60)
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 14))
                        layout {
                            Button("Bland", systemImage: "shuffle") { player.shuffle() }.frame(minHeight: 44)
                            Toggle("Gentag kø", isOn: Binding(get: { player.repeatAll }, set: { player.setRepeatAll($0) }))
                            MusicAirPlayPicker().frame(width: 44, height: 44).accessibilityLabel("Vælg lydudgang")
                        }.padding(.horizontal, 12).padding(.vertical, 4)
                            .fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
                        if let end = player.sleepUntil {
                            // QoL 04-3 (Plan 5): synlig nedtælling i stedet
                            // for kun sluttidspunktet.
                            TimelineView(.periodic(from: .now, by: 20)) { context in
                                HStack {
                                    let remaining = max(0, Int(end.timeIntervalSince(context.date) / 60))
                                    Text("Sovetimer til " + end.formatted(date: .omitted, time: .shortened)
                                        + (remaining > 0 ? " · om ca. \(remaining) min" : " · stopper nu"))
                                    Button("Slå fra") { player.setSleep(minutes: nil) }
                                }.font(.footnote)
                            }
                        }
                        // Runde D (04F): sovetimer-valg + stop efter nummeret.
                        Menu {
                            Button("Stop efter dette nummer", systemImage: player.sleepAfterCurrentTrack ? "checkmark" : "moon.zzz") {
                                player.setSleepAfterCurrentTrack(!player.sleepAfterCurrentTrack)
                            }
                            Divider()
                            ForEach([15, 30, 60], id: \.self) { minutes in
                                Button("Stop om \(minutes) minutter") { player.setSleep(minutes: minutes) }
                            }
                            if let remembered = MusicPlayer.rememberedSleepMinutes {
                                Button("Brug igen: \(remembered) minutter", systemImage: "arrow.clockwise") { player.setSleep(minutes: remembered) }
                            }
                            if player.sleepUntil != nil { Button("Slå sovetimer fra", role: .destructive) { player.setSleep(minutes: nil) } }
                        } label: {
                            Label(player.sleepAfterCurrentTrack ? "Stopper efter nummeret" : "Sovetimer", systemImage: "moon.zzz")
                                .frame(minHeight: 44)
                        }
                        // Runde D (04C): sangtekst findes kun som ren tekst uden
                        // tidskoder i SongJob.lyrics for egne sange. Uden tidskoder
                        // vises teksten som ren tekst og følger ikke afspilningen.
                        if let lines = SongLibrary().storedJob(track.id)?.timedLyrics, !lines.isEmpty {
                            Text("Automatisk genkendt sangtekst").font(.caption)
                            FollowLyrics(lines: lines, seconds: scrubbing ? position : player.position).id(track.id)
                            if let original = SongLibrary().storedJob(track.id)?.lyrics, !original.isEmpty {
                                DisclosureGroup("Vis den originale tekst") { Text(original).textSelection(.enabled) }
                            }
                        } else if let job = SongLibrary().storedJob(track.id), !job.lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            DisclosureGroup("Sangtekst · uden tidskoder") {
                                Text(job.lyrics).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                                Text("Teksten har ingen tidskoder, så den ruller ikke med sangen.")
                                    .font(.caption).foregroundStyle(palette.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if player.loading { ProgressView(player.loadingStatus) }
                        if let notice = player.notice {
                            Text(notice).foregroundStyle(.secondary)
                            Button("Prøv sangen igen", systemImage: "arrow.clockwise") { player.retry() }
                        }
                        Button("Lav eller ændr mit mix", systemImage: "slider.horizontal.3") { showMix = true }.frame(minHeight: 44)
                        // Runde D (04E) + QoL 04-2 (Plan 5): fortryd seneste
                        // fjernelse som en tydelig banner over køen i stedet
                        // for en løs knap.
                        if let removed = player.lastRemoved {
                            HStack(spacing: 10) {
                                Label("«\(removed.track.title)» blev fjernet fra køen.", systemImage: "minus.circle")
                                    .font(.subheadline).lineLimit(2)
                                Spacer(minLength: 0)
                                Button("Fortryd", systemImage: "arrow.uturn.backward") {
                                    player.restoreRemoved()
                                }.frame(minHeight: 44)
                            }
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .fadedGlassSurface(radius: 14, tint: MusicEdition.surface(palette))
                        }
                        Text("Kø").font(.system(.title2, design: .serif, weight: .bold))
                            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                        ForEach(Array(player.queue.enumerated()), id: \.offset) { i, track in
                            HStack {
                                Button { player.selectQueueTrack(at: i) } label: {
                                    Label(track.title, systemImage: i == player.index ? "speaker.wave.2.fill" : "music.note")
                                        .frame(maxWidth: .infinity, alignment: .leading).lineLimit(2)
                                }.buttonStyle(.plain)
                                Button("Fjern fra kø", systemImage: "minus.circle") { player.remove(at: i) }
                                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
                            }.padding(10).fadedGlassSurface(radius: 14, tint: MusicEdition.surface(palette))
                        }
                    } else {
                        ContentUnavailableView("Køen er tom", systemImage: "music.note.list",
                                               description: Text("Vælg en sang i Musik for at starte afspilningen."))
                    }
                }.frame(maxWidth: .infinity).padding(FadedSpacing.edge)
            }.foregroundStyle(palette.text).background { MusicBackdrop() }
                .task(id: player.current?.id) {
                    peaks = []
                    guard let track = player.current, let file = MusicLibrary.shared.localURL(track) else { return }
                    let found = await LocalAudioPeaks.peaks(file: file)
                    guard !Task.isCancelled, player.current?.id == track.id else { return }
                    peaks = found
                }
                .onChange(of: player.current?.id) { scrubTrackID = nil }
                .navigationTitle("Spiller nu").navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showMix) { MusicMixView() }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
        }.tint(MusicEdition.accent(palette))
    }

    private func time(_ value: Double) -> String {
        MusicEdition.time(value)
    }
}

private struct MusicAirPlayPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { AVRoutePickerView() }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

private struct FollowLyrics: View {
    let lines: [SongJob.TimedLine]
    let seconds: Double
    @State private var follow = true
    var body: some View {
        let active = lines.lastIndex { $0.start <= seconds && seconds < $0.end }
        ScrollViewReader { reader in
            VStack {
                ScrollView {
                    LazyVStack(alignment: .leading) {
                        ForEach(lines.indices, id: \.self) { i in
                            Text(lines[i].text).bold(active == i).id(i)
                        }
                    }
                }
                .frame(height: 155)
                .simultaneousGesture(DragGesture().onChanged { _ in follow = false })
                .onChange(of: active) { _, i in
                    if follow, let i { reader.scrollTo(i, anchor: .center) }
                }
                if !follow {
                    Button("Følg sangen igen") {
                        follow = true
                        if let active { reader.scrollTo(active, anchor: .center) }
                    }
                }
            }
        }
    }
}
