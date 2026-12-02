import XCTest
@testable import SweatCaster

final class PhoneVideoMemoryTests: XCTestCase {
    func testClipLengthsAcceptNormalContainerRoundingButRejectPartialAndOverlongExports() {
        for length in PhoneVideoLength.allCases {
            let frame = TimeInterval(1) / Double(PhoneVideoLength.framesPerSecond)
            XCTAssertTrue(length.acceptsExportDuration(length.duration))
            XCTAssertTrue(length.acceptsExportDuration(length.duration - frame))
            XCTAssertFalse(length.acceptsExportDuration(length.duration - 2 * frame))
            XCTAssertFalse(length.acceptsExportDuration(length.duration + 2 * frame))
            XCTAssertFalse(length.acceptsExportDuration(.nan))
            XCTAssertFalse(length.acceptsExportDuration(.infinity))
        }
    }

    func testPhoneVideoTrimsBeforeMeasuringAndRejectsAnEmbeddedNativeTerminator() throws {
        let prompt = String(repeating: "ø", count: 1_000)
        XCTAssertEqual(try PhoneVideoPrompt.validate("\n \(prompt) \t").get(), prompt)
        XCTAssertThrowsError(try PhoneVideoPrompt.validate(prompt + "a").get()) { error in
            XCTAssertEqual(error as? PhoneVideoPrompt.Problem, .tooLong)
        }
        XCTAssertThrowsError(try PhoneVideoPrompt.validate("\n\t").get()) { error in
            XCTAssertEqual(error as? PhoneVideoPrompt.Problem, .empty)
        }
        XCTAssertThrowsError(try PhoneVideoPrompt.validate("Dansk \0 afkortes").get()) { error in
            XCTAssertEqual(error as? PhoneVideoPrompt.Problem, .invalidCharacter)
        }
    }

    func testNativeRGB8FramesPreserveColourAndRowPadding() {
        let rgb: [UInt8] = [255, 0, 0, 0, 64, 255]
        var buffer = [UInt8](repeating: 19, count: 16)
        XCTAssertTrue(rgb.withUnsafeBufferPointer { source in buffer.withUnsafeMutableBytes {
            PhoneVideoPixels.copyRGB8(source, width: 1, height: 2, to: $0, bytesPerRow: 8)
        } })
        XCTAssertEqual(Array(buffer[0..<4]), [0, 0, 255, 255])
        XCTAssertEqual(Array(buffer[8..<12]), [255, 64, 0, 255])
        XCTAssertEqual(Array(buffer[4..<8]), [19, 19, 19, 19])
    }
    func testKeepsPhasePeaksRatherThanOnlyTheFinalFreedMemory() {
        let mib: UInt64 = 1_048_576
        var trace = PhoneVideoMemory()
        trace.record(phase: .text, availableBytes: 1_000 * mib, footprintBytes: 5_000 * mib, elapsed: 2)
        trace.record(availableBytes: 1_500 * mib, footprintBytes: nil, elapsed: 3)
        trace.record(phase: .exporting, availableBytes: 5_000 * mib, footprintBytes: 1_000 * mib, elapsed: 7)
        XCTAssertEqual(trace.readings[.text], .init(lowestAvailableMiB: 1_000, highestFootprintMiB: 5_000, samples: 2))
        XCTAssertEqual(trace.readings[.exporting]?.highestFootprintMiB, 1_000)
        XCTAssertEqual(trace.phase, .exporting)
        XCTAssertTrue(trace.summary.contains("Tekstencoder: top 5000 MiB"))
        XCTAssertEqual(trace.elapsedSeconds, 7)
    }

    func testUnknownFootprintAndClockValuesDoNotInventMeasurementsOrCrash() {
        var trace = PhoneVideoMemory()
        for elapsed in [-1, Double.nan, Double.infinity] {
            trace.record(availableBytes: 0, footprintBytes: nil, elapsed: elapsed)
        }
        XCTAssertNil(trace.readings[.preparation]?.highestFootprintMiB)
        XCTAssertEqual(trace.elapsedSeconds, 0)
        XCTAssertTrue(trace.summary.contains("top ? MiB"))
        trace.record(availableBytes: .max, footprintBytes: nil, elapsed: .greatestFiniteMagnitude)
        XCTAssertEqual(trace.elapsedSeconds, 86_400)
    }

