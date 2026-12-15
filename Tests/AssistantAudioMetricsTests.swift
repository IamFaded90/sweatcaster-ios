import XCTest
@testable import SweatCaster

final class AssistantAudioMetricsTests: XCTestCase {
    func testMontageUsesRealAttacksCloseToCutsAndNeverTrimsSilenceOrShortScenes() throws {
        let envelope = (0..<500).map { $0 % 50 < 3 ? 0.8 : 0.0 }
        let points = AssistantAudioMetrics.cutPoints(envelope: envelope, hop: 0.01)
        XCTAssertEqual(points.count, 9)
        let clip = try XCTUnwrap(AssistantAudioMetrics.cutDuration(start: 2, length: 1.68, musicEnd: 5, points: points))
        XCTAssertEqual(clip, 1.5, accuracy: 0.001)
        XCTAssertNil(AssistantAudioMetrics.cutDuration(start: 2, length: 1.9, musicEnd: 5, points: points))
        XCTAssertNil(AssistantAudioMetrics.cutDuration(start: 2, length: 1.68, musicEnd: 3, points: points))
        XCTAssertNil(AssistantAudioMetrics.cutDuration(start: 2, length: 0.2, musicEnd: 4, points: points))
        XCTAssertTrue(AssistantAudioMetrics.cutPoints(envelope: [Double](repeating: 0.2, count: 500), hop: 0.01).isEmpty)
    }
    func testReadbackRejectsSilentAndIncompleteFilesWithoutRejectingQuietSections() throws {
        let silent = try AssistantAudioMetrics.measure(envelope: Array(repeating: 0, count: 300),
            hopSeconds: 0.01, peak: 0, clipped: 0, samples: 300)
        XCTAssertNotNil(silent.deliveryIssue(expectedSeconds: 3))
        let quiet = try AssistantAudioMetrics.measure(envelope: [Double](repeating: 0, count: 295) + [Double](repeating: 0.0002, count: 5),
            hopSeconds: 0.01, peak: 0.0004, clipped: 0, samples: 300)
        XCTAssertNil(quiet.deliveryIssue(expectedSeconds: 3))
        XCTAssertNotNil(quiet.deliveryIssue(expectedSeconds: 23))
        let hot = try AssistantAudioMetrics.measure(envelope: [Double](repeating: 0.7, count: 300),
            hopSeconds: 0.01, peak: 1, clipped: 3, samples: 300)
        XCTAssertNil(hot.deliveryIssue(expectedSeconds: 3))
        XCTAssertTrue(hot.levelNote.contains("maksimum"))
    }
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
