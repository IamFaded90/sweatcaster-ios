import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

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
    // Rolig visning: husket valg (Fuld = false, Rolig = true).
    @AppStorage(AppStorageKeys.qolMusicCalmView) private var calmView = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var player = MusicPlayer.shared
    @State private var position = 0.0
    // Plan 5 (04B): bølgeform kun for numre med en lokal fil på telefonen.
    @State private var peaks: [Float] = []
    @State private var scrubTrackID: String?
    @State private var confirmClear = false
    @State private var showMix = false
    // Plan 11 (K1): vej til kunstner- og albumsider fra afspilleren.
    @State private var artistRoute: MusicArtistRoute?
    @State private var albumRoute: MusicAlbumRoute?
    private var scrubbing: Bool { player.current?.id == scrubTrackID && scrubTrackID != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                // Fuld/Rolig-vælgeren står fast øverst i begge
                // tilstande, så man altid kan skifte tilbage.
                if player.current != nil {
                    modePicker
                        .padding(.horizontal, FadedSpacing.edge)
                        .padding(.top, 4)
                }
                if calmView, let track = player.current {
                    calmPlayer(track)
                } else {
                    ScrollView {
                        VStack(spacing: 20) {
                            if let track = player.current {
                                // Plan 11: maskottens musiktilstand øverst i
                                // afspilleren, som på boardet — samme statusboble
                                // som resten af appen bruger, med musik-pose/klip.
                                if palette.theme == .faded {
                                    FadedStatusBubble(status: player.playing ? "Spiller musik" : "Musik på pause",
                                                      tone: player.playing ? .music : .waiting)
                                }
                                artwork(track)
                                waveform(track)
                                seekControls(track)
                                if palette.theme == .faded {
                                    MusicDarkTransport(track: track)
                                } else {
                                    playbackControls(track)
                                }
                                queueOptions
                                sleepControls
                                songWords(track)
                                playerNotices
                                queueList
                            } else {
                                ContentUnavailableView("Køen er tom", systemImage: "music.note.list",
                                                       description: Text("Vælg en sang i Musik for at starte afspilningen."))
                            }
                        }.frame(maxWidth: .infinity).padding(FadedSpacing.edge)
                    }
                }
            }.foregroundStyle(palette.text).background { MusicBackdrop() }
                .task(id: player.current?.id) {
                    peaks = []
                    guard let track = player.current, let file = MusicLibrary.shared.localURL(track) else { return }
                    let found = await LocalAudioPeaks.peaks(file: file)
                    guard !Task.isCancelled, player.current?.id == track.id else { return }
                    peaks = found
                }
                .onChange(of: player.current?.id) { scrubTrackID = nil }
                .navigationDestination(item: $artistRoute) { route in
                    MusicArtistPage(route: route)
                }
                .navigationDestination(item: $albumRoute) { route in
                    MusicAlbumPage(route: route)
                }
                .navigationTitle("Spiller nu").navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showMix) { MusicMixView() }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
        }.tint(MusicEdition.accent(palette))
    }

    /// Diskret Fuld/Rolig-vælger som segmenteret glaspille øverst i
    /// afspilleren. Valget gemmes via AppStorage og gælder, til brugeren
    /// selv skifter tilbage.
    private var modePicker: some View {
        HStack(spacing: 4) {
            modeButton("Fuld", calm: false)
            modeButton("Rolig", calm: true)
        }
        .padding(4)
        .fadedGlassSurface(radius: 18, tint: MusicEdition.surface(palette))
        .accessibilityLabel("Afspillervisning")
    }

    private func modeButton(_ title: String, calm: Bool) -> some View {
        let selected = calmView == calm
        return Button {
            calmView = calm
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 72, minHeight: 36)
                .foregroundStyle(selected ? MusicEdition.accent(palette) : palette.secondary)
                .background(selected ? MusicEdition.accent(palette).opacity(0.20) : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title + " visning")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Rolig visning: KUN stort cover, titel/kunstner, tidslinje og
    /// forrige/play-pause/næste. Ingen bølgeform, kø-valg, sovetimer,
    /// sangtekst, køliste eller statusboble — alt det findes stadig
    /// uændret i Fuld. Fast centreret kolonne uden rulning, så skærmen
    /// står stille; coverets egne animationer følger som hidtil
    /// reduceMotion/calmMotion.
    @ViewBuilder private func calmPlayer(_ track: MusicTrack) -> some View {
        VStack(spacing: 30) {
            Spacer(minLength: 0)
            artwork(track)
            seekControls(track)
            playbackControls(track, calm: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, FadedSpacing.edge)
        .padding(.vertical, 12)
    }

    private func waveColor(_ index: Int) -> Color {
        let progress = (scrubbing ? position : player.position) / max(1, player.duration)
        let fraction = Double(index) / Double(max(1, peaks.count))
        return progress >= fraction ? MusicEdition.accent(palette) : palette.secondary.opacity(0.45)
    }

    @ViewBuilder private func artwork(_ track: MusicTrack) -> some View {
        if player.loading {
            Label(player.loadingStatus, systemImage: "hourglass")
                .font(.subheadline.weight(.medium)).foregroundStyle(palette.secondary)
        }
        Group {
            MusicCover(url: track.artwork, vinylPlaceholder: true)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 360)
                .clipShape(.rect(cornerRadius: 18))
                .padding(6)
                .background(MusicEdition.surface(palette), in: .rect(cornerRadius: 24))
                .shadow(color: MusicEdition.coverShadow(palette), radius: 12, y: 6)
                .scaleEffect(palette.theme == .faded && !reduceMotion && !calmMotion && !player.playing ? 0.94 : 1)
                .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.28), value: player.playing)
                .id("artwork-" + String(describing: track.id))
                .transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
        }
        .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: player.current?.id)
        VStack(spacing: 4) {
            Text(track.title).font(.system(.title, design: palette.theme == .faded ? .default : .serif, weight: .bold))
                .multilineTextAlignment(.center)
            // Plan 11 (K1): kunstnernavnet åbner kunstnersiden; albummet
            // vises kun, når kilden reelt oplyser det (MusicTrack.album).
            Button { artistRoute = MusicArtistRoute(artist: track.artist, seed: track) } label: {
                Text(track.artist).foregroundStyle(MusicEdition.accent(palette))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("Mere fra " + track.artist)
            if let album = track.album, !album.isEmpty {
                Button { albumRoute = MusicAlbumRoute(title: album, artist: track.artist, seed: track) } label: {
                    Text(album).font(.subheadline).foregroundStyle(palette.secondary)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("Åbn albummet " + album)
            }
        }
    }

    @ViewBuilder private func waveform(_ track: MusicTrack) -> some View {
        // Plan 5 (04B): bølgeform over skyderen, når nummeret
        // ligger som lokal fil. Tryk/træk søger i nummeret
        // via MusicPlayer.seek; streams viser kun skyderen.
        if !peaks.isEmpty, player.duration > 0 {
            GeometryReader { area in
                HStack(alignment: .center, spacing: 2) {
                    ForEach(peaks.indices, id: \.self) { index in
                        let peak = peaks[index]
                        RoundedRectangle(cornerRadius: 1)
                            .fill(waveColor(index))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(3, CGFloat(peak) * area.size.height))
                    }
                }.frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    guard player.current?.id == track.id else { return }
                    player.seek(Double(min(max(0, value.location.x / max(1, area.size.width)), 1)) * player.duration)
                })
            }.frame(height: 38)
            .accessibilityLabel("Bølgeform for sangen")
            .accessibilityHint("Tryk eller træk for at springe i sangen.")
        }
    }

    @ViewBuilder private func seekControls(_ track: MusicTrack) -> some View {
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
    }

    private func playbackControls(_ track: MusicTrack, calm: Bool = false) -> some View {
        HStack(spacing: 14) {
            Button { player.previous() } label: {
                Label("Forrige", systemImage: "backward.end.fill").frame(minWidth: 44, minHeight: 44)
            }
            Button(player.canPause ? "Pause" : "Afspil", systemImage: player.canPause ? "pause.circle.fill" : "play.circle.fill") {
                player.toggle()
            }.font(.system(size: 52)).foregroundStyle(MusicEdition.accent(palette))
            Button { player.next() } label: {
                Label("Næste", systemImage: "forward.end.fill").frame(minWidth: 44, minHeight: 44)
            }.disabled(player.index + 1 >= player.queue.count && !player.repeatAll && !player.repeatOne)
            // Rolig visning viser kun de tre transportknapper;
            // favoritten findes stadig i Fuld (standardparameteren).
            if !calm {
                MusicFavoriteButton(track: track).font(.title2)
            }
        }.labelStyle(.iconOnly).buttonStyle(.plain).font(.title).frame(minHeight: 60)
    }

    /// Plan 11 (M2): gentag er en tretrins-knap (fra → kø → sang) i stedet
    /// for en tekst-Toggle, og shuffle viser sin tilstand. I Dark bor begge
    /// i selve transporten (MusicDarkTransport); kortet her samler dem for
    /// Normal/Light sammen med AirPlay.
    @ViewBuilder private var queueOptions: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 14))
        layout {
            if palette.theme != .faded {
                Button { player.shuffle() } label: {
                    Label("Bland", systemImage: "shuffle")
                }.frame(minHeight: 44)
                    .foregroundStyle(player.isShuffled ? MusicEdition.accent(palette) : palette.text)
                    .disabled(player.queue.count < 3)
                    .accessibilityValue(player.isShuffled ? "Bland er slået til" : "Bland er slået fra")
                Button { player.cycleRepeat() } label: {
                    Label(repeatLabel, systemImage: player.repeatOne ? "repeat.1" : "repeat")
                }.frame(minHeight: 44)
                    .foregroundStyle(player.repeatAll || player.repeatOne ? MusicEdition.accent(palette) : palette.text)
                    .accessibilityLabel("Gentagelse")
                    .accessibilityValue(repeatLabel)
            }
            MusicAirPlayPicker().frame(width: 44, height: 44).accessibilityLabel("Vælg lydudgang")
        }.padding(.horizontal, 12).padding(.vertical, 4)
            .fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
    }

    private var repeatLabel: String {
        if player.repeatOne { return "Gentag sang" }
        if player.repeatAll { return "Gentag kø" }
        return "Gentag fra"
    }

    @ViewBuilder private var sleepControls: some View {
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
    }

    @ViewBuilder private func songWords(_ track: MusicTrack) -> some View {
        // Sangtekst for egne sange: findes den med tidskoder
        // (SongJob.timedLyrics), ruller den med afspilningen via
        // FollowLyrics; ellers vises den rene tekst uden rul.
        // Øvrige numre kan bruge brugerens egen TXT- eller LRC-fil.
        let job = SongLibrary().storedJob(track.id)
        if let lines = job?.timedLyrics, !lines.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("Sangtekst", systemImage: "music.note").font(.headline)
                FollowLyrics(lines: lines, seconds: scrubbing ? position : player.position).id(track.id)
                Text("Automatisk genkendt tekst til din egen sang.")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
            if let original = job?.lyrics, !original.isEmpty {
                MusePanel("Vis den originale tekst", icon: "pencil") { Text(original).textSelection(.enabled) }
            }
        } else if let job, !job.lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            MusePanel("Sangtekst · uden tidskoder", icon: "music.note") {
                Text(job.lyrics).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                Text("Teksten har ingen tidskoder, så den ruller ikke med sangen.")
                    .font(.caption).foregroundStyle(palette.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            PersonalSongWords(track: track, seconds: scrubbing ? position : player.position).id(track.id)
        }
    }

    @ViewBuilder private var playerNotices: some View {
        if player.loading { ProgressView(player.loadingStatus) }
        if let notice = player.notice {
            Text(notice).foregroundStyle(palette.secondary)
            Button("Prøv sangen igen", systemImage: "arrow.clockwise") { player.retry() }
        }
        Button("Lav eller ændr mit mix", systemImage: "slider.horizontal.3") { showMix = true }.frame(minHeight: 44)
    }

    @ViewBuilder private var queueList: some View {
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
        // Plan 11 (M14): køen er ÉN samlet flade med skilletegn i stedet
        // for en glaskasse pr. række, og overskriften følger temaets
        // skrift — serif kun i Normal/Light, aldrig i Dark.
        if !player.queue.isEmpty {
            if player.queue.count > 1 {
                Button("Ryd kø", systemImage: "trash") { confirmClear = true }
                    .confirmationDialog("Behold kun det aktuelle nummer?", isPresented: $confirmClear) {
                        Button("Ryd kø", role: .destructive) { player.clearOtherTracks() }
                    }
            }
            Text("Kø").font(.system(.title2, design: palette.theme == .faded ? .default : .serif, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            LazyVStack(spacing: 0) {
                ForEach(Array(player.queue.enumerated()), id: \.offset) { i, track in
                    HStack(spacing: 10) {
                        MusicLinkedCover(url: track.artwork, side: 40)
                        Button { player.selectQueueTrack(at: i) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.subheadline.weight(i == player.index ? .bold : .regular))
                                    .lineLimit(2)
                                Text(track.artist).font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if i == player.index {
                            Image(systemName: "speaker.wave.2.fill")
                                .foregroundStyle(MusicEdition.accent(palette))
                                .accessibilityHidden(true)
                        }
                        Menu {
                            Button("Flyt op", systemImage: "arrow.up") { player.shiftTrack(i, by: -1) }.disabled(i == 0)
                            Button("Flyt ned", systemImage: "arrow.down") { player.shiftTrack(i, by: 1) }.disabled(i + 1 >= player.queue.count)
                        } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44) }
                        .accessibilityLabel("Flyt i køen")
                        Button("Fjern fra kø", systemImage: "minus.circle") { player.remove(at: i) }
                            .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }.padding(.horizontal, 10).padding(.vertical, 6)
                    if i < player.queue.count - 1 {
                        Divider().padding(.leading, 60)
                    }
                }
            }.fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
        }
    }

    private func time(_ value: Double) -> String {
        MusicEdition.time(value)
    }
}

