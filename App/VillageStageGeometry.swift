import Foundation

/// Shared by the everyday village and scripted scenes. Distances are measured in
/// the artwork's coordinate system so an actor keeps the same pace at a junction.
enum VillageStageGeometry {
    struct Sample: Equatable {
        let point: CGPoint
        let direction: Int
    }

    /// Advance only the drawing between simulator updates. A delayed tick cannot
    /// start another route, and a frozen scene never accrues time in the background.
    struct Walk {
        let route: String
        private let date: Date
        private let anchor: Double
        private let correction: Double
        private let duration: TimeInterval
        private let active: Bool

        init(previous: Walk?, route: String, progress: Double, date: Date,
             duration: TimeInterval, active: Bool) {
            self.route = route
            self.date = date
            self.duration = duration.isFinite && duration > 0 ? duration : 4
            self.active = active
            let observed = progress.isFinite ? min(1, max(0, progress)) : 0
            let previousPosition = previous?.route == route ? previous?.progress(at: date) : nil
            let rendered = previousPosition ?? observed
            if !active || previous?.active == false {
                // A pause does not change the simulator's most recent sample.
                anchor = max(rendered, observed)
                correction = 0
            } else {
                // Reconcile normal tick jitter without jumping back on every frame.
                anchor = observed
                correction = max(-0.15, min(0.15, rendered - observed))
            }
        }

        func progress(at time: Date) -> Double {
            guard active else { return anchor }
            let delta = max(0, min(1.25, time.timeIntervalSince(date)))
            let fade = max(0, 1 - delta / max(0.25, correction * duration))
            return min(1, max(0, anchor + delta / duration + correction * fade))
        }
    }

    static func direction(from: CGPoint, to: CGPoint) -> Int {
        let dx = Double(to.x - from.x), dy = Double(to.y - from.y)
        guard dx.isFinite, dy.isFinite, dx != 0 || dy != 0 else { return 0 }
        return (Int((atan2(-dx, dy) / (2 * .pi) * 16).rounded()) + 16) % 16
    }

    static func sample(route: [CGPoint], progress: Double, aspect: Double = 1) -> Sample {
        let points = route.filter { $0.x.isFinite && $0.y.isFinite }
        guard let first = points.first else { return Sample(point: .zero, direction: 0) }
        let ratio = aspect.isFinite && aspect > 0 ? aspect : 1
        let lengths = zip(points, points.dropFirst()).map { start, end in
            hypot(Double(end.x - start.x) * ratio, Double(end.y - start.y))
        }
        let total = lengths.reduce(0, +)
        guard total > 0 else { return Sample(point: first, direction: 0) }
        let fraction = progress.isFinite ? min(1, max(0, progress)) : 0
        var remaining = fraction * total
        for index in lengths.indices where lengths[index] > 0 {
            let length = lengths[index]
            if remaining <= length || index == lengths.count - 1 {
                let t = min(1, max(0, remaining / length))
                let start = points[index], end = points[index + 1]
                return Sample(point: CGPoint(x: start.x + (end.x - start.x) * t,
                                             y: start.y + (end.y - start.y) * t),
                              direction: direction(from: CGPoint(x: start.x * ratio, y: start.y),
                                                   to: CGPoint(x: end.x * ratio, y: end.y)))
            }
            remaining -= length
        }
        return Sample(point: points.last ?? first, direction: 0)
    }

    /// Sprite atlases share a foot anchor at 114/128 of their height.
    static func center(foot: CGPoint, size: CGFloat) -> CGPoint {
        CGPoint(x: foot.x, y: foot.y - size * (114.0 / 128.0 - 0.5))
    }
}
