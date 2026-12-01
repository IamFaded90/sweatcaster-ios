import Foundation
import XCTest
@testable import FastWanKernels

final class ReferenceParityTests: XCTestCase {
    func testNativeAttentionMatchesPinnedFastVideoOnRaggedAndLargerTokenGrids() throws {
        for fixture in ["vsa-2", "vsa-4"] {
            let file = try XCTUnwrap(Bundle.module.url(forResource: fixture, withExtension: "bin", subdirectory: "Fixtures"))
            let data = try Data(contentsOf: file)
            let dimensions = data.withUnsafeBytes { raw in
                (0..<5).map { Int(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: Int32.self))) }
            }
            let sparsity = data.withUnsafeBytes { raw in
                Double(bitPattern: UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 20, as: UInt64.self)))
            }
            let count = dimensions.reduce(1, *)
            XCTAssertEqual(data.count, 28 + count * 5 * 4)
            let arrays: [[Float]] = data.withUnsafeBytes { raw in
                (0..<5).map { array in (0..<count).map { element in
                    Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 28 + (array * count + element) * 4, as: UInt32.self)))
                } }
            }
            let result = try FastWanKernels.attention(query: arrays[0], key: arrays[1], value: arrays[2], gate: arrays[3],
                time: dimensions[0], height: dimensions[1], width: dimensions[2], heads: dimensions[3], dimension: dimensions[4],
                sparsity: sparsity)
            let maximum = zip(result, arrays[4]).map { abs($0 - $1) }.max() ?? .infinity
            XCTAssertTrue(result.allSatisfy(\.isFinite))
            XCTAssertLessThan(maximum, 3e-5, fixture)
        }
    }
}
