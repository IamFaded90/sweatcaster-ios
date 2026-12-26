import SwiftUI
import AVFAudio
import Combine

struct MusicMiniPlayer: View {
    let open: () -> Void
    @State private var outputName: String?
    private func refreshOutput() {
        outputName = AVAudioSession.sharedInstance().currentRoute.outputs.first {
            $0.portType != .builtInSpeaker && $0.portType != .builtInReceiver
        }?.portName
    }
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette
    /// Elapsed/total time from the one shared player, shown only when a real
    /// duration is known; no time is invented for streams without one.
    private var timeSuffix: String {
        guard player.duration.isFinite, player.duration > 0, player.position.isFinite else { return "" }
        return " · " + MusicEdition.time(player.position) + " / " + MusicEdition.time(player.duration)
    }
    var body: some View {
        if player.showsMiniPlayer, let track = player.current {
            VStack(spacing: 2) {
            HStack(spacing: 4) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        // Plan 11: større cover (34 → 44), så mini-afspilleren
                        // bærer billedet som resten af musikdesignet.
                        MusicLinkedCover(url: track.artwork, side: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(player.loading ? player.loadingStatus : track.artist + timeSuffix).font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                            if let outputName {
                                Label(outputName, systemImage: "hifispeaker")
                                    .font(.caption2).foregroundStyle(MusicEdition.accent(palette)).lineLimit(1)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(minHeight: 48)
                }.buttonStyle(.plain).accessibilityLabel("Åbn musikafspilleren · " + track.title)
                    .accessibilityValue(outputName ?? "")
                MusicAirPlayPicker().frame(width: 44, height: 44).accessibilityLabel("Vælg lydudgang")
                Button(player.canPause ? "Pause" : "Afspil", systemImage: player.canPause ? "pause.fill" : "play.fill") { player.toggle() }
                    .labelStyle(.iconOnly).frame(width: 48, height: 48)
                Button("Næste", systemImage: "forward.end.fill") { player.next() }.labelStyle(.iconOnly).frame(width: 44, height: 48)
            }
            // Runde D (04A): samme delte position som den fulde afspiller.
            // Skyderen skriver direkte til MusicPlayer.shared.seek, så et spol
            // her er det samme spol i fuld skærm (én kilde, ingen kopi).
            if player.duration.isFinite, player.duration > 0 {
                HStack(spacing: 8) {
                    Slider(value: Binding(get: { min(player.position, player.duration) },
                                          set: { player.seek($0) }),
                           in: 0...player.duration)
                        .accessibilityLabel("Spol i sangen")
                        .accessibilityValue(timeSuffix)
                    if player.sleepUntil != nil || player.sleepAfterCurrentTrack {
                        Image(systemName: "moon.zzz.fill").font(.caption).accessibilityLabel("Sovetimer er slået til")
                    }
                }.frame(minHeight: 28)
            }
            }.padding(.horizontal, 12)
                .foregroundStyle(palette.text).tint(MusicEdition.accent(palette))
                .fadedGlassSurface(radius: 18, tint: MusicEdition.surface(palette))
                .onAppear { refreshOutput() }
                .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
                    refreshOutput()
                }
                .modifier(MusicMiniPlayerDismissal { player.dismissMiniPlayer() })
        }
    }
}

/// The dock and the Music page share one dismissal gesture. It only reacts
/// to a deliberate downward drag, leaving taps and sideways navigation alone.
struct MusicMiniPlayerDismissal: ViewModifier {
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @GestureState private var downwardOffset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .offset(y: (reduceMotion || calmMotion) ? 0 : downwardOffset)
            .opacity(1 - min(downwardOffset / 160, 0.6))
            .simultaneousGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .updating($downwardOffset) { drag, offset, _ in
                    let movement = drag.translation
                    if movement.height > 0 && movement.height > abs(movement.width) * 1.25 {
                        offset = min(movement.height, 100)
                    }
                }
                .onEnded { drag in
                    let movement = drag.translation
                    guard movement.height > abs(movement.width) * 1.25,
                          movement.height >= 48 || (movement.height >= 24 && drag.predictedEndTranslation.height >= 100) else { return }
                    close()
                })
            .animation(downwardOffset == 0 ? FadedMotion.pressAnimation(reduceMotion: reduceMotion || calmMotion) : nil, value: downwardOffset)
            .transition((reduceMotion || calmMotion) ? .identity : .move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityHint("Swipe ned for at stoppe og lukke afspilleren.")
            .accessibilityAction(named: Text("Stop og luk afspilleren")) { close() }
            .contextMenu {
                Button("Stop og luk afspilleren", systemImage: "xmark") { close() }
            }
    }

    private func close() {
        withAnimation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion)) { dismiss() }
    }
}
