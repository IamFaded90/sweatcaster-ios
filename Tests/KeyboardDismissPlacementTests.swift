import XCTest
@testable import SweatCaster

final class KeyboardDismissPlacementTests: XCTestCase {
    private let phone = CGRect(x: 0, y: 0, width: 393, height: 852)
    private let safe = CGRect(x: 0, y: 59, width: 393, height: 759)

    func testDockedKeyboardKeepsButtonAttachedAboveKeys() throws {
        let keyboard = CGRect(x: 0, y: 510, width: 393, height: 342)
        let button = try XCTUnwrap(KeyboardDismissPlacement.frame(keyboard: keyboard, bounds: phone, safeBounds: safe))
        XCTAssertEqual(button.maxY, keyboard.minY)
        XCTAssertTrue(safe.contains(button))
        XCTAssertEqual(button.height, 44)
        XCTAssertEqual(button.maxX, phone.maxX - 8)
    }

    func testLandscapeAvoidsNotchAndHomeArea() throws {
        let bounds = CGRect(x: 0, y: 0, width: 852, height: 393)
        let safe = CGRect(x: 59, y: 0, width: 734, height: 372)
        let keyboard = CGRect(x: 0, y: 177, width: 852, height: 216)
        let button = try XCTUnwrap(KeyboardDismissPlacement.frame(keyboard: keyboard, bounds: bounds, safeBounds: safe))
        XCTAssertEqual(button.maxY, 177)
        XCTAssertEqual(button.maxX, safe.maxX - 8)
        XCTAssertTrue(safe.contains(button))
    }

    func testFloatingKeyboardMovesButtonWithIt() throws {
        let bounds = CGRect(x: 0, y: 0, width: 1024, height: 768)
        let safe = CGRect(x: 0, y: 24, width: 1024, height: 724)
        for x in [CGFloat(12), 500, 790] {
            let keyboard = CGRect(x: x, y: 400, width: 300, height: 240)
            let button = try XCTUnwrap(KeyboardDismissPlacement.frame(keyboard: keyboard, bounds: bounds, safeBounds: safe))
            XCTAssertTrue(safe.contains(button))
            XCTAssertEqual(button.maxY, keyboard.minY)
            XCTAssertLessThanOrEqual(button.maxX, min(keyboard.maxX, bounds.maxX))
        }
    }

    func testDismissAnimationTracksKeyboardUntilOffscreen() throws {
        for y in [CGFloat(510), 620, 740, 810] {
            let keyboard = CGRect(x: 0, y: y, width: 393, height: 342)
            let button = try XCTUnwrap(KeyboardDismissPlacement.frame(keyboard: keyboard, bounds: phone, safeBounds: safe))
            XCTAssertEqual(button.maxY, y)
            XCTAssertTrue(safe.contains(button))
        }
        for keyboard in [CGRect.zero, CGRect(x: 0, y: 819, width: 393, height: 342),
                         CGRect(x: 0, y: 852, width: 393, height: 342),
                         CGRect(x: 500, y: 510, width: 393, height: 342)] {
            XCTAssertNil(KeyboardDismissPlacement.frame(keyboard: keyboard, bounds: phone, safeBounds: safe))
        }
    }

    func testFloatingKeyboardNearTheTopKeepsDismissControlBelowItsKeys() throws {
        let bounds = CGRect(x: 0, y: 0, width: 1024, height: 768)
        let safe = CGRect(x: 0, y: 24, width: 1024, height: 724)
        let keyboard = CGRect(x: 700, y: 32, width: 300, height: 240)
        let button = try XCTUnwrap(KeyboardDismissPlacement.frame(keyboard: keyboard, bounds: bounds, safeBounds: safe))
        XCTAssertEqual(button.minY, keyboard.maxY)
        XCTAssertTrue(safe.contains(button))
        XCTAssertGreaterThanOrEqual(button.height, 44)
    }

    func testSmallWindowPreservesTouchTarget() throws {
        let bounds = CGRect(x: 0, y: 0, width: 130, height: 400)
        let button = try XCTUnwrap(KeyboardDismissPlacement.frame(
            keyboard: CGRect(x: 0, y: 200, width: 130, height: 200), bounds: bounds, safeBounds: bounds))
        XCTAssertTrue(bounds.contains(button))
        XCTAssertGreaterThanOrEqual(button.width, 44)
        XCTAssertGreaterThanOrEqual(button.height, 44)
    }

    func testInvalidFramesNeverProduceTouchableOverlay() {
        for keyboard in [CGRect.null, CGRect.infinite, CGRect(x: 0, y: 60, width: 393, height: 342),
                         CGRect(x: 0, y: 510, width: CGFloat.nan, height: 342)] {
            XCTAssertNil(KeyboardDismissPlacement.frame(keyboard: keyboard, bounds: phone, safeBounds: safe))
        }
    }
}
