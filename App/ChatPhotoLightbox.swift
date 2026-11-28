import FadedChatUI
import SwiftUI

/// Same tap/pinch/double-tap interaction for photos in main, agent and private chats.
struct ChatZoomPhoto: View {
    let image: UIImage
    var title = "Billede"
    @State private var expanded = false
    @State private var reset = UUID()
    var body: some View {
        Button { expanded = true } label: {
            Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 12))
        }.buttonStyle(.plain).accessibilityLabel(title + " · åbn i fuld skærm")
            .fullScreenCover(isPresented: $expanded) {
                NavigationStack {
                    ChatZoomContainer {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }.id(reset).background(.black)
                        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Luk") { expanded = false } }
                            ToolbarItem(placement: .primaryAction) { Button("Nulstil zoom", systemImage: "arrow.down.right.and.arrow.up.left") { reset = UUID() } }
                        }
                        .safeAreaInset(edge: .bottom) {
                            Text("Knib for at zoome · dobbelttryk for at forstørre").font(.caption).foregroundStyle(.white.opacity(0.75)).padding(12)
                        }
                }.preferredColorScheme(.dark)
            }
    }
}
