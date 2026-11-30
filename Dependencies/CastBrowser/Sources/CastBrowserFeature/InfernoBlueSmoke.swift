import SwiftUI

/// A bounded-resolution Inferno shader shared by Film and the host's blue wallpaper.
struct BlueSmokeMotionReader<Content: View>: View {
    let content: (BlueSmokeMotion) -> Content
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("spaces.motion") private var motion = false
    @AppStorage("qol.reduceMotion") private var calm = false
    @State private var visible = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var hot = ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical
    private var playback: BlueSmokeMotion {
        BlueSmokeMotion(enabled: motion, visible: visible, active: phase == .active,
                        reduceMotion: reduceMotion, reduceTransparency: reduceTransparency,
                        lowPower: lowPower, hot: hot, calm: calm)
    }
    var body: some View {
        content(playback)
        .onAppear {
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            hot = ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical
            visible = true
        }.onDisappear { visible = false }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            hot = ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical
        }
    }
}

public struct BlueGlassMotionStatus: View {
    public init() { }
    public var body: some View {
        BlueSmokeMotionReader { state in
            Text(state.description).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct InfernoBlueSmoke: View {
    var body: some View {
        BlueSmokeMotionReader { state in BlueSmokeFrames(playback: state) }
    }
}

private struct BlueSmokeFrames: View {
    let playback: BlueSmokeMotion
    @Environment(\.colorScheme) private var scheme
    @State private var clock = BlueSmokeClock()

    var body: some View {
        TimelineView(.animation(minimumInterval: playback.interval, paused: !playback.isAnimating)) { context in
            GeometryReader { geometry in
                let width = min(240, max(1, geometry.size.width))
                let scale = max(1, geometry.size.width / width)
                let height = max(1, geometry.size.height / scale)
                Color.white
                    .frame(width: width, height: height)
                    .colorEffect(ShaderLibrary.bundle(.module).fadedBlueSmoke(
                        .float2(Float(width), Float(height)),
                        .float(Float(clock.time(at: context.date))),
                        .float(scheme == .light ? 1 : 0)))
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            }
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
        .onChange(of: playback, initial: true) { _, state in clock.update(state, at: Date()) }
    }
}
