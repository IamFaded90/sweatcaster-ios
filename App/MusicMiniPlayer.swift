import SwiftUI

struct MusicMiniPlayer: View {
    let open: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        if player.showsMiniPlayer, let track = player.current {
            HStack(spacing: 12) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform").foregroundStyle(palette.lime).font(.title2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(player.loading ? player.loadingStatus : track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(minHeight: 48)
                }.buttonStyle(.plain).accessibilityLabel("Åbn musikafspilleren · " + track.title)
                Button(player.canPause ? "Pause" : "Afspil", systemImage: player.canPause ? "pause.fill" : "play.fill") { player.toggle() }
                    .labelStyle(.iconOnly).frame(width: 48, height: 48)
                Button("Næste", systemImage: "forward.end.fill") { player.next() }.labelStyle(.iconOnly).frame(width: 44, height: 48)
            }.padding(.horizontal, 12).fadedGlassSurface(radius: 18)
                .modifier(MusicMiniPlayerDismissal { player.dismissMiniPlayer() })
        }
    }
}

/// The dock and the Music page share one dismissal gesture. It only reacts
/// to a deliberate downward drag, leaving taps and sideways navigation alone.
struct MusicMiniPlayerDismissal: ViewModifier {
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var downwardOffset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .offset(y: reduceMotion ? 0 : downwardOffset)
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
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: downwardOffset)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityHint("Swipe ned for at stoppe og lukke afspilleren.")
            .accessibilityAction(named: Text("Stop og luk afspilleren")) { close() }
            .contextMenu {
                Button("Stop og luk afspilleren", systemImage: "xmark") { close() }
            }
    }

    private func close() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { dismiss() }
    }
}