struct MusicAirPlayPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { AVRoutePickerView() }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

private struct PersonalSongWords: View {
    let track: MusicTrack
    let seconds: Double
    @State private var choosing = false
    @State private var words = ""
    @State private var timed: [SongJob.TimedLine] = []
    @State private var error: String?
    private var file: URL {
        let key = Data(track.id.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return URL.applicationSupportDirectory.appending(path: "FadedMusic").appending(path: "words-" + key + ".txt")
    }
    private func display(_ value: String) {
        words = value
        let rows: [(Double, String)] = value.components(separatedBy: .newlines).compactMap { row in
            guard row.first == "[", let end = row.firstIndex(of: "]") else { return nil }
            let parts = row[..<end].dropFirst().split(separator: ":")
            guard parts.count == 2, let min = Double(parts[0]), let sec = Double(parts[1]),
                  min >= 0, min < 1440, sec >= 0, sec < 60 else { return nil }
            return (min * 60 + sec, String(row[row.index(after: end)...]))
        }.sorted { $0.0 < $1.0 }
        timed = rows.indices.map { i in
            let end = i + 1 < rows.count ? rows[i + 1].0 : max(track.duration, rows[i].0 + 10)
            return SongJob.TimedLine(start: rows[i].0, end: end, text: rows[i].1)
        }
    }
    var body: some View {
        VStack(alignment: .leading) {
            if !timed.isEmpty { FollowLyrics(lines: timed, seconds: seconds).id(words) }
            else if !words.isEmpty { MusePanel("Min sangtekst", icon: "music.note") { Text(words).textSelection(.enabled) } }
            Button(words.isEmpty ? "Tilføj egen tekst" : "Skift tekst", systemImage: "doc.badge.plus") { choosing = true }
            if !words.isEmpty {
                Button("Fjern tekst fra appen", role: .destructive) {
                    do { try FileManager.default.removeItem(at: file); display(""); error = nil }
                    catch { self.error = "Teksten kunne ikke fjernes." }
                }
            }
            if let error { Text(error).font(.caption) }
        }
        .onAppear { if let value = try? String(contentsOf: file, encoding: .utf8) { display(value) } }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.plainText, UTType(filenameExtension: "lrc") ?? .text]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      (1...128000).contains(size) else { throw CocoaError(.fileReadCorruptFile) }
                let value = try String(contentsOf: url, encoding: .utf8)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try value.write(to: file, atomically: true, encoding: .utf8)
                display(value); error = nil
            } catch { self.error = "Vælg en UTF-8-tekst eller LRC-fil på højst 128 KB." }
        }
    }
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
                .onChange(of: active, initial: true) { _, i in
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
