import Foundation

/// Waveform-similarity overlap-add at 44.1 kHz. Both channels use the same
/// splice. Compare their waveforms separately so opposite-phase stereo is
/// not treated as silence.
struct StereoTempo {
    static let hop = 1_024
    static let radius = 512
    private var tailLeft = [Float]()
    private var tailRight = [Float]()

    mutating func render(left: [Float], right: [Float], preferred: Int, lastStart: Int, count: Int) -> ([Float], [Float]) {
        let overlap = min(count, tailLeft.count)
        var best = preferred
        if overlap >= 32 && lastStart > 0 {
            func score(_ start: Int) -> Float {
                var dot: Float = 0, power: Float = 0
                for i in stride(from: 0, to: overlap, by: 8) {
                    let l = left[start + i], r = right[start + i]
                    dot += l * tailLeft[i] + r * tailRight[i]
                    power += l * l + r * r
                }
                // The old tail's energy is constant across all candidates.
                return dot / max(1e-12, power.squareRoot())
            }
            var bestScore = score(best)
            func consider(_ start: Int) {
                let value = score(start)
                if value > bestScore || (value == bestScore && abs(start - preferred) < abs(best - preferred)) {
                    best = start
                    bestScore = value
                }
            }
            for start in stride(from: 0, through: lastStart, by: 8) { consider(start) }
            let coarse = best
            for start in max(0, coarse - 7)...min(lastStart, coarse + 7) { consider(start) }
        }
        var outputLeft = Array(left[best..<best + count])
        var outputRight = Array(right[best..<best + count])
        for i in 0..<overlap {
            let weight = Float(i + 1) / Float(overlap)
            outputLeft[i] = tailLeft[i] + weight * (outputLeft[i] - tailLeft[i])
            outputRight[i] = tailRight[i] + weight * (outputRight[i] - tailRight[i])
        }
        let next = best + count
        let tailEnd = min(next + Self.hop, left.count)
        tailLeft = Array(left[next..<tailEnd])
        tailRight = Array(right[next..<tailEnd])
        return (outputLeft, outputRight)
    }
}
