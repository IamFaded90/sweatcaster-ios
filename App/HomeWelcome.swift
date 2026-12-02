import SwiftUI

struct FadedDashboardHero: View {
    let openAssistant: () -> Void
    let openVillage: () -> Void
    let openEvening: () -> Void
    let openContinue: () -> Void
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<11: "Godmorgen"
        case 11..<17: "Hej igen"
        case 17..<23: "God aften"
        default: "Din stille stund"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month()))
                .font(.subheadline.weight(.medium)).foregroundStyle(palette.secondary)
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(greeting).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("Dit lille univers").font(.title2.weight(.medium)).foregroundStyle(palette.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize { FadedWorldArtwork().frame(width: 132, height: 150).accessibilityHidden(true) }
            }
            FadedPrimaryButton("Assistent og opgaver", icon: "sparkles", action: openAssistant)
            FadedSecondaryButton("Planlæg min aften", icon: "moon.stars", action: openEvening)
            ViewThatFits(in: .horizontal) {
                HStack { small("Fortsæt", icon: "play.circle", action: openContinue); small("Besøg landsbyen", icon: "house.lodge", action: openVillage) }
                VStack { small("Fortsæt", icon: "play.circle", action: openContinue); small("Besøg landsbyen", icon: "house.lodge", action: openVillage) }
            }
        }.padding(22).foregroundStyle(palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: FadedRadius.hero)
                    .fill(LinearGradient(colors: [FadedBrand.mint.opacity(palette.isDark ? 0.16 : 0.08), FadedBrand.blue.opacity(0.10), FadedColors.purple.opacity(0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .fadedGlassSurface(radius: FadedRadius.hero)
            .shadow(color: FadedBrand.mint.opacity(0.07), radius: 22, y: 7)
    }
    private func small(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48) }
            .buttonStyle(.bordered)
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
