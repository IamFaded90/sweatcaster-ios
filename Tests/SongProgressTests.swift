import XCTest
@testable import SweatCaster

final class SongProgressTests: XCTestCase {
    private let legacy = #"{"id":"12345678-1234-1234-1234-123456789abc","title":"Sang","prompt":"Jazz","lyrics":"","favorite":"","mode":"new","seconds":30,"instrumental":true,"state":"rendering","notice":"Arbejder","created":1}"#

    func testOlderPCAndSavedPhoneJobsStillDecode() throws {
        let job = try JSONDecoder().decode(SongJob.self, from: Data(legacy.utf8))
        XCTAssertNil(job.progress)
        XCTAssertEqual(job.progressStep, 2)
        XCTAssertFalse(job.finished)
    }
    func testReportedSavingStageHasItsOwnLabel() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(legacy.utf8)) as? [String: Any])
        object["progress"] = ["stage": "saving", "updated": 20, "lastChecked": 20]
        let job = try JSONDecoder().decode(SongJob.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(job.progressStep, 3)
        XCTAssertEqual(job.progressTitle, "Gør lyden klar")
        XCTAssertFalse(job.finished)
    }
    func testFailedJobDoesNotLookLikeItIsStillGenerating() throws {
        let data = legacy.replacingOccurrences(of: "rendering", with: "failed")
        let job = try JSONDecoder().decode(SongJob.self, from: Data(data.utf8))
        XCTAssertTrue(job.finished)
        XCTAssertEqual(job.progressTitle, "Sangen kunne ikke laves")
    }

    @MainActor func testLostPCResponseKeepsTheExactDraftUntilTheSameJobIsConfirmed() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SongTimeoutProtocol.self]
        let api = try LiveAPI(server: Server("192.168.10.32"), token: "fixture", configuration: configuration)
        let otherPC = try LiveAPI(server: Server("192.168.10.33"), token: "fixture", configuration: configuration)
        let session = SongStudioSession()
        var draft = SongDraft()
        draft.prompt = "Jazz"
        draft.instrumental = true
        session.draft = draft
        session.connectCatalog(api)

        await session.submitPCSong(draft, to: api)
        XCTAssertEqual(session.pendingPCSubmission?.draft, draft)
        XCTAssertTrue(session.needsPCStatus)
        session.draft.prompt = "Ny beskrivelse"

        session.acceptPCCatalog(.init(ready: true, voiceReference: true, jobs: []), from: api)
        XCTAssertEqual(session.pendingPCSubmission?.draft, draft)
        // An empty catalog does not establish that the PC never received this job.
        XCTAssertEqual(session.pendingPCSubmission?.checked, false)
        XCTAssertTrue(session.needsPCStatus)
        session.connectCatalog(otherPC)
        XCTAssertNil(session.pendingPCSubmission)
        XCTAssertTrue(session.hasPendingPCJob(draft.id))
        session.connectCatalog(api)
        XCTAssertEqual(session.pendingPCSubmission?.draft, draft)

        let data = Data(legacy.replacingOccurrences(of: "12345678-1234-1234-1234-123456789abc",
                                                     with: draft.id.uuidString).utf8)
        let job = try JSONDecoder().decode(SongJob.self, from: data)
        session.acceptPCCatalog(.init(ready: true, voiceReference: true, jobs: [job]), from: api)
        XCTAssertNil(session.pendingPCSubmission)
        XCTAssertFalse(session.hasPendingPCJob(draft.id))
        XCTAssertEqual(session.catalog?.jobs.first?.id, draft.id)
        XCTAssertEqual(session.draft.prompt, "Ny beskrivelse")
        XCTAssertTrue(session.draft.needsNewPCJob(previous: session.previous, knownJob: job))
    }

    private final class SongTimeoutProtocol: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.timedOut)) }
        override func stopLoading() {}
    }
}
