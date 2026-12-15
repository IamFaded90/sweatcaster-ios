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
    // Positions are relative to the selected music excerpt, not the original file.
    // Only the montage requests these. Do not retain a waveform in chat history.
    var attacks: [Double]? = nil

    static func cutPoints(envelope: [Double], hop: Double) -> [Double] {
        guard (3...18_100).contains(envelope.count), (0.005...0.02).contains(hop),
              envelope.allSatisfy({ $0.isFinite && $0 >= 0 }), let maximum = envelope.max(), maximum > 0 else { return [] }
        let threshold = max(0.0001, maximum * 0.12)
        var points: [Double] = []
        for i in 1..<(envelope.count - 1) {
            let rise = envelope[i] - envelope[i - 1]
            let t = Double(i) * hop
            guard rise >= threshold, rise >= envelope[i + 1] - envelope[i],
                  t - (points.last ?? -1) >= 0.16 else { continue }
            points.append(t)
        }
        return points
    }

    /// Only trim the tail. No invented beat grid, time stretching or padding.
    static func cutDuration(start: Double, length: Double, musicEnd: Double, points: [Double]) -> Double? {
        guard start.isFinite, length.isFinite, musicEnd.isFinite, start >= 0, length >= 0.5,
              start + length <= musicEnd else { return nil }
        let limit = min(0.35, length * 0.15)
        for t in points.reversed() where t.isFinite && t <= start + length {
            let stop = (t * 30).rounded() / 30
            let adjusted = stop - start
            if adjusted > 0, (1.0 / 30...limit).contains(length - adjusted) { return adjusted }
            if t < start + length - limit - 0.02 { break }
        }
        return nil
    }
    // Keep an intentionally quiet recording. Do not mark an empty render or
    // a decoder that stopped prematurely as a finished song.
    func deliveryIssue(expectedSeconds: Double) -> String? {
        guard expectedSeconds.isFinite, expectedSeconds > 0, seconds.isFinite,
              seconds + max(0.10, expectedSeconds * 0.005) >= min(180, expectedSeconds) else {
            return "Lydsporet stoppede før den målte varighed."
        }
        guard rmsDBFS.isFinite, peakDBFS.isFinite, peakDBFS > -120, rmsDBFS > -120 else {
            return "Lydsporet indeholder ingen målbar lyd."
        }
        return nil
    }

    var levelNote: String {
        let level = String(format: "Peak %.1f dBFS", peakDBFS)
        if nearClipFraction >= 0.005 {
            return level + " · Flere lydprøver rammer maksimum. Lyt efter forvrængning."
        }
        return level
    }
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
