import SwiftUI

/// One bounded drawing loop per visible scene; no video, network or generated frames.
struct VillageSceneAtmosphere: View {
    var outdoors = false
    var night = false
    var rain = false
    var enabled = true
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false

    var body: some View {
        let moving = enabled && !reduceMotion && !calmMotion && phase == .active
        TimelineView(.animation(minimumInterval: ProcessInfo.processInfo.isLowPowerModeEnabled ? 1.0 / 10 : 1.0 / 20,
                                paused: !moving)) { tick in
            Canvas { context, size in
                guard moving, size.width > 0, size.height > 0 else { return }
                let time = tick.date.timeIntervalSinceReferenceDate
                let area = outdoors ? VillageMapLayout.imageRect(in: size) : CGRect(origin: .zero, size: size)
                context.clip(to: Path(area))
                if outdoors && rain {
                    for index in 0..<42 {
                        let seed = Double(index)
                        let x = area.minX + area.width * CGFloat((seed * 0.6180339 + time * 0.025).truncatingRemainder(dividingBy: 1))
                        let y = area.minY + area.height * CGFloat((seed * 0.381966 + time * 0.43).truncatingRemainder(dividingBy: 1))
                        var drop = Path()
                        drop.move(to: CGPoint(x: x, y: y))
                        drop.addLine(to: CGPoint(x: x - 3, y: y + 9))
                        context.stroke(drop, with: .color(.white.opacity(0.18)), lineWidth: 0.7)
                    }
                } else {
                    // Small drifting motes add depth without obscuring people or clues.
                    for index in 0..<(outdoors ? 9 : 5) {
                        let seed = Double(index)
                        let x = area.minX + area.width * CGFloat((seed * 0.6180339 + time * 0.008).truncatingRemainder(dividingBy: 1))
                        let y = area.minY + area.height * CGFloat(0.35 + 0.5 * (0.5 + 0.5 * sin(time * 0.17 + seed * 2.4)))
                        let opacity = 0.07 + 0.11 * (0.5 + 0.5 * sin(time + seed))
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2, height: 2)),
                                     with: .color((night ? Color.orange : .white).opacity(opacity)))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
