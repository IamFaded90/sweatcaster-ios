import AVKit
import SwiftUI

@MainActor struct MusicPlayingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var player = MusicPlayer.shared
    @State private var position = 0.0
    @State private var scrubTrackID: String?
    @State private var showMix = false
    private var scrubbing: Bool { player.current?.id == scrubTrackID && scrubTrackID != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let track = player.current {
                        MusicCover(url: track.artwork)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 360)
                            .clipShape(.rect(cornerRadius: 18))
                            .padding(6)
                            .background(MusicEdition.surface(palette), in: .rect(cornerRadius: 24))
                            .shadow(color: MusicEdition.ink.opacity(0.24), radius: 12, y: 6)
                        VStack(spacing: 4) {
                            Text(track.title).font(.system(.title, design: .serif, weight: .bold))
                                .multilineTextAlignment(.center)
                            Text(track.artist).foregroundStyle(palette.secondary)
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
                            HStack {
                                Text("Sovetimer til " + end.formatted(date: .omitted, time: .shortened))
                                Button("Slå fra") { player.setSleep(minutes: nil) }
                            }.font(.footnote)
                        }
                        if player.loading { ProgressView(player.loadingStatus) }
                        if let notice = player.notice {
                            Text(notice).foregroundStyle(.secondary)
                            Button("Prøv sangen igen", systemImage: "arrow.clockwise") { player.retry() }
                        }
                        Button("Lav eller ændr mit mix", systemImage: "slider.horizontal.3") { showMix = true }.frame(minHeight: 44)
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
                .onChange(of: player.current?.id) { scrubTrackID = nil }
                .navigationTitle("Spiller nu").navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showMix) { MusicMixView() }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
        }.tint(MusicEdition.accent(palette))
    }

    private func time(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value < Double(Int.max) else { return "0:00" }
        return "\(Int(value) / 60):" + String(format: "%02d", Int(value) % 60)
    }
}

private struct MusicAirPlayPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { AVRoutePickerView() }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
