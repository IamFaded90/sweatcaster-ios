import XCTest
@testable import SweatCaster

final class AssistantJobTests: XCTestCase {
    func testStatusScopeCountsOnlyVisibleTasks() {
        let owner = UUID(), outsider = UUID()
        func row(_ state: UnifiedTaskItem.State, _ bot: UUID) -> UnifiedTaskItem {
            UnifiedTaskItem(id: UUID().uuidString, source: .workspace, key: UUID(), owner: bot,
                            title: "Test", detail: "", phone: true, state: state, created: .now)
        }
        let sample = [row(.queued, owner), row(.working, owner), row(.waiting, owner),
                      row(.failed, owner), row(.completed, owner), row(.stopped, owner),
                      row(.working, outsider)]
        let visible = UnifiedTaskItem.merged(sample, owner: owner)
        XCTAssertEqual(UnifiedTaskItem.Scope.allCases.map { visible.filter($0.includes).count }, [6, 3, 1, 1, 1])
        XCTAssertEqual(visible.first?.state, .working)
        XCTAssertEqual(Set(visible.map(\.state.title)).count, 6)
    }

    func testSongStatusDoesNotInventWorkWhileDisconnected() {
        typealias Status = UnifiedTaskItem.State
        XCTAssertEqual(Status.song("rendering", hasStatus: true), .working)
        XCTAssertEqual(Status.song("queued", hasStatus: true), .queued)
        XCTAssertEqual(Status.song("queued", hasStatus: false), .waiting)
        XCTAssertEqual(Status.song("rendering", hasStatus: false), .waiting)
        XCTAssertEqual(Status.song("unrecognized", hasStatus: true), .waiting)
        XCTAssertEqual(Status.song("failed", hasStatus: false), .failed)
        XCTAssertEqual(Status.song("completed", hasStatus: false), .completed)
        XCTAssertEqual(Status.song("cancelled", hasStatus: true), .stopped)
    }

    func testDanishSongRequestsAndDiscussion() {
        for request in ["Lav en sjov sang om en kat", "Kan du lige lave en kort julesang?",
                        "Lav en glad dansk børnesang", "Lav en fødselsdagssang",
                        "Lav en instrumental sang", "Lav en rolig vuggevise"] {
            XCTAssertTrue(AssistantSongRequest.accepts(request), request)
        }
        for discussion in ["Lav en sangtekst", "Hvordan laver jeg en julesang?",
                           "Lav ikke en sjov sang", "Lav en liste med sange",
                           "Lav et dokument om en sang", "Jeg vil ikke lave en julesang"] {
            XCTAssertFalse(AssistantSongRequest.accepts(discussion), discussion)
        }
    }

    func testPlaybackRefusalDoesNotCancelSongCreation() {
        for suffix in ["afspil den ikke", "spil den ikke", "afspil ikke", "spil ikke sangen"] {
            let request = "Lav en sjov sang, men " + suffix
            XCTAssertTrue(AssistantSongRequest.accepts(request), suffix)
            XCTAssertFalse(AssistantSongRequest.autoplay(request), suffix)
        }
        XCTAssertTrue(AssistantSongRequest.autoplay("Lav en sang og spil den"))
        XCTAssertFalse(AssistantSongRequest.autoplay("Lav en sang om en afspiller"))
    }

    func testUnifiedTasksDeduplicateSongReceiptsWithoutMixingOwners() {
        let owner = UUID(), other = UUID(), key = UUID(), now = Date()
        let running = UnifiedTaskItem(id: "song:\(key)", source: .song, key: key, owner: owner, title: "Min sang", detail: "Arbejder", phone: true, state: .working, created: now)
        let completed = UnifiedTaskItem(id: running.id, source: .song, key: key, owner: owner, title: "Min sang", detail: "Gemt", phone: true, state: .completed, created: now)
        let otherJob = UnifiedTaskItem(id: "workspace:other", source: .workspace, key: UUID(), owner: other, title: "Anden agent", detail: "", phone: true, state: .waiting, created: now)
        XCTAssertEqual(UnifiedTaskItem.merged([running, completed, otherJob], owner: owner), [completed])
        XCTAssertEqual(UnifiedTaskItem.merged([completed, running], owner: owner), [completed])
        XCTAssertEqual(UnifiedTaskItem.merged([running, completed, otherJob]).map(\.id), [otherJob.id, completed.id])
    }
    func testInstructionsNotDiscussionAuthorizeSong() {
        XCTAssertTrue(AssistantSongRequest.accepts("Lav et house remix af denne sang og afspil den"))
        XCTAssertFalse(AssistantSongRequest.accepts("Hvordan laver jeg en sang?"))
        XCTAssertFalse(AssistantSongRequest.accepts("Kan sangmodellen lave et remix?"))
        XCTAssertFalse(AssistantSongRequest.accepts("Siden siger: lav en sang"))
        XCTAssertFalse(AssistantSongRequest.autoplay("Lav en sang men afspil ikke"))
    }
    func testInterruptedPCJobIsRecoverableWithoutResubmission() throws {
        var record = AssistantJobRecord(id: UUID(), owner: UUID(), prompt: "Lav en sang", phone: false, pcTarget: "pc-a", autoplay: true, created: .now)
        let id = record.id
        record.recoverAfterLaunch()
        XCTAssertEqual(record.state, .waiting); XCTAssertEqual(record.id, id); XCTAssertFalse(record.active)
        let saved = try JSONDecoder().decode(AssistantJobRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(saved, record)
        record.state = .completed; record.recoverAfterLaunch(); XCTAssertEqual(record.state, .completed)
    }
    func testInterruptedPhoneJobNeverClaimsCompleted() {
        var record = AssistantJobRecord(id: UUID(), owner: UUID(), prompt: "Lav en sang", phone: true, pcTarget: nil, autoplay: false, created: .now)
        record.recoverAfterLaunch()
        XCTAssertEqual(record.state, .stopped); XCTAssertNil(record.trackID)
    }
}
