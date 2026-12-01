import Foundation
import CFastWan

public enum FastWanKernelError: Error { case shape, allocation, cancelled }

/// Native reference kernels; usable on iOS, macOS and Linux. These do not
/// load a denoiser or decode video by themselves.
public enum FastWanKernels {
    public static let timesteps: [Int] = [1000, 757, 522]
    public static let trainingSigmas: [Double] = (0..<3).map { fw_dmd_training_sigma(Int32($0)) }

    public static func denoiseStep(noised: [Float], velocity: [Float], noise: [Float]?,
                                    sigma: Double, nextSigma: Double) throws -> [Float] {
        guard !noised.isEmpty, velocity.count == noised.count,
              nextSigma == 0 || noise?.count == noised.count else { throw FastWanKernelError.shape }
        var result = [Float](repeating: 0, count: noised.count)
        let code = noised.withUnsafeBufferPointer { xt in velocity.withUnsafeBufferPointer { prediction in
            result.withUnsafeMutableBufferPointer { output in
                if let noise {
                    return noise.withUnsafeBufferPointer { fresh in
                        fw_dmd_step(xt.baseAddress, prediction.baseAddress, fresh.baseAddress, output.baseAddress, noised.count, sigma, nextSigma)
                    }
                }
                return fw_dmd_step(xt.baseAddress, prediction.baseAddress, nil, output.baseAddress, noised.count, sigma, nextSigma)
            }
        } }
        try check(code)
        return result
    }

    public static func attention(query: [Float], key: [Float], value: [Float], gate: [Float],
                                 time: Int, height: Int, width: Int, heads: Int, dimension: Int,
                                 sparsity: Double = 0.8) throws -> [Float] {
        guard (1...128).contains(time), (1...128).contains(height), (1...128).contains(width),
              (1...64).contains(heads), (1...256).contains(dimension) else { throw FastWanKernelError.shape }
        let count = time * height * width * heads * dimension
        guard query.count == count, key.count == count, value.count == count, gate.count == count else { throw FastWanKernelError.shape }
        var result = [Float](repeating: 0, count: count)
        let code = query.withUnsafeBufferPointer { q in key.withUnsafeBufferPointer { k in
            value.withUnsafeBufferPointer { v in gate.withUnsafeBufferPointer { g in
                result.withUnsafeMutableBufferPointer { out in
                    fw_vsa(q.baseAddress, k.baseAddress, v.baseAddress, g.baseAddress, out.baseAddress,
                        Int32(time), Int32(height), Int32(width), Int32(heads), Int32(dimension), sparsity, nil, nil)
                }
            } }
        } }
        try check(code)
        return result
    }
    private static func check(_ code: Int32) throws {
        switch code { case 0: return; case 2: throw FastWanKernelError.allocation
        case 3: throw FastWanKernelError.cancelled; default: throw FastWanKernelError.shape }
    }
}
