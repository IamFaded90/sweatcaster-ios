import SwiftUI

/// A bounded-resolution Inferno shader shared by Film and the host's blue wallpaper.
struct InfernoBlueSmoke: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("spaces.motion") private var motion = false
    @AppStorage("qol.reduceMotion") private var calm = false
    @State private var visible = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var hot = ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical
    @State private var epoch = Date()

    private var animating: Bool { motion && visible && phase == .active && !reduceMotion && !reduceTransparency && !calm && !lowPower && !hot }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !animating)) { context in
            GeometryReader { geometry in
                let width = min(240, max(1, geometry.size.width))
                let scale = max(1, geometry.size.width / width)
                let height = max(1, geometry.size.height / scale)
                Color.white
                    .frame(width: width, height: height)
                    .colorEffect(ShaderLibrary.bundle(.module).fadedBlueSmoke(
                        .float2(Float(width), Float(height)),
                        .float(animating ? Float(context.date.timeIntervalSince(epoch)) : 0),
                        .float(scheme == .light ? 1 : 0)))
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            }
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
        .onAppear { visible = true }.onDisappear { visible = false }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            hot = ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical
        }
    }
}
