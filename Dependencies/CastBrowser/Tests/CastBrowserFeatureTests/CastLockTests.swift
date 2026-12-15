import Foundation
import XCTest
@testable import CastBrowserFeature

final class CastLockTests: XCTestCase {
    func testDirectOnlyNeverFallsThroughToPCOrPhoneEvenWithSavedPairing() {
        let page = URL(string: "https://cinejoy.pk/watch/42")
        let embed = URL(string: "https://video.example/embed")
        for paired in [true, false] {
            for source in [page, embed, nil] {
                XCTAssertEqual(CastMediaRoute.order(page: source, browserPage: page, hasPC: paired, delivery: .direct), [.direct])
                XCTAssertEqual(CastMediaRoute.order(page: source, browserPage: page, hasPC: paired, delivery: .phone), [.phone])
            }
        }
        XCTAssertEqual(CastMediaRoute.order(page: embed, browserPage: page, hasPC: true), [.pc, .direct, .phone])
        XCTAssertEqual(CastMediaRoute.order(page: embed, browserPage: page, hasPC: false), [.direct, .phone])
    }

    func testBackgroundReceiptUsesOnlyFreshTransferredBytes() throws {
        let source = try XCTUnwrap(URL(string: "https://example.test/clip.mp4"))
        let start = ContinuousClock.now
        var meter = CastTransferMeter(source: source)
        let chunk = CastTransferMeter.Event.delivered(source, bytes: 0..<20, total: 100)
        XCTAssertNil(meter.finishBackground())
        meter.beginBackground(at: start)
        meter.beginBackground(at: start.advanced(by: .seconds(1)))
        XCTAssertTrue(meter.receive(chunk, at: start.advanced(by: .seconds(302))))
        XCTAssertFalse(meter.receive(chunk, at: start.advanced(by: .seconds(310))))
        XCTAssertTrue(try XCTUnwrap(meter.finishBackground()).contains("5 min. 2 sek."))
        XCTAssertNil(meter.finishBackground())
        meter.beginBackground(at: start.advanced(by: .seconds(400)))
        XCTAssertFalse(meter.receive(chunk, at: start.advanced(by: .seconds(405))))
        XCTAssertTrue(try XCTUnwrap(meter.finishBackground()).hasPrefix("Ingen nye videodata"))
    }

    func testProgressReflectsEvidenceAndWaitsForFinalCommit() {
        var measure = WorkProgress()
        for bad in [Double.nan, .infinity, -1, 0, 2] { XCTAssertFalse(measure.advance(bad)) }
        XCTAssertTrue(measure.advance(0.5))
        XCTAssertEqual(measure.completed, 5_000)
        XCTAssertFalse(measure.advance(0.5))
        XCTAssertFalse(measure.advance(0.1))
        XCTAssertTrue(measure.advance(1))
        XCTAssertEqual(measure.completed, WorkProgress.scale - 1)
    }

    #if os(Linux)
    @MainActor func testUnavailableSystemCannotShowActiveState() async {
        var states: [FadedBackgroundWork.State] = []
        let id = UUID()
        FadedBackgroundWork.register()
        FadedBackgroundWork.start(.film, id: id) { states.append($0) }
        XCTAssertFalse(FadedBackgroundWork.isRunning(.film, id: id))
        FadedBackgroundWork.finish(.film, id: id, success: true)
        XCTAssertEqual(states, [.unavailable])
    }
    #endif

    func testFinitePlaylistCountsOnlyDeliveredSegmentsAndIgnoresDuplicateOrKey() throws {
        let base = try XCTUnwrap(URL(string: "https://film.example/film.m3u8"))
        let live = "#EXTM3U\r\n#EXT-X-KEY:METHOD=AES-128,URI=\"key\"\r\n#EXTINF:4.0,\r\na.ts\r\n#EXTINF:6.0,\r\nb.ts\r\n"
        XCTAssertTrue(CastTransferMeter.windows(live, base: base).isEmpty)
        let map = CastTransferMeter.windows(live + "#EXT-X-ENDLIST\r\n", base: base)
        XCTAssertEqual(map.count, 2)
        var meter = CastTransferMeter(source: base)
        meter.receive(.playlist(map))
        let a = try XCTUnwrap(URL(string: "https://film.example/a.ts"))
        XCTAssertFalse(meter.receive(.delivered(base, bytes: nil, total: nil)))
        XCTAssertFalse(meter.hasTransfer)
        XCTAssertTrue(meter.receive(.delivered(a, bytes: 0..<50, total: 100)))
        XCTAssertEqual(meter.fraction, 0.2, accuracy: 0.0001)
        XCTAssertTrue(meter.receive(.delivered(a, bytes: nil, total: nil)))
        XCTAssertFalse(meter.receive(.delivered(a, bytes: nil, total: nil)))
        XCTAssertEqual(meter.fraction, 0.4, accuracy: 0.0001)
    }

    func testMP4TailAndOverlappingRequestsNeverPretendTheWholeFilmArrived() throws {
        let url = try XCTUnwrap(URL(string: "https://film.example/test.mp4"))
        var meter = CastTransferMeter(source: url)
        XCTAssertEqual(CastTransferMeter.fileRange(status: 206, range: "bytes 900-999/1000", length: 100)?.offset, 900)
        XCTAssertNil(CastTransferMeter.fileRange(status: 206, range: "bytes 0-900/1000", length: 900))
        XCTAssertNil(CastTransferMeter.fileRange(status: 416, range: "bytes */1000", length: 100))
        meter.receive(.delivered(url, bytes: 900..<1000, total: 1000))
        meter.receive(.delivered(url, bytes: 800..<950, total: 1000))
        XCTAssertEqual(meter.fraction, 0.2, accuracy: 0.0001)
        meter.receive(.delivered(url, bytes: 0..<850, total: 1000))
        XCTAssertEqual(meter.fraction, 1)
    }

