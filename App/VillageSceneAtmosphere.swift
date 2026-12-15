import SwiftUI

/// Only rendering adapts. Position, needs, speech and task clocks are unchanged.
enum VillageRenderBudget {
    case full, economical, hot, critical

    static func select(lowPower: Bool, serious: Bool, critical: Bool) -> Self {
        if critical { return .critical }
        if serious { return .hot }
        return lowPower ? .economical : .full
    }

    var mapFPS: Double {
        switch self { case .full: 30; case .economical: 15; case .hot: 12; case .critical: 8 }
    }
    var effectsFPS: Double {
        switch self { case .full: 20; case .economical: 10; case .hot: 6; case .critical: 0 }
    }
}

extension VillageRenderBudget {
    static var current: Self {
        let process = ProcessInfo.processInfo
        let thermal = process.thermalState
        return select(lowPower: process.isLowPowerModeEnabled,
                      serious: thermal == .serious, critical: thermal == .critical)
    }
}

/// One bounded drawing loop per visible scene; no video, network or generated frames.
struct VillageSceneAtmosphere: View {
    var outdoors = false
    var night = false
    var rain = false
    var enabled = true
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false

    @State private var budget = VillageRenderBudget.current
    @State private var visible = false

    var body: some View {
        let moving = visible && enabled && !reduceMotion && !calmMotion && phase == .active && budget.effectsFPS > 0
        TimelineView(.animation(minimumInterval: 1.0 / max(1, budget.effectsFPS),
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
        .onAppear { visible = true; budget = .current }
        .onDisappear { visible = false }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in budget = .current }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in budget = .current }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
