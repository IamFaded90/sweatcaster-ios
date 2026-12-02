import XCTest
@testable import SweatCaster

final class ModelTransferPolicyTests: XCTestCase {
    func testTaskDescriptionDistinguishesDeliveryFromEarlierAttempts() {
        let downloadID = UUID()
        let first = UUID()
        let second = UUID()
        let oldTask = ModelTransferPolicy.taskDescription(downloadID: downloadID, attemptID: first)
        let newTask = ModelTransferPolicy.taskDescription(downloadID: downloadID, attemptID: second)
        XCTAssertNotEqual(oldTask, newTask)
        XCTAssertEqual(oldTask, ModelTransferPolicy.taskDescription(downloadID: downloadID, attemptID: first))
    }

    func testLegacyBackgroundTaskKeepsItsOriginalDescription() {
        let existing = UUID()
        XCTAssertEqual(ModelTransferPolicy.taskDescription(downloadID: existing, attemptID: nil), existing.uuidString)
        XCTAssertNotEqual(ModelTransferPolicy.taskDescription(downloadID: existing, attemptID: UUID()), existing.uuidString)
    }

    func testExpiredSignedLinkAndInvalidRangeRequireFreshLink() {
        for status in [401,403,416] { XCTAssertFalse(ModelTransferPolicy.keepResumeData(bytes: 100, status: status)) }
        XCTAssertTrue(ModelTransferPolicy.keepResumeData(bytes: 100, status: nil)); XCTAssertTrue(ModelTransferPolicy.keepResumeData(bytes: 100, status: 206))
        XCTAssertFalse(ModelTransferPolicy.keepResumeData(bytes: 0, status: nil)); XCTAssertFalse(ModelTransferPolicy.keepResumeData(bytes: 4_000_000, status: 200))
    }
    func testProgressCannotHideOverrunOrKeepOldPercentageAfterRestart() {
        XCTAssertEqual(ModelTransferPolicy.progress(written: 25, expected: 100), 0.25)
        XCTAssertEqual(ModelTransferPolicy.progress(written: 0, expected: 100), 0)
        XCTAssertNil(ModelTransferPolicy.progress(written: 101, expected: 100)); XCTAssertNil(ModelTransferPolicy.progress(written: -1, expected: 100)); XCTAssertNil(ModelTransferPolicy.progress(written: 1, expected: 0))
    }
}