    func testNetworkLossHasBoundedStatusProbes() {
        XCTAssertEqual((0..<20).compactMap { CastReceiverCheck.nextProbe(misses: $0) },
                       [.seconds(2), .seconds(5), .seconds(12)])
    }

    func testFilmTitleHiddenUnlessRequestedAndNoStreamCredentials() {
        XCTAssertNil(CastActivityLabel.title("Filmen", visible: false))
        XCTAssertNil(CastActivityLabel.title("https://cdn.example/v?key=private", visible: true))
        XCTAssertNil(CastActivityLabel.title("Signed token=private", visible: true))
        XCTAssertEqual(CastActivityLabel.title("  En    film ", visible: true), "En film")
    }

    func testLockControlCannotAffectStaleOrReplacedMedia() {
        let id = UUID().uuidString
        let date = Date(timeIntervalSince1970: 420)
        XCTAssertTrue(CastControlGuard.permits(requested: id, actual: id, observedAt: date, now: date.addingTimeInterval(10)))
        XCTAssertFalse(CastControlGuard.permits(requested: id, actual: UUID().uuidString, observedAt: date, now: date))
        XCTAssertFalse(CastControlGuard.permits(requested: id, actual: nil, observedAt: date, now: date))
        XCTAssertFalse(CastControlGuard.permits(requested: id, actual: id, observedAt: date, now: date.addingTimeInterval(45)))
        XCTAssertFalse(CastControlGuard.permits(requested: "", actual: "", observedAt: date, now: date))
    }

    func testExpiredCastCannotStartAfterUnlock() {
        let selected = Date(timeIntervalSince1970: 12345)
        XCTAssertFalse(CastReceiverCheck.pendingExpired(since: selected, now: selected.addingTimeInterval(119)))
        XCTAssertTrue(CastReceiverCheck.pendingExpired(since: selected, now: selected.addingTimeInterval(120)))
        XCTAssertTrue(CastReceiverCheck.pendingExpired(since: selected, now: selected.addingTimeInterval(3600)))
        XCTAssertTrue(CastReceiverCheck.pendingExpired(since: nil, now: selected))
        XCTAssertTrue(CastReceiverCheck.pendingExpired(since: selected, now: selected.addingTimeInterval(-1)))
    }

    func testLateSenderFailureCannotReloadActiveOrBufferingFilm() {
        let id = UUID()
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: id, state: .active, verified: true, timedOut: true), .keep)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: id, state: .buffering, verified: true), .keep)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: id, state: .buffering, verified: true, timedOut: true), .checkAgain)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: id, state: .unknown, verified: true), .checkAgain)
    }

    func testOnlyVerifiedFailureOfSameFilmCanRecover() {
        let id = UUID()
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: id, state: .error, verified: false), .checkAgain)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: nil, state: .error, verified: true), .checkAgain)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: UUID(), state: .error, verified: true), .release)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: id, state: .error, verified: true), .mayRecover)
    }

    func testStoppedFinishedOrChangedFilmDoesNotResumeByItself() {
        let id = UUID()
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: id, state: .finished, verified: true), .release)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: UUID(), state: .active, verified: true), .release)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: nil, state: .active, verified: true), .release)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: nil, state: .stopped, verified: true), .stopped)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: id, state: .stopped, verified: true), .stopped)
        XCTAssertEqual(CastReceiverCheck.result(expected: id, reported: id, state: .stopped, verified: false), .checkAgain)
    }

    @MainActor func testDenialAndExpiryNeverRenewOrLeakATask() async {
        let denied = CastBackgroundMode { _ in nil }
        denied.start { XCTFail("No background time was granted") }
        var ends = 0
        var expirations = [@MainActor () -> Void]()
        let lease = CastBackgroundMode { expire in
            expirations.append(expire)
            return { ends += 1 }
        }
        lease.start { XCTFail("Expired before start") }
        lease.start { XCTFail("Duplicate task") }
        XCTAssertEqual(expirations.count, 1)
        expirations.first?()
        lease.stop()
        XCTAssertEqual(ends, 1)
        lease.start { XCTFail("Stopped before start") }
        expirations.first?()
        XCTAssertEqual(ends, 1, "Late expiration must not end the next task")
        lease.stop()
        await Task.yield()
        XCTAssertEqual(ends, 2)
        XCTAssertEqual(expirations.count, 2)
    }

    @MainActor func testExpiryCancelsRunningCheckpointWithoutStartingAnother() async {
        let began = expectation(description: "Began checkpoint")
        let cancelled = expectation(description: "Cancelled checkpoint")
        var expire: (@MainActor () -> Void)?
        var ends = 0
        let lease = CastBackgroundMode { end in
            expire = end
            return { ends += 1 }
        }
        lease.start {
            began.fulfill()
            do {
                try await Task.sleep(nanoseconds: 20_000_000_000)
                XCTFail("Expired checkpoint kept running")
            } catch { cancelled.fulfill() }
        }
        await fulfillment(of: [began], timeout: 2)
        expire?()
        expire?()
        await fulfillment(of: [cancelled], timeout: 2)
        XCTAssertEqual(ends, 1)
    }

    @MainActor func testSuccessfulCheckpointEndsOnce() async {
        let finished = expectation(description: "Background time returned")
        var saves = 0
        var ends = 0
        let lease = CastBackgroundMode { _ in
            return { ends += 1; finished.fulfill() }
        }
        lease.start { saves += 1 }
        await fulfillment(of: [finished], timeout: 2)
        lease.stop()
        XCTAssertEqual(saves, 1)
        XCTAssertEqual(ends, 1)
    }
}
