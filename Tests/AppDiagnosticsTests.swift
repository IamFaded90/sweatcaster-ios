import Foundation
import XCTest
@testable import SweatCaster

final class AppDiagnosticsTests: XCTestCase {
    @MainActor func testVideoPhasePeakSurvivesExportAfterModelsAreReleased() throws {
        let restore = isolateDiagnostics()
        defer { restore() }
        let mib: UInt64 = 1_048_576
        var memory = PhoneVideoMemory()
        memory.record(phase: .sampling, availableBytes: 900 * mib, footprintBytes: 5_000 * mib, elapsed: 20)
        memory.record(phase: .exporting, availableBytes: 4_000 * mib, footprintBytes: 1_500 * mib, elapsed: 25)
        AppDiagnostics.recordVideoResources(memory)
        let exported = try exportText()
        XCTAssertTrue(exported.contains("Lokal video · RAM-målinger · 25 sek."))
        XCTAssertTrue(exported.contains("Videomodel: top 5000 MiB, mindste råderum 900 MiB"))
        XCTAssertTrue(exported.contains("Gemning: top 1500 MiB"))
        XCTAssertEqual(entries.count, 1)
    }

    @MainActor func testLocalErrorsHaveDifferentReasonsAndCancellationAddsNothing() async throws {
        let restore = isolateDiagnostics()
        defer { restore() }
        AppDiagnostics.record(LocalComputeError.busy)
        AppDiagnostics.record(LocalComputeError.lowMemory)
        let beforeCancellation = entries
        AppDiagnostics.record(CancellationError())
        AppDiagnostics.record(URLError(.cancelled))

        XCTAssertEqual(entries, beforeCancellation)
        XCTAssertEqual(entries.count, 2)
        let exported = try exportText()
        XCTAssertTrue(exported.contains("Lokal AI · Optaget — prøv igen, når den aktuelle opgave er færdig"))
        XCTAssertTrue(exported.contains("Lokal AI · For lidt ledig RAM"))
        XCTAssertFalse(exported.contains("App-fejl · LocalComputeError"))
    }

    @MainActor func testPrivateErrorPayloadsAreNotIncludedInExport() async throws {
        let restore = isolateDiagnostics()
        defer { restore() }
        let secret = "private-prompt-and-token-" + UUID().uuidString
        AppDiagnostics.record(NSError(domain: secret, code: 42, userInfo: [
            NSLocalizedDescriptionKey: secret,
            NSUnderlyingErrorKey: NSError(domain: secret, code: 7)
        ]))
        AppDiagnostics.record(APIError.http(503, Problem(code: secret, message: secret)))
        AppDiagnostics.record(V2Failure.http(status: 429, code: secret, message: secret))
        AppDiagnostics.record(APIError.addressLeadingZeros(secret))

        let exported = try exportText()
        XCTAssertFalse(exported.contains(secret))
        XCTAssertTrue(exported.contains("APIError HTTP 503"))
        XCTAssertTrue(exported.contains("V2Failure HTTP 429"))
        XCTAssertTrue(exported.contains("App-fejl · NSError"))
    }

    @MainActor func testExportSeparatesRecordedFailureFromCurrentMemoryReading() async throws {
        let restore = isolateDiagnostics()
        defer { restore() }
        let mib: UInt64 = 1_048_576
        AppDiagnostics.recordLowMemory(requiredMiB: 4096, availableBytes: 1536 * mib,
                                       footprintBytes: 768 * mib)
        let recorded = entries

        let exported = try exportText()
        let sections = exported.components(separatedBy: "\n\n")
        XCTAssertGreaterThanOrEqual(sections.count, 2)
        let header = sections.first ?? ""
        let history = sections.dropFirst().joined(separator: "\n\n")
        XCTAssertTrue(header.contains("RAM ved eksport · ikke en måling fra fejltidspunktet"))
        XCTAssertTrue(header.contains("FadedAIs RAM · "))
        XCTAssertTrue(header.contains("Anslået RAM-råderum · "))
        XCTAssertFalse(header.contains("krævet 4096 MiB"))
        XCTAssertTrue(history.contains("Lokal AI · For lidt RAM ved start · krævet 4096 MiB · råderum 1536 MiB · forbrug 768 MiB"))
        XCTAssertFalse(history.contains("RAM ved eksport"))
        XCTAssertEqual(entries, recorded, "En eksport må ikke ændre de historiske RAM-målinger.")
    }

