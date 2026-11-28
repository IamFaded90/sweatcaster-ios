import Foundation

enum VillagePresence: Equatable { case idle, listening, thinking, speaking, resting }

struct VillagePresenceMotion: Equatable {
    var scaleY = 1.0
    var rotation = 0.0
    var lift = 0.0

    static func sample(_ state: VillagePresence, time: Double, mouth: Double = 0,
                       moving: Bool = true) -> Self {
        guard moving, time.isFinite else { return Self() }
        let t = time.truncatingRemainder(dividingBy: 120)
        let voice = mouth.isFinite ? min(1, max(0, mouth)) : 0
        switch state {
        case .idle:
            return Self(scaleY: 1 + sin(t * .pi * 2 / 3) * 0.007)
        case .listening:
            return Self(scaleY: 1.012 + sin(t * .pi) * 0.004,
                        rotation: -2.3 + sin(t * .pi) * 0.5)
        case .thinking:
            return Self(scaleY: 1 + sin(t * .pi * 2 / 3) * 0.004,
                        rotation: sin(t * .pi * 2 / 5) * 1.6)
        case .speaking:
            return Self(scaleY: 1 + sin(t * .pi * 5) * (0.004 + voice * 0.009),
                        rotation: sin(t * .pi * 2.5) * (0.5 + voice), lift: -voice * 0.006)
        case .resting:
            return Self(scaleY: 0.97 + sin(t * .pi * 2 / 4) * 0.006, rotation: -1)
        }
    }
}
