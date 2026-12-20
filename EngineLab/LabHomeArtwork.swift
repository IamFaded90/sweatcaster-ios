import SwiftUI

/// The light curve sits behind the system status bar and does not intercept gestures.
private struct LabHorizon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: rect.maxX, y: 0))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.height * 0.62))
        path.addQuadCurve(to: CGPoint(x: 0, y: rect.height * 0.62),
                          control: CGPoint(x: rect.midX, y: rect.height * 1.38))
        path.closeSubpath()
        return path
    }
}

struct LabHomeSky: View {
    let light: LabDaylight
    let weather: LabPrecipitation?
    @AppStorage(LabWallpaper.key) private var backdrop = LabBackdrop.tint.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase

    private var glow: Color {
        switch light {
        case .dawn: Color(red: 1, green: 0.52, blue: 0.36)
        case .day: Color(red: 0.22, green: 0.72, blue: 0.97)
        case .dusk: Color(red: 1, green: 0.31, blue: 0.12)
        case .night: Color(red: 0.36, green: 0.33, blue: 0.88)
        }
    }

    var body: some View {
        let custom = backdrop != LabBackdrop.tint.rawValue
        let color = custom ? Color.white : glow
        ZStack(alignment: .top) {
            LabHorizon()
                .fill(LinearGradient(colors: [color.opacity(0.08), color.opacity(0.52), color],
                                     startPoint: .top, endPoint: .bottom))
                .overlay {
                    RadialGradient(colors: [.orange.opacity(custom ? 0 : light == .dusk ? 0.75 : 0), .clear],
                                   center: .bottom, startRadius: 0, endRadius: 92).clipShape(LabHorizon())
                }
                .shadow(color: color.opacity(0.6), radius: 32, y: 10)
                .shadow(color: color.opacity(0.42), radius: 9, y: 2)
                .frame(height: 124)
                .opacity(custom ? 0.11 : 1)
            if let weather, weather != .dry, phase == .active {
                LabWeatherVeil(condition: weather)
                    .mask(LinearGradient(colors: [.clear, .white, .white, .clear],
                                         startPoint: .top, endPoint: .bottom))
            }
        }
        .frame(height: 173, alignment: .top)
        .animation(reduced ? nil : .easeInOut(duration: 1.2), value: light)
        .animation(reduced ? nil : .easeInOut(duration: 0.4), value: weather)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A bundled example for the locked image studio. No private results are read here.
struct LabShoreCard: View {
    let edit: () -> Void
    let newChat: () -> Void
    let voice: () -> Void
    let services: () -> Void
    let busy: Bool
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
        ZStack(alignment: .bottomTrailing) {
            Button(action: edit) {
                Text("Fortsæt billedet")
                    .font(.title2.weight(.semibold))
                    .padding(.leading, 22).padding(.trailing, 86).padding(.bottom, 28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .background {
                        GeometryReader { area in
                            Image("HomeShore").resizable().scaledToFill()
                                .frame(width: area.size.width, height: area.size.height)
                                .overlay(LinearGradient(stops: [
                                    .init(color: .clear, location: 0.39),
                                    .init(color: .black.opacity(0.18), location: 0.57),
                                    .init(color: .black.opacity(0.84), location: 1)
                                ], startPoint: .top, endPoint: .bottom))
                        }
                    }
                    .clipShape(shape).contentShape(shape)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fortsæt billedet · dansk kyst ved solnedgang")
            .accessibilityHint("Lås billedstudiet op og brug eksemplet som reference.")
            .accessibilityIdentifier("home.shore")
            Menu {
                Button("Ny tråd", systemImage: "square.and.pencil", action: newChat).disabled(busy)
                Button("Talesamtale", systemImage: "waveform", action: voice).disabled(busy)
                Button("Billedstudie", systemImage: "photo", action: edit)
                Button("Forbindelser", systemImage: "puzzlepiece.extension", action: services)
            } label: {
                Image(systemName: "plus").font(.title.weight(.medium))
                    .foregroundStyle(.black).frame(width: 60, height: 60)
                    .background(LabPalette.apricot.gradient, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.42)))
            }.accessibilityLabel("Start noget nyt").padding(12)
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(type.isAccessibilitySize ? 0.93 : 1.24, contentMode: .fit)
        .overlay(shape.strokeBorder(.white.opacity(0.22)).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.2), radius: 16, y: 7)
    }
}

struct LabHomeDock: View {
    let home: () -> Void
    let work: () -> Void
    let profile: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: home) {
                VStack(spacing: 2) {
                    Image(systemName: "house.fill").font(.title2)
                    Text("Hjem").font(.caption.weight(.medium))
                }.foregroundStyle(.mint)
                    .frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
            }
            .accessibilityAddTraits(.isSelected)
            .accessibilityHint("Åbn menuen")
            dockItem("Arbejde", systemImage: "calendar", action: work)
            dockItem("Botprofil", systemImage: "person", action: profile)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 7)
        .labGlass(in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .padding(.horizontal, 16).padding(.vertical, 9)
    }

    private func dockItem(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).font(.title)
                .foregroundStyle(.white.opacity(0.78))
                .frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }
}
