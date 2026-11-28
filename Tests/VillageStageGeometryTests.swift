import Foundation
import XCTest
@testable import SweatCaster

final class VillageStageGeometryTests: XCTestCase {
    func testUnequalRouteLegsHaveConstantSpeedAndTurnAtTheJunction() {
        let route = [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 3, y: 1)]
        let a = VillageStageGeometry.sample(route: route, progress: 0.125)
        let corner = VillageStageGeometry.sample(route: route, progress: 0.25)
        let b = VillageStageGeometry.sample(route: route, progress: 0.375)
        XCTAssertEqual(a.point, CGPoint(x: 0, y: 0.5))
        XCTAssertEqual(corner.point, CGPoint(x: 0, y: 1))
        XCTAssertEqual(b.point, CGPoint(x: 0.5, y: 1))
        XCTAssertEqual(a.direction, 0)
        XCTAssertEqual(b.direction, 12)
        XCTAssertEqual(VillageStageGeometry.sample(route: route, progress: 1).point, route.last)
    }

    func testRouteDistancesAccountForPortraitArtworkAspect() {
        let route = [CGPoint.zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1)]
        let result = VillageStageGeometry.sample(route: route, progress: 1.0 / 3, aspect: 0.5)
        XCTAssertEqual(result.point.x, 1, accuracy: 0.00001)
        XCTAssertEqual(result.point.y, 0, accuracy: 0.00001)
    }

    func testInvalidAndDuplicateRoutePointsDoNotCreateNaNPositions() {
        let route = [CGPoint.zero, .zero, CGPoint(x: CGFloat.nan, y: 1), CGPoint(x: 1, y: 1)]
        for progress in [Double.nan, -.infinity, .infinity, -1, 0, 0.5, 1, 2] {
            let result = VillageStageGeometry.sample(route: route, progress: progress)
            XCTAssertTrue(result.point.x.isFinite)
            XCTAssertTrue(result.point.y.isFinite)
            XCTAssertTrue((0...1).contains(result.point.x))
            XCTAssertTrue((0...15).contains(result.direction))
        }
        XCTAssertEqual(VillageStageGeometry.sample(route: [], progress: 0.5).point, .zero)
        XCTAssertEqual(VillageStageGeometry.sample(route: [.zero, .zero], progress: 0.5).point, .zero)
    }

    func testConversationPartnersFaceOppositeDirections() {
        let left = CGPoint(x: 40, y: 50), right = CGPoint(x: 80, y: 50)
        XCTAssertEqual(VillageStageGeometry.direction(from: left, to: right), 12)
        XCTAssertEqual(VillageStageGeometry.direction(from: right, to: left), 4)
    }

    func testLargerCharactersKeepTheirFeetOnTheSameGroundPoint() {
        let foot = CGPoint(x: 200, y: 300)
        for size in [CGFloat(48), 52, 58, 160, 208] {
            let center = VillageStageGeometry.center(foot: foot, size: size)
            XCTAssertEqual(center.x, foot.x)
            XCTAssertEqual(center.y - size / 2 + size * 114 / 128, foot.y, accuracy: 0.00001)
        }
    }
}
