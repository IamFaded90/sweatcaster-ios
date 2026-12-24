import SwiftUI
import Observation

// Home holds only an unsent, in-memory draft. The private chat and demo never share it.
@Observable @MainActor final class HomeChatEntry {
    var text = ""
}

// One static wash behind the navigation bar. No animation, timers or model work.
struct HomeSky: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        ZStack(alignment: .top) {
            palette.background
            if !solid {
                let dark = palette.isDark
                RadialGradient(colors: [Color.indigo.opacity(dark ? 0.46 : 0.17), .clear],
                               center: UnitPoint(x: 0.76, y: 0.1), startRadius: 0, endRadius: 380)
                RadialGradient(colors: [Color.teal.opacity(dark ? 0.20 : 0.12), .clear],
                               center: UnitPoint(x: 0, y: 0.4), startRadius: 0, endRadius: 300)
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

// A folded ribbon drawn in the corner, behind the greeting. Moves with the scroll content.
private struct HomeRibbon: View {
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let colors: [Color] = [palette.iris.opacity(0), palette.iris, palette.cyan, palette.iris]
            let ink = GraphicsContext.Shading.linearGradient(Gradient(colors: colors),
                startPoint: .init(x: 0, y: h), endPoint: .init(x: w, y: 0))
            for line in 0..<32 {
                let t = CGFloat(line) / 31
                var path = Path()
                path.move(to: .init(x: 0, y: h * (0.62 + 0.26 * t)))
                path.addCurve(to: .init(x: w, y: h * (0.06 + 0.58 * t)),
                              control1: .init(x: w * 0.45, y: h * (1.22 - t)),
                              control2: .init(x: w * 0.62, y: h * (-0.65 + 2 * t)))
                context.opacity = (0.14 + 0.66 * pow(Double(t), 4)) * (palette.isDark ? 1 : 0.65)
                context.stroke(path, with: ink, lineWidth: line == 31 ? 1.8 : 0.85)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

@MainActor private struct HomeComposer: View {
    @Bindable var entry: HomeChatEntry
    let demo: Bool
    let openChat: () -> Void
    let openCamera: () -> Void
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    @FocusState private var writing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 4) {
                TextField("Skriv til FadedAI", text: $entry.text,
                          prompt: Text("Hvad kan jeg hjælpe med?").foregroundColor(palette.secondary), axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(2...6).focused($writing)
                    .font(.title3.weight(.medium)).accessibilityLabel("Skriv til FadedAI")
                    .padding(.horizontal, 4)
                if !entry.text.isEmpty {
                    Button { entry.text = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("Ryd tekst på Hjem")
                }
            }
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 6))
            layout {
                HStack(spacing: 6) {
                    if !demo {
                        Button { writing = false; openCamera() } label: {
                            Image(systemName: "camera").frame(width: 44, height: 44)
                                .background(palette.cyan.opacity(0.13), in: Circle())
                        }.accessibilityLabel("Åbn kamera")
                    }
                    Menu {
                        if !demo {
                            Button("Gennemgå indbakken", systemImage: "envelope") {
                                suggest("Hvilke ulæste mails i min Gmail kræver, at jeg gør noget? Vis frister og afsendere.")
                            }
                        }
                        Button("Sammenlign tilbud", systemImage: "arrow.left.arrow.right") {
                            suggest("Sammenlign mine to tilbud i DKK med fragt. Hvad mangler, før jeg kan vælge?")
                        }
                        Button("Lav en plan", systemImage: "list.bullet") {
                            suggest("Hjælp mig med at dele denne opgave op i konkrete trin. ")
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                            Text("Forslag").font(.subheadline.weight(.medium))
                        }.frame(minHeight: 44).padding(.horizontal, 6)
                    }.accessibilityHint("Indsætter et forslag, du selv kan rette")
                }.foregroundStyle(palette.cyan)
                if !size.isAccessibilitySize { Spacer(minLength: 0) }
                Button {
                    writing = false
                    openChat()
                } label: {
                    HStack(spacing: 7) {
                        Text("Åbn chat")
                        Image(systemName: "arrow.right")
                    }.font(.subheadline.bold()).padding(.horizontal, 16).frame(minHeight: 46)
                        .foregroundStyle(palette.onIris).background(palette.iris, in: Capsule())
                }
                .accessibilityHint("Åbner teksten som kladde. Du sender selv i chatten.")
            }
        }
        .buttonStyle(.plain).foregroundStyle(palette.text).tint(palette.iris)
        .padding(16).background {
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            shape.fill(palette.card)
                .overlay {
                    if !solid {
                        shape.fill(LinearGradient(colors: [palette.iris.opacity(0.12), .clear, palette.cyan.opacity(0.09)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [palette.iris, palette.cyan.opacity(0.46), palette.iris.opacity(0.45)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                                       lineWidth: writing || contrast == .increased ? 2 : 1)
                }
        }
        .privacySensitive()
    }

    private func suggest(_ value: String) {
        let insertion = entry.text.isEmpty ? value : "\n" + value
        entry.text += insertion
        writing = true
    }
}

@MainActor struct FadedDashboardHero: View {
    let entry: HomeChatEntry
    let demo: Bool
    let openChat: () -> Void
    let openCamera: () -> Void
    let openPlan: () -> Void
    let openVillage: () -> Void
    let openGuide: () -> Void
    let unread: Bool
    let planSummary: String?
    let now: Date
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceTransparency) private var solid
    @AppStorage("fadedai.home.nickname") private var nickname = ""
    @State private var draft = ""
    @State private var editing = false
    private var hour: Int { Calendar.current.component(.hour, from: now) }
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
            welcome
            HomeComposer(entry: entry, demo: demo, openChat: openChat, openCamera: openCamera)
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) :
                AnyLayout(HStackLayout(spacing: 12))
            layout {
                gateway("Min dag", symbol: "calendar", tint: palette.cyan,
                        detail: planSummary ?? "Planlæg dagen", action: openPlan)
                gateway("Landsbyen", symbol: "house.lodge", tint: palette.iris,
                        detail: "Besøg dine AI’er", village: true, action: openVillage)
            }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(now.formatted(.dateTime.locale(Locale(identifier: "da_DK")).weekday(.wide).day().month(.wide)))
                    .font(.subheadline.weight(.medium)).foregroundStyle(palette.secondary)
                Spacer(minLength: 4)
                Button(action: openGuide) {
                    Label(unread ? "Nyt" : "Guide", systemImage: "sparkles")
                        .font(.subheadline.bold()).padding(.horizontal, 12).padding(.vertical, 7)
                        .background(palette.card, in: Capsule())
                        .overlay { Capsule().strokeBorder(palette.iris.opacity(0.35)) }
                        .frame(minHeight: 44)
                }.buttonStyle(.plain).foregroundStyle(palette.iris)
                    .accessibilityLabel(unread ? "Nyt i FadedAI" : "Åbn guiden igen")
            }
            Button { draft = nickname; editing = true } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(nickname.isEmpty ? greeting : "\(greeting), \(nickname)")
                        .font(.system(.largeTitle, design: .rounded).bold()).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(palette.secondary)
                }.frame(minHeight: 44)
            }.buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHint("Tilpas dit navn på Hjem")
        }
        .background(alignment: .trailing) {
            if !size.isAccessibilitySize && !solid {
                HomeRibbon().frame(width: 174, height: 100).offset(x: 24, y: 8)
                    .opacity(nickname.isEmpty ? 1 : 0.32)
            }
        }
        .foregroundStyle(palette.text)
        .alert("Navn på Hjem", isPresented: $editing) {
            TextField("Kaldenavn", text: $draft)
            Button("Gem") { nickname = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32)) }
            if !nickname.isEmpty { Button("Fjern navn", role: .destructive) { nickname = "" } }
            Button("Annuller", role: .cancel) {}
        } message: { Text("Bruges kun i din hilsen på denne enhed.") }
    }

    private func gateway(_ title: String, symbol: String, tint: Color, detail: String,
                         village: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: symbol).font(.title2).foregroundStyle(tint)
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.footnote.bold())
                }.padding(.bottom, 6).accessibilityHidden(true)
                Text(title).font(.headline)
                Text(detail).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(palette.secondary)
            }
            .foregroundStyle(palette.text).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 80, maxHeight: .infinity, alignment: .topLeading)
            .padding(15)
            .background {
                let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                shape.fill(palette.card)
                    .overlay(alignment: .topTrailing) {
                        if !solid, village, let art = VillageAssets.image(named: hour >= 18 || hour < 6
                            ? "preview_village_night" : "preview_village_day", subdirectory: "previews") {
                            Image(uiImage: art).resizable().interpolation(.none).scaledToFill()
                                .frame(width: 128, height: 68).clipped()
                                .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom))
                                .mask(LinearGradient(colors: [.clear, .white, .clear], startPoint: .leading, endPoint: .trailing))
                                .opacity(0.85).accessibilityHidden(true)
                        }
                    }
                    .overlay { shape.fill(LinearGradient(colors: [tint.opacity(0.18), .clear],
                                                          startPoint: .topLeading, endPoint: .bottomTrailing)) }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(tint.opacity(0.24)) }
            }
        }.buttonStyle(.plain)
    }
}

