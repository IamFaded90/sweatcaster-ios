import Foundation

struct AssistantAudioMetrics: Codable, Equatable, Sendable {
    let seconds: Double
    let tempo: Double?
    let pulseConfidence: Double
    let rmsDBFS: Double
    let peakDBFS: Double
    let nearClipFraction: Double
    let energyByQuarter: [Double]
    let method: String
    var summary: String {
        let bpm = tempo.map { String(format: "%.0f BPM (estimat; halv/dobbelt takt kan passe)", $0) } ?? "Tempo ikke sikkert målbart"
        return String(format: "Målt %.1f sek.: %@. RMS %.1f dBFS, peak %.1f dBFS; %.2f %% samples tæt på maksimum. Pulsstyrke %.2f. Metode: %@. Lydniveau er ikke en genre- eller kvalitetsvurdering.",
                      seconds, bpm, rmsDBFS, peakDBFS, nearClipFraction * 100, pulseConfidence, method)
    }
    func compare(to source: Self) -> String {
        let tempoChange = tempo.flatMap { a in source.tempo.map { String(format: "Tempoændring cirka %+.1f BPM. ", a - $0) } } ?? "Tempo kunne ikke sammenlignes sikkert. "
        return tempoChange + String(format: "Niveauændring %+.1f dB; varighed %+.1f sek. ", rmsDBFS - source.rmsDBFS, seconds - source.seconds)
            + "Målingerne afgør ikke, om melodien eller teksten er bevaret."
    }
    /// 100 Hz RMS envelope; bounded to 180 seconds. No FFT/model loading on the UI thread.
    static func measure(envelope: [Double], hopSeconds: Double, peak: Double, clipped: Int, samples: Int) throws -> Self {
        guard envelope.count >= 2, envelope.count <= 18_100, hopSeconds.isFinite, (0.005...0.02).contains(hopSeconds),
              envelope.allSatisfy({ $0.isFinite && $0 >= 0 }), peak.isFinite, peak >= 0, samples > 0,
              clipped >= 0, clipped <= samples else { throw CocoaError(.fileReadCorruptFile) }
        let meanSquare = envelope.reduce(0) { $0 + $1 * $1 } / Double(envelope.count)
        var onset = [Double](repeating: 0, count: envelope.count)
        for index in 1..<envelope.count { onset[index] = max(0, envelope[index] - envelope[index-1]) }
        var best = 0.0, bestLag = 0, bestRaw = 0.0
        if Double(envelope.count) * hopSeconds >= 8, meanSquare > 1e-8 {
            let minLag = max(1, Int(0.25 / hopSeconds)), maxLag = min(envelope.count / 3, Int(1.5 / hopSeconds))
            if minLag <= maxLag {
                for lag in minLag...maxLag {
                    var cross = 0.0, a = 0.0, b = 0.0
                    for index in lag..<onset.count {
                        cross += onset[index] * onset[index-lag]
                        a += onset[index] * onset[index]; b += onset[index-lag] * onset[index-lag]
                    }
                    let correlation = cross / max(1e-12, sqrt(a * b))
                    let bpm = 60 / (Double(lag) * hopSeconds)
                    // A mild prior resolves exact pulse multiples; the receipt states that ambiguity.
                    let score = correlation * (0.9 + 0.1 * exp(-pow(log(bpm / 120), 2)))
                    if score > best { best = score; bestLag = lag; bestRaw = correlation }
                }
            }
        }
        let quarters = (0..<4).map { quarter -> Double in
            let start = envelope.count * quarter / 4, end = envelope.count * (quarter + 1) / 4
            let part = envelope[start..<end]
            return 20 * log10(max(1e-6, sqrt(part.reduce(0) { $0 + $1 * $1 } / Double(max(1, part.count)))))
        }
        return .init(seconds: Double(envelope.count) * hopSeconds, tempo: bestRaw >= 0.3 && bestLag > 0 ? 60 / (Double(bestLag) * hopSeconds) : nil,
                     pulseConfidence: min(1, bestRaw), rmsDBFS: 10 * log10(max(1e-12, meanSquare)), peakDBFS: 20 * log10(max(1e-6, peak)),
                     nearClipFraction: Double(clipped) / Double(samples), energyByQuarter: quarters, method: "iPhone RMS + pulsautokorrelation")
    }
}
