import SwiftUI
import UIKit

private struct WallpaperPauseKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var wallpaperPaused: Bool {
        get { self[WallpaperPauseKey.self] }
        set { self[WallpaperPauseKey.self] = newValue }
    }
}

public extension View {
    /// A child cannot restart a hidden parent's wallpaper.
    func fadedWallpaperPaused(_ paused: Bool) -> some View {
        transformEnvironment(\.wallpaperPaused) { $0 = $0 || paused }
    }
}

/// UIKit full-screen players can cover a SwiftUI host without changing scenePhase.
private struct WallpaperVisibility: UIViewControllerRepresentable {
    @Binding var presented: Bool

    final class Observer: UIViewController {
        var report: ((Bool) -> Void)?
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            report?(true)
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            report?(false)
        }
    }

    func makeUIViewController(context: Context) -> Observer {
        let observer = Observer()
        observer.view.backgroundColor = .clear
        observer.view.isUserInteractionEnabled = false
        observer.report = { presented = $0 }
        return observer
    }

    func updateUIViewController(_ controller: Observer, context: Context) {
        controller.report = { presented = $0 }
    }
}

/// A bounded-resolution Inferno shader shared by Film and the host's blue wallpaper.
struct BlueSmokeMotionReader<Content: View>: View {
    let content: (BlueSmokeMotion) -> Content
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("spaces.motion") private var motion = true
    @AppStorage("qol.reduceMotion") private var calm = false
    @Environment(\.wallpaperPaused) private var paused
    @State private var presented = false
    @State private var visible = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var hot = ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical
    private var playback: BlueSmokeMotion {
        BlueSmokeMotion(enabled: motion, visible: visible && presented && !paused, active: phase == .active,
                        reduceMotion: reduceMotion, reduceTransparency: reduceTransparency,
                        lowPower: lowPower, hot: hot, calm: calm)
    }
    var body: some View {
        content(playback)
        .background { WallpaperVisibility(presented: $presented).allowsHitTesting(false).accessibilityHidden(true) }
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

struct BlueSmokeFrames: View {
    let playback: BlueSmokeMotion
    var ink = false
    @Environment(\.colorScheme) private var scheme
    @State private var clock = BlueSmokeClock()

    var body: some View {
        Group {
            if playback.isAnimating {
                TimelineView(.animation(minimumInterval: playback.interval)) { context in
                    frameAt(clock.time(at: context.date))
                }
            } else {
                frameAt(clock.elapsed)
            }
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
        .onChange(of: playback, initial: true) { _, state in clock.update(state, at: Date()) }
    }

    private func frameAt(_ time: Double) -> some View {
        GeometryReader { geometry in
            let width = min(ink ? 172 : 240, max(1, geometry.size.width))
            let scale = max(1, geometry.size.width / width)
            let height = max(1, geometry.size.height / scale)
            Color.white
                .frame(width: width, height: height)
                // ShipSwift, SignerLabs (MIT). See Licenses/ShipSwift.txt.
                .colorEffect(ink ? ShaderLibrary.bundle(.module).swInkSmoke(
                    .boundingRect, .float(Float(time)),
                    .float(1), .float(1.8), .float(4), .float(1),
                    .color(Color(red: 0.051, green: 0, blue: 0.102)),
                    .color(Color(red: 0.102, green: 0.2, blue: 0.502)),
                    .color(Color(red: 0.4, green: 0.102, blue: 0.302)),
                    .color(Color(red: 0, green: 0.302, blue: 0.4)),
                    .color(Color(red: 0.302, green: 0.2, blue: 0.4)))
                    : ShaderLibrary.bundle(.module).fadedBlueSmoke(
                    .float2(Float(width), Float(height)),
                    .float(Float(time)),
                    .float(scheme == .light ? 1 : 0)))
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
    }
}
