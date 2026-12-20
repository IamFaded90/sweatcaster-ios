#if canImport(UIKit)
import SwiftUI
import Combine

/// Keep high-rate audio updates below the screen's state machine. Only the
/// speaking portrait and the level display have to respond to meter changes.
struct LabTalkHero: View {
    @ObservedObject var meter: LabMouthMeter
    let bot: LabBot
    let mood: LabHumanMood
    let size: CGFloat
    let animate: Bool

    var body: some View {
        let opening = mood == .speaking ? meter.opening : nil
        ZStack {
            RadialGradient(
                colors: [Color.orange.opacity(0.9), Color(red: 1, green: 0.41, blue: 0.16).opacity(0.52),
                         Color(red: 1, green: 0.36, blue: 0.15).opacity(0.12), .clear],
                center: UnitPoint(x: 0.5, y: 0.36), startRadius: size * 0.09, endRadius: size * 0.53
            )
            Group {
                if bot.mascotID == "classic" {
                    LabCompanion(look: bot.look, mood: mood, animate: animate,
                                 appearance: bot.appearance, mouthOpen: opening,
                                 variant: bot.mascotID, motion: bot.motionLevel)
                        .scaleEffect(size / 68)
                } else {
                    YoungYNView(mood: mood, portrait: true, animate: animate, mouthOpen: opening,
                                motion: bot.motionLevel, variant: bot.mascotID)
                }
            }
            .frame(width: size, height: size)
            .mask {
                LinearGradient(stops: [
                    .init(color: .white, location: 0.74),
                    .init(color: .white.opacity(0.6), location: 0.87),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Mirrored amplitude history, newest in the middle. It never simulates
/// speech. At true silence only the dot baseline is visible.
struct LabTalkWaveform: View {
    let mic: LabListening
    let meter: LabMouthMeter
    let listening: Bool
    let reduceMotion: Bool
    @State private var history = Array(repeating: 0.0, count: 13)

    private func sample(_ value: Double) {
        history.removeLast()
        history.insert(value.isFinite ? min(1, max(0, value)) : 0, at: 0)
    }

    var body: some View {
        GeometryReader { geo in
            let width = min(5, geo.size.width / 48)
            HStack(spacing: 0) {
                ForEach(0..<25, id: \.self) { i in
                    let age = abs(i - 12)
                    let scale = 1 - CGFloat(age) / 14
                    let strength = reduceMotion ? CGFloat(0.65) : CGFloat(history[age])
                    let height = strength * scale * geo.size.height
                    Capsule()
                        .fill(Color(red: 0.32, green: 1.0, blue: 0.77))
                        .opacity(reduceMotion && Double(age + 1) > history[0] * 13 ? 0.25 : 1)
                        .frame(width: width, height: max(width, height))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(reduceMotion ? nil : .easeOut(duration: listening ? 0.1 : 0.05), value: history)
        }
        .onReceive(mic.levels) { value in if listening { sample(value) } }
        .onReceive(meter.$opening.dropFirst()) { value in if !listening { sample(value) } }
        .accessibilityHidden(true)
    }
}

struct LabTalkControl: View {
    let icon: String
    let title: String
    let size: CGFloat
    var hangup = false
    var showsTitle = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                face
                if showsTitle {
                    Text(title).font(.footnote.weight(.medium))
                        .foregroundStyle(.white).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .opacity(enabled ? 1 : 0.48)
    }

    private var face: some View {
        let ink = hangup ? Color(red: 1, green: 0.53, blue: 0.54) : Color(red: 0.4, green: 1, blue: 0.82)
        return Image(systemName: icon)
                .font(.system(size: size * 0.37, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: size, height: size)
                .background(hangup ? Color.red.opacity(opaque ? 0.25 : 0.39) : Color.mint.opacity(0.09), in: Circle())
                .background {
                    if !opaque {
                        LinearGradient(colors: [.white.opacity(0.23), .clear, ink.opacity(0.13)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                            .clipShape(Circle())
                    }
                }
                .labGlass(in: Circle())
                .overlay {
                    Circle().strokeBorder(LinearGradient(
                        colors: [.white.opacity(0.74), .white.opacity(0.08), ink.opacity(0.8)],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.15)
                }
                .contentShape(Circle())
    }
}
#endif
