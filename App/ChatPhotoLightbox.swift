import FadedChatUI
import SwiftUI

/// Same tap/pinch/double-tap interaction for photos in main, agent and private chats.
struct ChatZoomPhoto: View {
    let image: UIImage
    var title = "Billede"
    @Environment(\.fadedPalette) private var palette
    @State private var expanded = false
    @State private var reset = UUID()
    var body: some View {
        Button { expanded = true } label: {
            Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 12))
                .overlay(alignment: .bottomTrailing) {
                    if palette.isDark {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.bold()).foregroundStyle(.white).frame(width: 32, height: 32)
                            .background(.black.opacity(0.64), in: Circle()).padding(8)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .overlay {
                    if palette.isDark {
                        RoundedRectangle(cornerRadius: 12).strokeBorder(palette.cyan.opacity(0.4))
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }.buttonStyle(.plain).accessibilityLabel(title + " · åbn i fuld skærm")
            .fullScreenCover(isPresented: $expanded) {
                NavigationStack {
                    ChatZoomContainer {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }.id(reset)
                        .musePageSurface()
                        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Luk") { expanded = false } }
                            ToolbarItem(placement: .primaryAction) { Button("Nulstil zoom", systemImage: "arrow.down.right.and.arrow.up.left") { reset = UUID() } }
                        }
                        .safeAreaInset(edge: .bottom) {
                            Text("Knib for at zoome · dobbelttryk for at forstørre")
                                .font(.caption).foregroundStyle(palette.secondary).padding(12)
                                .frame(maxWidth: .infinity).background(palette.card)
                        }
                        .background { FadedBackground(variant: .studio) }
                }
                .tint(palette.cyan)
            }
    }
}
