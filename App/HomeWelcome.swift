import SwiftUI
import Observation

// Home holds only an unsent, in-memory draft. The private chat and demo never share it.
@Observable @MainActor final class HomeChatEntry {
    var text = ""
}

/// A shared sunset for the welcome screen and the signed-in home.
struct HomeSky: View {
    var subdued = false
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @State private var entered = false

    var body: some View {
        ZStack {
            palette.card
            if palette.isNormal, !solid, contrast == .standard {
                LinearGradient(colors: [Color(red: 0.68, green: 0.69, blue: 0.75),
                                        Color(red: 1, green: 0.80, blue: 0.62), palette.sunset],
                               startPoint: .top, endPoint: .bottom)
                GeometryReader { proxy in
                    let side = min(proxy.size.width * 0.30, proxy.size.height * 0.53)
                    let still = reduceMotion || calmMotion
                    Circle().fill(palette.sunset.opacity(0.35))
                        .frame(width: side * 1.42, height: side * 1.42)
                        .position(x: proxy.size.width * 0.78, y: proxy.size.height * 0.52)
                    Circle().fill(palette.card.opacity(0.82))
                        .frame(width: side, height: side)
                        .shadow(color: palette.sunset, radius: 22)
                        .position(x: proxy.size.width * 0.78, y: proxy.size.height * 0.52)
                        .offset(y: entered || still ? 0 : 7)
                        .animation(FadedMotion.navigationAnimation(reduceMotion: still), value: entered)
                        .onAppear { entered = true }
                    Ridge().fill(palette.lime.opacity(0.32))
                    Ridge(foreground: true).fill(palette.text.opacity(0.86))
                    birdsAndPines
                    LinearGradient(colors: [palette.background.opacity(0.87), palette.background.opacity(subdued ? 0.72 : 0)],
                                   startPoint: UnitPoint(x: 0.24, y: 0.5), endPoint: UnitPoint(x: 0.75, y: 0.5))
                }
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }

    private var birdsAndPines: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            var birds = Path()
            for (x, y, span) in [(0.56, 0.35, 7.0), (0.63, 0.29, 5.0), (0.59, 0.44, 4.0)] as [(CGFloat, CGFloat, CGFloat)] {
                birds.move(to: CGPoint(x: x * w - span, y: y * h - 2))
                birds.addQuadCurve(to: CGPoint(x: x * w, y: y * h + 1), control: CGPoint(x: x * w - 2, y: y * h - 3))
                birds.addQuadCurve(to: CGPoint(x: x * w + span, y: y * h - 3), control: CGPoint(x: x * w + 2, y: y * h - 3))
            }
            context.stroke(birds, with: .color(palette.text), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            var pines = Path()
            for (x, scale) in [(0.73, 0.14), (0.80, 0.19), (0.89, 0.30), (0.95, 0.39), (1.0, 0.30)] as [(CGFloat, CGFloat)] {
                let height = min(80, h * scale)
                for n in 0..<3 {
                    let top = h * 0.81 - height * (1 - CGFloat(n) * 0.26)
                    let width = height * (0.13 + CGFloat(n) * 0.045)
                    pines.move(to: CGPoint(x: x * w, y: top))
                    pines.addLine(to: CGPoint(x: x * w + width, y: top + height * 0.5))
                    pines.addLine(to: CGPoint(x: x * w - width, y: top + height * 0.5))
                    pines.closeSubpath()
                }
            }
            context.fill(pines, with: .color(palette.text.opacity(0.92)))
        }
    }

    private struct Ridge: Shape {
        var foreground = false
        func path(in rect: CGRect) -> Path {
            let w = rect.width, h = rect.height
            var p = Path()
            p.move(to: CGPoint(x: 0, y: h))
            p.addLine(to: CGPoint(x: 0, y: h * (foreground ? 0.93 : 0.70)))
            p.addCurve(to: CGPoint(x: 0.56 * w, y: h * (foreground ? 0.92 : 0.80)),
                       control1: CGPoint(x: 0.20 * w, y: h * (foreground ? 0.74 : 0.60)),
                       control2: CGPoint(x: 0.42 * w, y: h * (foreground ? 0.98 : 0.88)))
            p.addQuadCurve(to: CGPoint(x: w, y: h * (foreground ? 0.68 : 0.53)),
                           control: CGPoint(x: 0.84 * w, y: 0.69 * h))
            p.addLine(to: CGPoint(x: w, y: h))
            p.closeSubpath()
            return p
        }
    }
}

struct NotebookHills: View {
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        Canvas { context, size in
            let point: (CGFloat, CGFloat) -> CGPoint = { CGPoint(x: $0 * size.width, y: $1 * size.height) }
            let center = point(0.65, 0.60)
            let radius = min(size.width * 0.22, size.height * 0.29)
            var sun = Path()
            sun.addArc(center: center, radius: radius, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            sun.closeSubpath()
            context.fill(sun, with: .color(palette.sunset.opacity(0.6)))
            context.stroke(sun, with: .color(palette.notebookAction), lineWidth: 1.5)
            var rays = Path()
            for index in 1...8 {
                let angle = CGFloat(index) * .pi / 9
                func radial(_ factor: CGFloat) -> CGPoint {
                    CGPoint(x: center.x + cos(angle) * radius * factor, y: center.y - sin(angle) * radius * factor)
                }
                rays.move(to: radial(1.14))
                rays.addLine(to: radial(index.isMultiple(of: 2) ? 1.45 : 1.31))
            }
            context.stroke(rays, with: .color(palette.notebookAction), lineWidth: 1.2)
            var hills = Path()
            hills.move(to: point(0.01, 0.67))
            hills.addCurve(to: point(0.99, 0.59), control1: point(0.34, 0.38), control2: point(0.44, 0.81))
            hills.move(to: point(0.05, 0.79))
            hills.addCurve(to: point(0.97, 0.80), control1: point(0.5, 0.91), control2: point(0.63, 0.40))
            context.stroke(hills, with: .color(palette.iris), lineWidth: 1.7)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Short, hand-drawn stroke under the greeting on the illustrated board.
struct HomeMarker: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY),
                       control: CGPoint(x: rect.midX, y: -rect.midY))
        return p
    }
}

