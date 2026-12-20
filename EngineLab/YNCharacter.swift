import SwiftUI
import UIKit

/// Local sprite player. Each task belongs to one visible view and is cancelled
/// by SwiftUI on disappearance, owner change, motion preference or scene change.
struct YoungYNView: View {
    let mood: LabHumanMood
    let portrait: Bool
    var animate = true
    var mouthOpen: Double?
    var motion = 0.7
    var variant = "youngYN"
    var wake = false
    var preview: YNPose?

    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @AppStorage("Lab.characterLibrary.revision") private var revision = 0
    @State private var conserving = Self.limited
    @State private var memoryPressure = false
    @State private var frame: CGImage?
    @State private var visibleVariant = ""

    private static var limited: Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled || info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    var body: some View {
        GeometryReader { proxy in
            let active = phase == .active && proxy.size.width > 0 && proxy.size.height > 0
            let request = YNPlayback(
                pose: preview ?? .forBot(mood, portrait: portrait, wake: wake),
                variant: variant, portrait: portrait,
                moving: animate && active && !reduced && !conserving && !memoryPressure,
                motion: motion, metered: false, thumbnail: min(proxy.size.width, proxy.size.height) < 100,
                revision: variant.hasPrefix("pack:") ? revision : 0
            )
            ZStack {
                if active, visibleVariant == variant, let frame {
                    Image(decorative: frame, scale: 1)
                        .resizable().interpolation(.high).scaledToFit()
                        .saturation(request.bundleName == "standard" ? 0 : 1)
                        .contrast(request.bundleName == "standard" ? 1.28 : 1)
                        .colorMultiply(request.bundleName == "standard" ? Color(white: 0.24) : .white)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .id(active)
            .task(id: request) {
                guard active else {
                    frame = nil
                    return
                }
                await play(request)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            conserving = Self.limited
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            conserving = Self.limited
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            memoryPressure = true
        }
        .onChange(of: phase) { _, value in
            if value == .active { memoryPressure = false; conserving = Self.limited }
            else { frame = nil }
        }
        .onDisappear { frame = nil }
        .accessibilityHidden(true)
    }

    private func play(_ request: YNPlayback) async {
        let library = YNLibrary.shared
        let track = await library.track(request)
        guard !Task.isCancelled else { return }
        let animated = request.mayAnimate && track.sheets > 0
        let pixels = request.thumbnail ? 216 : 800

        if !animated || visibleVariant != request.variant || frame == nil {
            let poster = await library.decode(track.file(nil), side: pixels)
            guard !Task.isCancelled else { return }
            visibleVariant = request.variant
            frame = poster.map { cropped($0, request: request, track: track) }
        }
        guard animated else { return }
        let interval = Duration.milliseconds(Int(1000 / request.framesPerSecond))
        let clock = ContinuousClock()
        var deadline = clock.now
        // The second half of the two supplied waking loops raises the arms
        // again. End at their resting position before handing back to idle.
        let count = track.pose == .waking && !track.imported && request.bundleName != "standard" ? 5 : track.sheets
        repeat {
            for index in 0..<count {
                guard let sheet = await library.decode(track.file(index), side: min(pixels, 480) * 3),
                      !Task.isCancelled else { return }
                let size = sheet.width / 3
                for cell in 0..<6 {
                    guard !Task.isCancelled, let cellImage = sheet.cropping(to: CGRect(
                        x: (cell % 3) * size, y: (cell / 3) * size, width: size, height: size
                    )) else { return }
                    frame = cropped(cellImage, request: request, track: track)
                    deadline = max(deadline + interval, clock.now)
                    do { try await clock.sleep(until: deadline) }
                    catch { return }
                }
            }
        } while track.pose.repeats && !Task.isCancelled
        // End a one-shot celebration on its final frame. A wake-up settles
        // naturally into the bot's resting pose rather than stretching forever.
        if (track.pose == .waking || track.pose == .waiting) && !Task.isCancelled {
            let rest = YNPlayback(pose: request.portrait || track.pose == .waiting ? .idle : .full, variant: request.variant,
                              portrait: request.portrait, moving: request.moving, motion: request.motion,
                              metered: false, thumbnail: request.thumbnail, revision: request.revision)
            await play(rest)
        }
    }

    private func cropped(_ image: CGImage, request: YNPlayback, track: YNLibrary.Track) -> CGImage {
        guard !track.imported else { return image }
        let size = CGFloat(image.width)
        if track.pose == .idle && request.bundleName == "youngYN" && request.portrait {
            return image.cropping(to: CGRect(x: 0.11 * size, y: 0, width: 0.78 * size, height: 0.78 * size)) ?? image
        }
        if !request.portrait && request.bundleName == "youngYN" {
            // Show the whole original figure in a tall studio panel without
            // reserving the empty columns around the sprite.
            if track.pose == .full {
                return image.cropping(to: CGRect(x: size * 0.28, y: 0, width: size * 0.44, height: size)) ?? image
            }
            if track.pose == .making {
                return image.cropping(to: CGRect(x: size * 0.12, y: 0, width: size * 0.76, height: size)) ?? image
            }
        }
        return image
    }
}
