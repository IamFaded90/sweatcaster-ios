import XCTest
@testable import SweatCaster

final class AssistantJobTests: XCTestCase {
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
