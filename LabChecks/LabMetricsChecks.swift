import Foundation

@main struct LabMetricsChecks {
    @MainActor static func main() {
        var clock = 1.0, used = 60, left = 4000
        let stats = LabMetrics(read:{ .init(footprint:used,available:left) },time:{clock})
        let a = stats.begin(.xxs)
        used = 1600; left = 200
        stats.tick()
        stats.decoded(a,peakBytes:1800 * 1_048_576)
        stats.pressure()
        let b = stats.begin(.release)
        clock = 2.5; used = 65; left = 3500
        stats.end(b,.ok)
        precondition(stats.sampling)
        stats.end(a,.memory,firstToken:0.25)
        let r = stats.rows[0]
        precondition(!stats.sampling && r.code == .memory && r.engine == .xxs)
        precondition(r.beforeMiB == 60 && r.peakMiB == 1800 && r.afterMiB == 65 && r.lowestAvailableMiB == 200)
        precondition(r.samples == 5 && r.warnings == 1 && r.milliseconds == 1500 && r.firstTokenMS == 250)
        stats.end(a,.ok)
        precondition(stats.rows.count == 3)
        for _ in 0..<45 { stats.mark(.auto,.unavailable) }
        precondition(stats.rows.count == 30)
        let c = stats.begin(.clone)
        stats.clear()
        stats.end(c,.ok)
        precondition(stats.rows.isEmpty && !stats.sampling)
        let missing = LabMetrics(read:{ .init(footprint:nil,available:0) })
        let d = missing.begin(.hauhau9)
        missing.end(d,.cancelled,firstToken:.infinity)
        precondition(missing.rows[0].peakMiB == nil && missing.rows[0].firstTokenMS == nil && missing.rows[0].lowestAvailableMiB == 0)
        print("PASS RAM · sampled peak, warnings, simultaneous windows, timings, retention and invalidation")
    }
}
