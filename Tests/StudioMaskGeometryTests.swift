import Foundation
import XCTest
@testable import SweatCaster

final class StudioImageDraftTests: XCTestCase {
    func testLocalLooksKeepSubjectAndExpandOnlyOnce() throws {
        for look in StudioLook.allCases {
            let style = try XCTUnwrap(StudioImageStyle.named(look.rawValue))
            let text = try XCTUnwrap(look.applying(to: StudioImageDraft("Min hytte"), reference: false))
            XCTAssertEqual(StudioImageDraft.localPrompt(text), "Min hytte, " + style.addition)
            XCTAssertEqual(StudioImageDraft.localPrompt(text + ", " + style.addition), "Min hytte, " + style.addition)
            XCTAssertNil(look.applying(to: StudioImageDraft(String(repeating: "x", count: 2000)), reference: false))
            let edit = try XCTUnwrap(look.applying(to: StudioImageDraft(""), reference: true))
            XCTAssertFalse(edit.contains(look.subject))
        }
    }

    func testStyleAloneDoesNotCountAsSubject() {
        for value in ["", "   ", "Foto:", "Akvarel: ", "Tegning: \n  "] {
            XCTAssertFalse(StudioImageDraft(value).hasSubject)
        }
    }

    func testChangingStyleKeepsTheWholeSubject() {
        let subject = "Månen: over en sø\nmed træer"
        let first = StudioImageDraft(subject).toggling("Foto")
        let second = StudioImageDraft(first).toggling("Akvarel")
        XCTAssertEqual(second, "Akvarel: " + subject)
        XCTAssertEqual(StudioImageDraft(second).toggling("Akvarel"), subject)
        XCTAssertTrue(StudioImageDraft(second).hasSubject)
    }

    func testSuggestionKeepsStyleAndSubject() {
        XCTAssertEqual(StudioImageDraft("Foto: En strand").adding("Blødt lys"), "Foto: En strand, Blødt lys")
        XCTAssertEqual(StudioImageDraft("Tegning: ").adding("En bil"), "Tegning: En bil")
        XCTAssertNil(StudioImageDraft("Fotografen i skoven").style)
    }
}

final class StudioMaskGeometryTests: XCTestCase {
    func testExifOrientationAndOriginalResolution() throws {
        for orientation in 1...8 {
            let image = try XCTUnwrap(StudioMaskGeometry(width: 4_032, height: 3_024, orientation: orientation))
            XCTAssertEqual(image.width, orientation < 5 ? 4_032 : 3_024)
            XCTAssertEqual(image.height, orientation < 5 ? 3_024 : 4_032)
            XCTAssertEqual(image.requiredBytes, 524_386_304)
        }
    }

    func testRejectsOversizeCorruptAndUnboundedDimensionsBeforeArithmetic() {
        for (w, h, orientation) in [(0, 100, 1), (12, 12, 1), (Int.max, Int.max, 1), (8193, 32, 1),
                                    (4_000, 4_001, 1), (120, 200, 0), (120, 200, 9)] {
            XCTAssertNil(StudioMaskGeometry(width: w, height: h, orientation: orientation))
        }
        XCTAssertNotNil(StudioMaskGeometry(width: 4_000, height: 4_000, orientation: 8))
    }

    func testPanoramaAndPortraitKeepBothEdgesInsideTheModel() throws {
        let wide = try XCTUnwrap(StudioMaskGeometry(width: 3_000, height: 1_000, orientation: 1))
        XCTAssertEqual(wide.frame(inWidth: 512, height: 256), CGRect(x: 0, y: 42, width: 512, height: 171))
        let tall = try XCTUnwrap(StudioMaskGeometry(width: 3_000, height: 1_000, orientation: 6))
        XCTAssertEqual(tall.frame(inWidth: 256, height: 512), CGRect(x: 42, y: 0, width: 171, height: 512))
        XCTAssertEqual(tall.frame(inWidth: 512, height: 1024), CGRect(x: 85, y: 0, width: 341, height: 1024))
        XCTAssertNil(wide.frame(inWidth: 513, height: 256))
        XCTAssertNil(wide.frame(inWidth: Int.max, height: 256))
        XCTAssertNil(wide.frame(inWidth: 512, height: 0))
        let thin = try XCTUnwrap(StudioMaskGeometry(width: 8_192, height: 16, orientation: 1))
        XCTAssertNil(thin.frame(inWidth: 512, height: 256))
    }

    func testUsesOnlyMarkedPixelsOfTheOriginalIncludingEdgesAndAlpha() throws {
        let geometry = try XCTUnwrap(StudioMaskGeometry(width: 16, height: 17, orientation: 1))
        var original = (0..<272).map { UInt32($0) | 0x7F00_0000 }
        let edit = [UInt32](repeating: 0xFF11_2233, count: 272)
        var mask = [UInt8](repeating: 0, count: 272)
        for i in [0, 27, 271] { mask[i] = 255 }
        let accepted = try original.withUnsafeMutableBufferPointer { canvas in
            try edit.withUnsafeBufferPointer { try geometry.compose(original: canvas, edit: $0, mask: mask) }
        }
        XCTAssertTrue(accepted)
        for i in original.indices {
            XCTAssertEqual(original[i], mask[i] == 255 ? edit[i] : UInt32(i) | 0x7F00_0000)
        }
    }

    func testNoResultForEmptyUnchangedTruncatedOrTransparentEdits() throws {
        let geometry = try XCTUnwrap(StudioMaskGeometry(width: 16, height: 16, orientation: 1))
        func accepts(_ mask: [UInt8], _ pixel: UInt32, count: Int = 256) throws -> Bool {
            var original = [UInt32](repeating: 0xFF00_0000, count: 256)
            let edit = [UInt32](repeating: pixel, count: count)
            return try original.withUnsafeMutableBufferPointer { canvas in
                try edit.withUnsafeBufferPointer { try geometry.compose(original: canvas, edit: $0, mask: mask) }
            }
        }
        let full = [UInt8](repeating: 255, count: 256)
        XCTAssertFalse(try accepts([], 0xFFFF_FFFF))
        XCTAssertFalse(try accepts(.init(repeating: 0, count: 256), 0xFFFF_FFFF))
        XCTAssertFalse(try accepts(full, 0xFF00_0000))
        XCTAssertFalse(try accepts(full, 0))
        XCTAssertFalse(try accepts(full, 0xFFFF_FFFF, count: 255))
    }
}