    @MainActor func testMissingFootprintIsNotReportedAsZero() async throws {
        let restore = isolateDiagnostics()
        defer { restore() }
        AppDiagnostics.recordLowMemory(requiredMiB: 4096, availableBytes: 0, footprintBytes: nil)
        let history = entries.joined(separator: "\n")
        XCTAssertTrue(history.contains("råderum 0 MiB"))
        XCTAssertTrue(history.contains("forbrug ukendt"))
        XCTAssertFalse(history.contains("forbrug 0 MiB"))
    }

    @MainActor func testFailedPreflightRecordsRequiredMemoryWithoutLoadingModel() async throws {
        let restore = isolateDiagnostics()
        defer { restore() }
        LocalCompute.resume()
        var started = false
        do {
            try await LocalCompute.run(minimumMiB: 1_000_000) {
                started = true
            }
            XCTFail("En umulig RAM-anmodning skal afvises før modellen indlæses.")
        } catch LocalComputeError.lowMemory {
            // This is a rejection before model loading, not an allocation stress test.
        } catch {
            XCTFail("Forventede RAM-afvisning, fik \(type(of: error)).")
        }
        XCTAssertFalse(started)
        XCTAssertFalse(LocalCompute.isRunning)
        XCTAssertTrue(entries.contains { $0.contains("krævet 1000000 MiB") })
    }

    private var entries: [String] {
        UserDefaults.standard.stringArray(forKey: AppStorageKeys.diagnosticsApiV1) ?? []
    }

    @MainActor func testSongPreparationHoldsSlotAndRunsBeforeMemoryGuard() async throws {
        LocalCompute.resume()
        var prepared = false, started = false
        do {
            try await LocalCompute.run(minimumMiB: 1_000_000, prepare: {
                XCTAssertTrue(LocalCompute.isRunning)
                prepared = true
            }) { started = true }
            XCTFail("Impossible memory budget must still be rejected")
        } catch LocalComputeError.lowMemory { }
        XCTAssertTrue(prepared)
        XCTAssertFalse(started)
        XCTAssertFalse(LocalCompute.isRunning)
        try await LocalCompute.run(minimumMiB: 0) { started = true }
        XCTAssertTrue(started, "A rejected song must release its queue slot")
    }

    @MainActor func testCancelledPreparationReleasesSlotWithoutStartingInference() async throws {
        LocalCompute.resume()
        let preparing = expectation(description: "Preparing inside the compute slot")
        var inferred = false
        let attempt = Task { @MainActor in
            try await LocalCompute.run(minimumMiB: 0, prepare: {
                XCTAssertTrue(LocalCompute.isRunning)
                preparing.fulfill()
                try await Task.sleep(for: .seconds(60))
            }) { inferred = true }
        }
        await fulfillment(of: [preparing], timeout: 2)
        attempt.cancel()
        do { try await attempt.value; XCTFail("Cancelled preparation must not start a model") }
        catch is CancellationError { }
        XCTAssertFalse(inferred)
        XCTAssertFalse(LocalCompute.isRunning)
        try await LocalCompute.run(minimumMiB: 0) { inferred = true }
        XCTAssertTrue(inferred)
    }

    @MainActor func testResourceStatusReportsTheModelAndRejectsClearingAnActiveJob() async throws {
        LocalCompute.resume()
        try await LocalCompute.run(minimumMiB: 0, label: "Fixture · aktiv model") {
            XCTAssertEqual(LocalCompute.activeActivity?.label, "Fixture · aktiv model")
            do { try await LocalCompute.releaseIdleModels(); XCTFail("An active model must keep its resources") }
            catch LocalComputeError.busy { }
        }
        XCTAssertNil(LocalCompute.activeActivity)
        do { try await LocalCompute.run(minimumMiB: .max, label: "Fixture · stor model") { XCTFail("Insufficient memory must stop before loading") } }
        catch LocalComputeError.lowMemory { }
        XCTAssertEqual(LocalCompute.lastMemoryFailure?.label, "Fixture · stor model")
        XCTAssertEqual(LocalCompute.lastMemoryFailure?.requiredMiB, .max)
        XCTAssertNil(LocalCompute.activeActivity)
    }

    private func isolateDiagnostics() -> () -> Void {
        let defaults = UserDefaults.standard
        let key = AppStorageKeys.diagnosticsApiV1
        let original = defaults.object(forKey: key)
        defaults.removeObject(forKey: key)
        return {
            if let original { defaults.set(original, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
    }

    @MainActor private func exportText() throws -> String {
        let url = try AppDiagnostics.export(phoneModel: "Apple Foundation Models", pcConnected: false)
        return try String(contentsOf: url, encoding: .utf8)
    }
}
