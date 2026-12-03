import AVFAudio
import Foundation

public enum WorkbenchError: LocalizedError {
    case unavailable, invalidAudio, renderFailed
    public var errorDescription: String? {
        switch self {
        case .unavailable: "Demucs skal prøves på en rigtig iPhone; denne simulator understøttes ikke."
        case .invalidAudio: "Vælg et gyldigt lyduddrag på højst tre minutter."
        case .renderFailed: "Lydbehandlingen kunne ikke færdiggøres. Originalen er bevaret."
        }
    }
}

public enum WorkbenchAudio {
    static func format() -> AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)! }
    static func makeWriter(at url: URL) throws -> AVAudioFile {
        guard let disk = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100,
                                       channels: 2, interleaved: true) else { throw WorkbenchError.invalidAudio }
        return try AVAudioFile(forWriting: url, settings: disk.settings,
                               commonFormat: .pcmFormatFloat32, interleaved: false)
    }
    static func detached<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let result = try body()
            try Task.checkCancellation()
            return result
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
    /// Read bounded overlapping windows, shifting their position to change
    /// duration while retaining the original sample rate and stereo phase.
    public static func tempo(_ input: URL, rate: Double, to output: URL,
                             progress: @escaping @Sendable (Double) -> Void) async throws {
        try await detached {
            guard rate.isFinite, (0.8...1.4).contains(rate) else { throw WorkbenchError.invalidAudio }
            let file = try AVAudioFile(forReading: input)
            let total = AVAudioFramePosition((Double(file.length) / rate).rounded())
            guard file.processingFormat.sampleRate == 44_100, file.processingFormat.channelCount == 2,
                  total > 0, total <= 44_100 * 180 else { throw WorkbenchError.invalidAudio }
            let hop = StereoTempo.hop, radius = StereoTempo.radius
            let capacity = AVAudioFrameCount(2 * (hop + radius))
            guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity),
                  let outputBuffer = AVAudioPCMBuffer(pcmFormat: format(), frameCapacity: AVAudioFrameCount(hop)),
                  let inputChannels = inputBuffer.floatChannelData, let outputChannels = outputBuffer.floatChannelData
            else { throw WorkbenchError.renderFailed }
            let writer = try makeWriter(at: output)
            var stretch = StereoTempo()
            let frames = Int(file.length)
            for offset in stride(from: 0, to: Int(total), by: hop) {
                try Task.checkCancellation()
                let count = min(hop, Int(total) - offset)
                let nominal = min(Int((Double(offset) * rate).rounded()), max(0, frames - count))
                let first = max(0, nominal - radius)
                let last = min(nominal + radius, max(0, frames - count))
                let available = min(frames - first, last - first + count + hop)
                file.framePosition = AVAudioFramePosition(first)
                try file.read(into: inputBuffer, frameCount: AVAudioFrameCount(available))
                guard Int(inputBuffer.frameLength) == available else { throw WorkbenchError.renderFailed }
                // Only sub-hop clips slowed beyond their original frame count need end padding.
                let padding = max(0, count - available)
                let left = Array(UnsafeBufferPointer(start: inputChannels[0], count: available)) + Array(repeating: Float(0), count: padding)
                let right = Array(UnsafeBufferPointer(start: inputChannels[1], count: available)) + Array(repeating: Float(0), count: padding)
                let block = stretch.render(left: left, right: right, preferred: nominal - first,
                                           lastStart: last - first, count: count)
                outputBuffer.frameLength = AVAudioFrameCount(count)
                block.0.withUnsafeBufferPointer { outputChannels[0].update(from: $0.baseAddress!, count: count) }
                block.1.withUnsafeBufferPointer { outputChannels[1].update(from: $0.baseAddress!, count: count) }
                try writer.write(from: outputBuffer)
                progress(Double(offset + count) / Double(total))
            }
        }
    }
}