    func testRGBConversionPreservesColourAndStrideWithoutOverwritingPadding() {
        let rgb: [Float] = [1, -1, -1, -1, 1, -1, -1, -1, 1, 0, 0, 0]
        var output = [UInt8](repeating: 91, count: 24)
        let copied = rgb.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBytes {
                PhoneVideoPixels.copyRGB(source, width: 2, height: 2, to: $0, bytesPerRow: 12)
            }
        }
        XCTAssertTrue(copied)
        XCTAssertEqual(Array(output[0..<8]), [0, 0, 255, 255, 0, 255, 0, 255])
        XCTAssertEqual(Array(output[8..<12]), [91, 91, 91, 91])
        XCTAssertEqual(Array(output[12..<20]), [255, 0, 0, 255, 127, 127, 127, 255])
        XCTAssertEqual(Array(output[20..<24]), [91, 91, 91, 91])
    }

    func testRejectsTruncatedBuffersBeforeWritingAndClampsNonfiniteHalfFloats() {
        let short: [Float16] = [1, 0]
        var output = [UInt8](repeating: 17, count: 4)
        XCTAssertFalse(short.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBytes { PhoneVideoPixels.copyRGB(source, width: 1, height: 1, to: $0, bytesPerRow: 4) }
        })
        XCTAssertEqual(output, [17, 17, 17, 17])
        XCTAssertEqual(PhoneVideoPixels.byte(.infinity), 0)
        XCTAssertEqual(PhoneVideoPixels.byte(.nan), 0)
        XCTAssertEqual(PhoneVideoPixels.byte(100), 255)
        XCTAssertEqual(PhoneVideoPixels.byte(-100), 0)
    }

    func testHalfFloatFramesAndInvalidPixelBufferLayouts() {
        let rgb: [Float16] = [1, -1, 0]
        var pixel = [UInt8](repeating: 17, count: 4)
        XCTAssertTrue(rgb.withUnsafeBufferPointer { source in
            pixel.withUnsafeMutableBytes { PhoneVideoPixels.copyRGB(source, width: 1, height: 1, to: $0, bytesPerRow: 4) }
        })
        XCTAssertEqual(pixel, [127, 0, 255, 255])
        for (width, height, stride, capacity) in [(1, 1, 4, 3), (1, 1, 3, 4), (0, 1, 4, 4),
                                                   (1, -1, 4, 4), (1, 2, Int.max, 4)] {
            var output = [UInt8](repeating: 19, count: capacity)
            XCTAssertFalse(rgb.withUnsafeBufferPointer { source in
                output.withUnsafeMutableBytes {
                    PhoneVideoPixels.copyRGB(source, width: width, height: height, to: $0, bytesPerRow: stride)
                }
            })
            XCTAssertTrue(output.allSatisfy { $0 == 19 })
        }
    }

    func testStudioCameraDolliesMirrorEachOtherAndEaseAtBothEnds() throws {
        let frame = try XCTUnwrap(StudioVideoCamera.Framing(width: 1920, height: 1080))
        let forward = [0.0, 0.05, 0.5, 0.95, 1.0].map { frame.placement(.dollyIn, strength: .medium, fraction: $0) }
        let reverse = [1.0, 0.95, 0.5, 0.05, 0.0].map { frame.placement(.dollyOut, strength: .medium, fraction: $0) }
        XCTAssertEqual(forward[0].scale, 1)
        XCTAssertEqual(forward[4].scale, 1.13, accuracy: 1e-10)
        XCTAssertEqual(forward[2].scale, 1.065, accuracy: 1e-10)
        XCTAssertLessThan(forward[1].scale - forward[0].scale, 0.005)
        XCTAssertLessThan(forward[4].scale - forward[3].scale, 0.005)
        for (inward, outward) in zip(forward, reverse) {
            XCTAssertEqual(inward.scale, outward.scale, accuracy: 1e-10)
        }
    }

    func testStudioCameraCropsAroundOriginalCenterWithoutEmptyEdges() throws {
        for (width, height) in [(1920.0, 1080.0), (1080, 1920), (1079, 1919), (3840, 2160), (512, 512)] {
            let frame = try XCTUnwrap(StudioVideoCamera.Framing(width: width, height: height))
            XCTAssertEqual(frame.outputWidth, Int(width) - Int(width) % 2)
            XCTAssertEqual(frame.outputHeight, Int(height) - Int(height) % 2)
            for fraction in [0.0, 0.35, 1.0] {
                let placement = frame.placement(.dollyIn, strength: .subtle, fraction: fraction)
                XCTAssertLessThanOrEqual(placement.x, 1e-9)
                XCTAssertLessThanOrEqual(placement.y, 1e-9)
                XCTAssertEqual(placement.x + width * placement.scale / 2, Double(frame.outputWidth) / 2, accuracy: 1e-9)
                XCTAssertEqual(placement.y + height * placement.scale / 2, Double(frame.outputHeight) / 2, accuracy: 1e-9)
            }
        }
    }

    func testStudioCameraRejectsInvalidSizesAndClampsProgress() throws {
        for (width, height) in [(Double.infinity, 1080.0), (0, 1080), (1080, .nan), (8192, 8192)] {
            XCTAssertNil(StudioVideoCamera.Framing(width: width, height: height))
        }
        let frame = try XCTUnwrap(StudioVideoCamera.Framing(width: 1080, height: 1920))
        let start = frame.placement(.dollyIn, strength: .subtle, fraction: 0)
        let end = frame.placement(.dollyIn, strength: .subtle, fraction: 1)
        XCTAssertEqual(frame.placement(.dollyIn, strength: .subtle, fraction: -.infinity), start)
        XCTAssertEqual(frame.placement(.dollyIn, strength: .subtle, fraction: -20), start)
        XCTAssertEqual(frame.placement(.dollyIn, strength: .subtle, fraction: 20), end)
        XCTAssertEqual(end.scale, 1.07, accuracy: 1e-10)
    }
}
