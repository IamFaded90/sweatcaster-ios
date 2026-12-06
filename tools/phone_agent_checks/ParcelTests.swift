import Foundation
import XCTest
@testable import PhoneAgentCore

final class ParcelTests: XCTestCase {
    func testExactMerchantOrderAndMultiplePackagesRequireChoice() {
        let first = "ZZ000000001DK", second = "ZZ000000002DK"
        let links = ["https://tracking.postnord.com/tracking.html?id=" + first]
        let one = AssistantParcelWatch.merchantReferences(sender: "ordre@proshop.dk", subject: "Din ordre", body: "Ordre 87654321 er sendt.", links: links, orderID: "87654321")
        XCTAssertEqual(one, [first])
        XCTAssertTrue(AssistantParcelWatch.merchantReferences(sender: "ordre@proshop.dk.evil.example", subject: "Ordre", body: "Ordre 87654321 er sendt", links: links, orderID: "87654321").isEmpty)
        let two = AssistantParcelWatch.merchantReferences(sender: "ordre@proshop.dk", subject: "Din ordre", body: "Ordre 87654321 er sendt.", links: links + ["https://postnord.dk/track?shipmentId=" + second], orderID: "87654321")
        XCTAssertEqual(two.count, 2)
    }
    func testRestartAndStaleOrDuplicateCarrierMailCannotRegressStatus() throws {
        let date = Date(timeIntervalSince1970: 10000)
        var state = AssistantParcelWatch.State(accountID: "fixture-account", latest: .init(status: .announced, date: date))
        XCTAssertFalse(state.merge(.init(status: .received, date: date.addingTimeInterval(10))))
        XCTAssertTrue(state.merge(.init(status: .pickupReady, date: date.addingTimeInterval(20))))
        state = try JSONDecoder().decode(AssistantParcelWatch.State.self, from: JSONEncoder().encode(state))
        XCTAssertFalse(state.merge(.init(status: .pickupReady, date: date.addingTimeInterval(20))))
        XCTAssertFalse(state.merge(.init(status: .announced, date: date.addingTimeInterval(30))))
        XCTAssertFalse(state.merge(.init(status: .received, date: date.addingTimeInterval(5))))
        XCTAssertEqual(state.latest.status, .pickupReady)
    }
    func testAnnouncementIsNotPhysicalReceiptOrPickup() {
        let id = "ZZ000000001DK", date = Date(timeIntervalSince1970: 10000)
        let result = AssistantParcelWatch.observation(sender: "info@postnord.dk", subject: "Din pakke", body: "Vi har fået besked om pakken \(id). Vi har ikke modtaget pakken endnu.", trackingID: id, date: date)
        XCTAssertEqual(result?.status, .announced)
        XCTAssertNil(AssistantParcelWatch.observation(sender: "info@postnord.dk.evil.example", subject: "Din pakke", body: "Din pakke er klar til afhentning \(id)", trackingID: id, date: date))
    }
}
