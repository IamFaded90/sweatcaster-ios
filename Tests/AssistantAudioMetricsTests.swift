import XCTest
@testable import SweatCaster

final class AssistantAudioMetricsTests: XCTestCase {
    func testMeasuredPulseAndGainAreIndependent() throws {
        let clicks = (0..<1600).map { $0 % 50 < 3 ? 0.8 : 0.0 }
        let report = try AssistantAudioMetrics.measure(envelope: clicks, hopSeconds: 0.01, peak: 0.8, clipped: 0, samples: 1600)
        XCTAssertEqual(report.tempo ?? 0, 120, accuracy: 2)
        let quieter = try AssistantAudioMetrics.measure(envelope: clicks.map { $0 * 0.5 }, hopSeconds: 0.01, peak: 0.4, clipped: 0, samples: 1600)
        XCTAssertEqual(quieter.tempo, report.tempo)
        XCTAssertEqual(quieter.rmsDBFS - report.rmsDBFS, -6.0206, accuracy: 0.01)
        XCTAssertEqual(report.energyByQuarter.count, 4)
    }
    func testSilenceAndSteadyToneHaveNoInventedTempo() throws {
        for value in [0.0, 0.5] {
            let result = try AssistantAudioMetrics.measure(envelope: Array(repeating: value, count: 1200), hopSeconds: 0.01, peak: value, clipped: 0, samples: 1200)
            XCTAssertNil(result.tempo); XCTAssertTrue(result.rmsDBFS.isFinite)
        }
        XCTAssertThrowsError(try AssistantAudioMetrics.measure(envelope: [.nan, 0], hopSeconds: 0.01, peak: 0, clipped: 0, samples: 2))
    }
}