@MainActor struct HomeGuide: View {
    static let seenKey = "fadedai.home.guide.assistant.v1"
    let demo: Bool
    let api: LiveAPI?
    let openChat: () -> Void
    let openCreative: () -> Void
    @AppStorage(HomeGuide.seenKey) private var seen = false
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button(action: openChat) {
                    row("bubble.left", "Start med en besked", "Skriv på Hjem eller vælg Forslag. I Chat kan du rette teksten og vælge, hvor svaret skal laves, før du sender.")
                }
                if !demo {
                    NavigationLink { PhoneConnectionDiagnosticsView(api: api) } label: {
                        row("stethoscope", "Tjek din opsætning", api == nil
                            ? "PC’en er ikke tilsluttet. Tjek iPhone og dine forbindelser her."
                            : "Tjek iPhone, PC og tjenester. Du vælger selv, hvornår tjekket skal køre.")
                    }
                    NavigationLink { PhoneAPIKeyView() } label: {
                        row("key", "Tilføj en API-nøgle", "Vælg udbyderen, og indsæt nøglen i det sikre felt. Brug Forbindelser til konti med login som Gmail.")
                    }
                    Button(action: openChat) {
                        row("cpu", "Lad iPhone vælge model", "Vælg iPhone og Auto i Chat. Under svaret kan du se, hvad der talte for modellen.")
                    }
                    Button(action: openCreative) {
                        row("eye", "Gennemse dine ændringer", "Se hvad du gemmer, og tjek den valgte version, før du deler.")
                    }
                }
            }.buttonStyle(.plain).padding(FadedSpacing.edge).frame(maxWidth: 620)
        }
        .navigationTitle("Nyt i FadedAI").navigationBarTitleDisplayMode(.inline)
        .background { FadedBackground() }
        .onAppear { if !demo { seen = true } }
    }

    private func row(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(palette.iris).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline).foregroundStyle(palette.text)
                Text(detail).font(.subheadline).foregroundStyle(palette.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.secondary)
        }.multilineTextAlignment(.leading).padding(16).fadedGlassSurface(radius: 22, interactive: true)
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
