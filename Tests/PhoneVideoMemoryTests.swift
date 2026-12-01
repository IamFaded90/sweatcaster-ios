import XCTest
@testable import SweatCaster

final class PhoneVideoMemoryTests: XCTestCase {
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
}
