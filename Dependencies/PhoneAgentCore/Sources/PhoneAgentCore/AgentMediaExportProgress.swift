import Foundation

// Fraction clamping and a compact percent label adapted from Cronica's
// WatchProgressRing (MIT), f1bc461547ba4b490a48431653a73143d25c0c11.
// The fraction here measures a running export, never a saved/video-checked result.
public struct AgentMediaExportProgress: Sendable, Equatable {
    public let fraction: Double
    public var percent: Int { min(99, Int((fraction * 100).rounded())) }

    public init?(_ measured: Double) {
        guard measured.isFinite else { return nil }
        fraction = min(0.99, max(0, measured))
    }
}
