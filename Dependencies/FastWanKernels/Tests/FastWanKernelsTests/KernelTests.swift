import XCTest
@testable import FastWanKernels

final class KernelTests: XCTestCase {
    func testDMDKeepsModelTimestepsSeparateFromShiftedTrainingNoise() {
        // Generated with the pinned FastVideo scheduler's float32 shift=8
        // table and nearest-timestep lookup, rather than t/1000.
        XCTAssertEqual(FastWanKernels.timesteps, [1000, 757, 522])
        XCTAssertEqual(FastWanKernels.trainingSigmas, [1, 0.7567567229270935, 0.52173912525177])
        XCTAssertNotEqual(FastWanKernels.trainingSigmas[1], 0.757)
    }
    func testDMDUsesFreshNoiseAndReturnsCleanFinalPrediction() throws {
        let next = try FastWanKernels.denoiseStep(noised: [2, 4], velocity: [1, 2], noise: [-1, 1], sigma: 1, nextSigma: 0.757)
        XCTAssertEqual(next[0], -0.514, accuracy: 1e-6)
        XCTAssertEqual(next[1], 1.243, accuracy: 1e-6)
        let final = try FastWanKernels.denoiseStep(noised: [2, 4], velocity: [1, 2], noise: nil, sigma: 0.522, nextSigma: 0)
        XCTAssertEqual(final[0], 1.478, accuracy: 1e-6)
        XCTAssertEqual(final[1], 2.956, accuracy: 1e-6)
        XCTAssertThrowsError(try FastWanKernels.denoiseStep(noised: [1], velocity: [1], noise: nil, sigma: 1, nextSigma: 0.757))
        XCTAssertThrowsError(try FastWanKernels.denoiseStep(noised: [1], velocity: [1], noise: nil, sigma: .nan, nextSigma: 0))
    }
    func testRawGateIsNeitherSigmoidNorReplacementForSparseBranch() throws {
        let result = try FastWanKernels.attention(query: [0, 0], key: [0, 0], value: [2, 4], gate: [-2, 3],
                                                 time: 1, height: 1, width: 2, heads: 1, dimension: 1)
        XCTAssertEqual(result, [-3, 12]) // coarse=3; sparse=3; output=3 + gate*3
    }
    func testEdgeTileMeansExcludePaddingAndHeadsAreIndependent() throws {
        // Five raster tokens -> one four-token tile and one one-token tile.
        // Equal logits, zero query/key: coarse mean is mean(2.5, 10)=6.25,
        // not global mean(1,2,3,4,10)=4. The second head is exactly doubled.
        let values: [Float] = [1, 2, 2, 4, 3, 6, 4, 8, 10, 20]
        let result = try FastWanKernels.attention(query: Array(repeating: 0, count: 10), key: Array(repeating: 0, count: 10),
            value: values, gate: Array(repeating: 1, count: 10), time: 1, height: 1, width: 5, heads: 2, dimension: 1, sparsity: 0)
        for i in stride(from: 0, to: result.count, by: 2) {
            XCTAssertEqual(result[i], 10.25, accuracy: 1e-6)
            XCTAssertEqual(result[i + 1], 20.5, accuracy: 1e-6)
        }
    }
    func testRejectsBadShapesAndSparsity() {
        XCTAssertThrowsError(try FastWanKernels.attention(query: [1], key: [1], value: [1], gate: [1],
            time: 1, height: 1, width: 1, heads: 1, dimension: 1, sparsity: .nan))
        XCTAssertThrowsError(try FastWanKernels.attention(query: [1], key: [1], value: [1], gate: [],
            time: Int.max, height: 1, width: 1, heads: 1, dimension: 1))
    }
}
