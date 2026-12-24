import Foundation
extension LocalWhisperEngine {
    // Mono Float PCM at 16 kHz. Preview only, never append to the final transcript.
    public static func preview(samples: [Float], modelPath: String, language: String, cancellation: Cancellation) -> [Segment]? {
        guard samples.count >= 16000, !cancellation.isCancelled else { return nil }
        return samples.withUnsafeBufferPointer { pcm in
            let count = min(pcm.count, 80000)
            guard let start = pcm.baseAddress?.advanced(by: pcm.count - count) else { return nil }
            return transcribeSegments(modelPath: modelPath, samples: start, count: Int32(count),
                                      language: language, timestamped: false, cancellation: cancellation)
        }
    }
}
