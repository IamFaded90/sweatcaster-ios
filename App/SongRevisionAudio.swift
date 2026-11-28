import AVFAudio
import Foundation

enum SongRevisionAudio {
    /// Two bounded streaming passes preserve duration/stereo and avoid clipping or a whole-song RAM copy.
    static func adjust(_ url: URL, edit: SongBassEdit) async throws -> URL {
        let work = Task.detached(priority: .userInitiated) {
            let source = try AVAudioFile(forReading: url)
            let format = source.processingFormat
            guard format.commonFormat == .pcmFormatFloat32, !format.isInterleaved,
                  (1...2).contains(format.channelCount), format.sampleRate.isFinite,
                  (8_000...192_000).contains(format.sampleRate), source.length > 0,
                  Double(source.length) / format.sampleRate <= 181,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096),
                  let diskFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: format.sampleRate,
                      channels: format.channelCount, interleaved: true) else { throw CocoaError(.fileReadCorruptFile) }
            let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            var saved = false
            defer { if !saved { try? FileManager.default.removeItem(at: output) } }
            var peak: Float = 1
            for pass in 0...1 {
                source.framePosition = 0
                var filters = (0..<format.channelCount).map { _ in SongBassEdit.Filter(sampleRate: format.sampleRate, edit: edit) }
                var writer: AVAudioFile? = pass == 1 ? try AVAudioFile(forWriting: output, settings: diskFormat.settings,
                    commonFormat: .pcmFormatFloat32, interleaved: false) : nil
                while source.framePosition < source.length {
                    try Task.checkCancellation()
                    try source.read(into: buffer)
                    guard buffer.frameLength > 0, let samples = buffer.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
                    for channel in 0..<Int(format.channelCount) {
                        for frame in 0..<Int(buffer.frameLength) {
                            let value = filters[channel].sample(samples[channel][frame])
                            guard value.isFinite else { throw CocoaError(.fileReadCorruptFile) }
                            if pass == 0 { peak = max(peak, abs(value)) }
                            else { samples[channel][frame] = value / peak }
                        }
                    }
                    if pass == 1 { try writer?.write(from: buffer) }
                }
                writer = nil
            }
            try Task.checkCancellation()
            saved = true
            return output
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
}
