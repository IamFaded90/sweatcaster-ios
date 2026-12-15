import SwiftUI

@MainActor struct FadedDashboardHero: View {
    let openPlan: () -> Void
    let openReview: () -> Void
    let waiting: Int
    let planSummary: String?
    @Environment(\.fadedPalette) private var palette
    @AppStorage("fadedai.home.nickname") private var nickname = ""
    @State private var draft = ""
    @State private var editing = false
    private var hour: Int { Calendar.current.component(.hour, from: .now) }
    private var greeting: String {
        switch hour {
        case 5..<11: "Godmorgen"
        case 11..<17: "God eftermiddag"
        case 17..<23: "God aften"
        default: "Hej"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text(Date.now.formatted(.dateTime.locale(Locale(identifier: "da_DK")).weekday(.wide).day().month(.wide)))
                    .font(.subheadline.weight(.medium)).foregroundStyle(palette.secondary)
                Button { draft = nickname; editing = true } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(nickname.isEmpty ? greeting : "\(greeting), \(nickname)")
                            .font(.largeTitle.bold()).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(palette.secondary)
                    }.frame(minHeight: 44)
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHint("Tilpas dit navn på Hjem")
            }.foregroundStyle(palette.text)
                .alert("Navn på Hjem", isPresented: $editing) {
                    TextField("Kaldenavn", text: $draft)
                    Button("Gem") { nickname = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32)) }
                    if !nickname.isEmpty { Button("Fjern navn", role: .destructive) { nickname = "" } }
                    Button("Annuller", role: .cancel) {}
                } message: { Text("Bruges kun i din hilsen på denne enhed.") }

            Button(action: waiting > 0 ? openReview : openPlan) {
                VStack(alignment: .leading, spacing: 10) {
                    Label(waiting > 0 ? "Afventer dig" : "Din dag",
                          systemImage: waiting > 0 ? "checkmark.circle" : "calendar")
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(summary).font(.body).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Text(waiting > 0 ? "Gennemgå" : (planSummary == nil ? "Planlæg dagen" : "Åbn planen"))
                        Image(systemName: "arrow.right")
                    }.font(.subheadline.bold()).padding(.horizontal, 17).frame(minHeight: 44)
                        .foregroundStyle(palette.onIris).background(palette.iris, in: Capsule())
                }
                .multilineTextAlignment(.leading).foregroundStyle(palette.text)
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .fadedGlassSurface(radius: 24, interactive: true)
            }.buttonStyle(.plain)
        }
    }

    private var summary: String {
        if waiting == 1 { return "Én opgave kræver din godkendelse." }
        if waiting > 1 { return "\(waiting) opgaver kræver din godkendelse." }
        return planSummary ?? "Find plads til dine opgaver mellem dagens aftaler."
    }
}

@MainActor
struct PhoneAIHomeCard: View {
    let openChat: () -> Void
    let openModels: () -> Void
    let openPrivate: () -> Void
    @AppStorage(AppStorageKeys.phoneModel) private var modelID = "apple"
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let ready = PhoneModels.isReady(modelID)
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "iphone")
                        .font(.title3.weight(.medium))
                        .frame(width: 42, height: 42)
                        .background(palette.raised, in: RoundedRectangle(cornerRadius: 13))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        FadedSectionLabel("iPhone AI")
                        FadedDetailText(ready ? PhoneModels.textModelName(modelID) : "Vælg en model til brug uden PC.")
                    }
                }
                if ready {
                    chatActions
                } else {
                    FadedPrimaryButton("Vælg model", icon: "square.stack", action: openModels)
                }
                Divider()
                Button(action: openPrivate) {
                    HStack(spacing: 10) {
                        Label("Privat chat", systemImage: "lock")
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.text)
            }
        }
    }

    private var chatActions: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            FadedPrimaryButton("Chat på iPhone", icon: "bubble.left", action: openChat)
            FadedSecondaryButton("Modeller", icon: "square.stack", action: openModels)
        }
    }
}