@MainActor struct HomeComposer: View {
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 4) {
                TextField("Skriv til FadedAI", text: $entry.text,
                          prompt: Text(palette.isNormal ? "Hvad skal vi lave i dag?" : "Hvad kan jeg hjælpe med?")
                            .foregroundColor(palette.isNormal ? palette.card : palette.secondary), axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...6).focused($writing)
                    .font(.body).frame(minHeight: 40).accessibilityLabel("Skriv til FadedAI")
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
                }.foregroundStyle(palette.isNormal ? palette.card : palette.cyan)
                if !size.isAccessibilitySize { Spacer(minLength: 0) }
                Button {
                    writing = false
                    openChat()
                } label: {
                    HStack(spacing: 7) {
                        Text("Åbn chat")
                        Image(systemName: "arrow.right")
                    }.font(.subheadline.bold()).padding(.horizontal, 14).frame(minHeight: 44)
                        .foregroundStyle(palette.isNormal ? palette.text : palette.onIris)
                        .background(palette.isNormal ? palette.actionFill : palette.iris, in: Capsule())
                }
                .accessibilityHint("Åbner teksten som kladde. Du sender selv i chatten.")
            }
        }
        .buttonStyle(.plain).foregroundStyle(palette.isNormal ? palette.card : palette.text)
        .tint(palette.isNormal ? palette.sunset : palette.iris)
        .padding(.horizontal, 12).padding(.vertical, 8).background {
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            shape.fill(palette.isNormal ? palette.text : palette.card)
                .overlay {
                    if palette.isDark, !solid, contrast == .standard {
                        shape.fill(LinearGradient(colors: [palette.iris.opacity(0.12), .clear, palette.cyan.opacity(0.09)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
                .overlay {
                    shape.strokeBorder(writing ? (palette.isNormal ? palette.sunset : palette.iris) : contrast == .increased ? palette.secondary : palette.border,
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

/// Source photographs only. The rectangles exclude phone frames, labels, buttons
/// and example data. Never render a full design board when a resource changes.
@MainActor enum MuseHomeScenes {
    private static func tiles(_ name: String, _ areas: [CGRect]) -> [Image?] {
        guard let url = Bundle.main.url(forResource: "muse-\(name)-original", withExtension: "png", subdirectory: "Mascots"),
              let source = UIImage(contentsOfFile: url.path)?.cgImage,
              source.width == 1536, source.height == 1024 else { return areas.map { _ in nil } }
        return areas.map { area in
            guard let crop = source.cropping(to: area) else { return nil }
            return Image(uiImage: UIImage(cgImage: crop, scale: 2, orientation: .up))
        }
    }
    private static let home = tiles("core", [
        CGRect(x: 55, y: 185, width: 449, height: 108),
        CGRect(x: 69, y: 680, width: 199, height: 139),
        CGRect(x: 288, y: 682, width: 200, height: 137)
    ])
    private static let village = tiles("world", [
        CGRect(x: 64, y: 226, width: 422, height: 270),
        CGRect(x: 65, y: 600, width: 204, height: 128),
        CGRect(x: 288, y: 600, width: 199, height: 128)
    ])
    static var horizon: Image? { home[0] ?? MuseTool.dawn.artwork }
    static var record: Image? { home[1] ?? MuseTool.turntable.artwork }
    static var balcony: Image? { home[2] ?? MusePlace.terrace.darkArtwork }
    static var terrace: Image? { village[0] ?? MusePlace.terrace.darkArtwork }
    static var office: Image? { village[1] ?? MuseTool.office.artwork }
    static var garden: Image? { village[2] ?? MuseTool.garden.artwork }
}

@MainActor struct FadedDashboardHero: View {
    let entry: HomeChatEntry
    let demo: Bool
    let openChat: () -> Void
    let openCamera: () -> Void
    let openPlan: () -> Void
    let openVillage: () -> Void
    let openGuide: () -> Void
    let openAttention: () -> Void
    let awaitingApproval: UUID?
    let unread: Bool
    let planSummary: String?
    let pcOnline: Bool?
    let now: Date
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @AppStorage("fadedai.home.nickname") private var nickname = ""
    @State private var draft = ""
    @State private var editing = false
    @State private var greeted = false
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
        VStack(alignment: .leading, spacing: 10) {
            welcome
            if palette.theme != .faded {
                HomeComposer(entry: entry, demo: demo, openChat: openChat, openCamera: openCamera)
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) :
                    AnyLayout(HStackLayout(spacing: 10))
                layout {
                    gateway(palette.isNormal ? "Dagens fokus" : "Dagsplan", symbol: "calendar", tint: palette.iris,
                            detail: planSummary ?? "Planlæg dagen", action: openPlan)
                    gateway("Landsbyen", symbol: "house.lodge", tint: palette.green,
                            detail: "Besøg dine AI’er", village: true, action: openVillage)
                }
            }
        }
    }

    private var salutation: String {
        if palette.isNormal { return "Hej igen,\n" + (nickname.isEmpty ? "ven." : nickname) }
        return nickname.isEmpty ? greeting : "\(greeting), \(nickname)"
    }

    private var dateLabel: some View {
        Text(now.formatted(.dateTime.locale(Locale(identifier: "da_DK")).weekday(.wide).day().month(.wide)))
            .font(.subheadline).foregroundStyle(palette.isNormal ? palette.text : palette.secondary)
    }

    private var guide: some View {
        Button(action: openGuide) {
            Label(unread ? "Nyt" : "Guide", systemImage: "sparkles")
                .font(.footnote.bold()).padding(.horizontal, 10).padding(.vertical, 7)
                .background(palette.isNormal ? palette.actionFill : palette.card, in: Capsule())
                .overlay { Capsule().strokeBorder(palette.border) }
                .frame(minHeight: 44)
        }.buttonStyle(.plain).foregroundStyle(palette.iris)
            .accessibilityLabel(unread ? "Nyt i FadedAI" : "Åbn guiden igen")
    }

    private var nameButton: some View {
        Button { draft = nickname; editing = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(salutation)
                    .font(.system(palette.isNormal || palette.theme == .faded ? .largeTitle : palette.isDark ? .title : .title2,
                                  design: palette.theme == .day ? .serif : .rounded, weight: palette.isNormal ? .heavy : .bold))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if palette.theme != .faded {
                    Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(palette.secondary)
                }
            }.frame(minHeight: 44)
        }.buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("Tilpas dit navn på Hjem")
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 6) {
            if palette.isNormal {
                illustratedGreeting
            } else if palette.theme == .faded {
                VStack(spacing: 0) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 0) {
                            nameButton
                            Button(action: openPlan) {
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 7) {
                                        dateLabel
                                        Text(now, style: .time).font(.subheadline.monospacedDigit())
                                    }.fixedSize()
                                    VStack(alignment: .leading, spacing: 2) {
                                        dateLabel
                                        Text(now, style: .time).font(.subheadline.monospacedDigit())
                                    }
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(MusePress()).accessibilityHint("Åbn dagsplanen")
                            if let pcOnline { connection(pcOnline) }
                        }
                        Spacer(minLength: 4)
                        let bell = Group {
                            Image(systemName: demo ? "questionmark.circle" : "bell")
                                .font(.title2).foregroundStyle(palette.cyan)
                                .frame(width: 44, height: 44).background(palette.card, in: Circle())
                                .overlay { Circle().strokeBorder(palette.border) }
                                .overlay(alignment: .topTrailing) {
                                    if awaitingApproval != nil { Circle().fill(palette.cyan).frame(width: 10, height: 10).padding(4) }
                                }
                        }
                        if let awaitingApproval {
                            NavigationLink {
                                PhoneAgentTaskDetail(id: awaitingApproval, owner: ChatView.mainPreferenceOwnerID)
                            } label: { bell }
                            .buttonStyle(MusePress()).accessibilityLabel("Gennemgå opgaven, der afventer dit svar")
                            .contextMenu { Button("Alle ventende handlinger", action: openAttention) }
                        } else {
                            Button(action: demo ? openGuide : openAttention) { bell }
                                .buttonStyle(MusePress()).accessibilityLabel(demo ? "Åbn guiden" : "Afventer dig")
                        }
                    }
                    .padding(.horizontal, FadedSpacing.edge).padding(.top, 6)
                    .padding(.bottom, size.isAccessibilitySize ? 78 : 112)
                    .background {
                        LinearGradient(colors: [Color(red: 0.08, green: 0.22, blue: 0.56),
                                                Color(red: 0.23, green: 0.43, blue: 0.73),
                                                Color(red: 0.87, green: 0.62, blue: 0.64)],
                                       startPoint: .top, endPoint: .bottom)
                            .overlay(alignment: .bottom) {
                                if let image = MuseHomeScenes.horizon {
                                    image.resizable().scaledToFill()
                                        .frame(maxWidth: .infinity).frame(height: 126, alignment: .center).clipped()
                                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                                     .init(color: .white, location: 0.18)],
                                                             startPoint: .top, endPoint: .bottom))
                                        .accessibilityHidden(true)
                                }
                            }
                            // Fade the photograph directly into the page at both edges.
                            // This also avoids a hard band when the weather card is hidden.
                            .mask(LinearGradient(stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .white, location: 0.26),
                                .init(color: .white, location: 0.80),
                                .init(color: .clear, location: 1)
                            ], startPoint: .top, endPoint: .bottom))
                            .allowsHitTesting(false)
                    }.clipped()
                }
                .padding(.horizontal, -FadedSpacing.edge)
                .padding(.top, -FadedSpacing.edge)
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        if palette.isDark { nameButton }
                        else { Text("Min dag").font(.title.bold()).accessibilityAddTraits(.isHeader) }
                        dateLabel
                    }
                    Spacer(minLength: 4)
                    guide
                }
                if palette.isDark {
                    if let image = MuseTool.dawn.artwork, palette.theme != .oled {
                        VStack(spacing: 0) {
                            MuseThumbnail(image: image, height: 100, radius: 0)
                            clockCard
                        }
                        .clipShape(.rect(cornerRadius: 18))
                        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(palette.border).allowsHitTesting(false) }
                    } else { clockCard }
                }
                else { illustratedGreeting }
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

    private var illustratedGreeting: some View {
        let normal = palette.isNormal
        let showPortrait = size <= .xLarge && nickname.count < 17
        return VStack(alignment: .leading, spacing: 0) {
            if normal {
                HStack(spacing: 6) {
                    dateLabel
                    Spacer(minLength: 0)
                    guide.rotationEffect(.degrees(-4))
                }
                .padding(.horizontal, 14).padding(.top, 5)
            }
            HStack(alignment: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    nameButton
                        .overlay(alignment: .bottomLeading) {
                            if normal {
                                HomeMarker().stroke(palette.lime, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                    .frame(width: 72, height: 5).offset(y: 2)
                                    .accessibilityHidden(true).allowsHitTesting(false)
                            }
                        }
                    if !normal {
                        Text(planSummary ?? "Hvad vil du nå i dag?").font(.subheadline).privacySensitive()
                            .foregroundStyle(palette.secondary)
                    }
                    if let pcOnline { connection(pcOnline) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 16).padding(.vertical, normal ? 20 : 14)
                if showPortrait {
                    MusePose.wave.image.resizable().scaledToFit()
                        .frame(width: normal ? 134 : 102, height: normal ? 146 : 106, alignment: .bottom)
                        .offset(y: greeted || reduceMotion || calmMotion ? 0 : 7)
                        .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: greeted)
                        .onAppear { greeted = true }
                        .accessibilityHidden(true).allowsHitTesting(false)
                } else {
                    Spacer(minLength: normal && size <= .large && nickname.count < 12 ? 96 : 14)
                }
            }
        }
        .background { HomeSky(subdued: size > .large || nickname.count >= 12) }
        .clipShape(.rect(cornerRadius: 19))
        .overlay { RoundedRectangle(cornerRadius: 19).strokeBorder(palette.border).allowsHitTesting(false) }
    }

    private func connection(_ online: Bool) -> some View {
        Label(online ? "PC tilsluttet" : "PC offline", systemImage: "desktopcomputer")
            .font(.caption.weight(.medium))
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(palette.card, in: Capsule())
            .overlay { Capsule().strokeBorder(palette.border) }
    }

    private var clockCard: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(palette.cyan.opacity(0.20), lineWidth: 3)
                    Circle().trim(from: 0, to: CGFloat(hour * 60 + Calendar.current.component(.minute, from: now)) / 1440)
                        .stroke(palette.cyan, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: (6..<18).contains(hour) ? "sun.max.fill" : "moon.stars.fill")
                        .font(.title3).foregroundStyle(palette.actionFill)
                }
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(now, style: .time).font(.title.bold()).monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion),
                                   value: Calendar.current.component(.minute, from: now))
                    Text("Lokal tid").font(.caption).foregroundStyle(palette.secondary)
                }
            }
            if !size.isAccessibilitySize { Spacer(minLength: 0) }
            if let pcOnline { connection(pcOnline) }
            else if let planSummary {
                Text(planSummary).font(.subheadline.bold()).privacySensitive()
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background { ChatGlassSurface(radius: 18, colors: [palette.cyan, palette.purple]) }
    }

    private func gateway(_ title: String, symbol: String, tint: Color, detail: String,
                         village: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                if palette.isDark, let image = village ? MusePlace.terrace.darkArtwork : MuseTool.office.artwork {
                    MuseThumbnail(image: image, height: 90, radius: 10)
                }
                Label(title, systemImage: symbol)
                    .font(.subheadline.bold()).foregroundStyle(palette.isNormal ? palette.text : tint)
                Text(detail).font(.caption).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(palette.isNormal ? palette.text : palette.secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity, alignment: .leading)
            .padding(12)
            .background {
                let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
                shape.fill(palette.card)
                    .overlay {
                        if !solid, palette.theme != .oled {
                            let wash = palette.isNormal && !village ? palette.actionFill : tint
                            shape.fill(wash.opacity(palette.isNormal ? (village ? 0.17 : 0.42) : palette.isDark ? 0.11 : 0.04))
                        }
                    }
                    .overlay { shape.strokeBorder(palette.border) }
            }
        }.buttonStyle(FadedPressStyle())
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
