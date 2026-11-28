import SwiftUI

/// Animate FadedAI's own artwork; preserve each resident's outfit and silhouette.
@MainActor struct VillagePresenceFigure: View {
    let image: UIImage
    var state: VillagePresence = .idle
    var animate = true
    var mouth = 0.0
    var character: String? = nil
    var greetOnAppear = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var visible = false
    @State private var startedAt = Date()
    @State private var greetingAvailable = false

    private var moving: Bool { animate && visible && phase == .active && !reduceMotion && !calm && !lowPower }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 16, paused: !moving)) { context in
            let elapsed = moving ? max(0, context.date.timeIntervalSince(startedAt)) : 0
            let rendered = character.flatMap {
                if !moving { return VillageSynfigFrames.poster(character: $0) }
                return VillageSynfigFrames.frame(character: $0, state: state,
                                          elapsed: elapsed, greet: moving && greetingAvailable)
            }
            let pose = VillagePresenceMotion.sample(state, time: context.date.timeIntervalSinceReferenceDate,
                                                    mouth: mouth, moving: moving && rendered == nil)
            GeometryReader { geometry in
                Image(uiImage: rendered ?? image).resizable().interpolation(.high).scaledToFit()
                    .scaleEffect(x: 1, y: pose.scaleY, anchor: UnitPoint(x: 0.5, y: 114.0 / 128))
                    .rotationEffect(.degrees(pose.rotation), anchor: UnitPoint(x: 0.5, y: 114.0 / 128))
                    .offset(y: geometry.size.height * pose.lift)
                    .animation(moving ? .easeInOut(duration: 0.24) : nil, value: state)
            }
        }
        .onAppear { startedAt = Date(); greetingAvailable = greetOnAppear && state == .idle; visible = true }
        .onDisappear { visible = false; greetingAvailable = false }
        .onChange(of: state) { startedAt = Date(); greetingAvailable = false }
        .onChange(of: moving) { startedAt = Date(); if !moving { greetingAvailable = false } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            VillageSynfigFrames.clearImages()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
