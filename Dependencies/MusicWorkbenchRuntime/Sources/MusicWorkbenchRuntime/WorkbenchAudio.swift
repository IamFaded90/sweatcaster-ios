import AudioKit
import AVFoundation
import Foundation

public enum WorkbenchAudio {
    private static func format() -> AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)! }
    private static func makeWriter(at url: URL) throws -> AVAudioFile {
        guard let disk = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100,
                                       channels: 2, interleaved: true) else { throw WorkbenchError.invalidAudio }
        return try AVAudioFile(forWriting: url, settings: disk.settings,
                               commonFormat: .pcmFormatFloat32, interleaved: false)
    }
    private static func detached<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let result = try body()
            try Task.checkCancellation()
            return result
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
    public static func duration(_ url: URL) async throws -> Double {
        try await detached {
            let source = try AVAudioFile(forReading: url)
            let duration = Double(source.length) / source.processingFormat.sampleRate
            guard duration.isFinite, duration > 1, duration <= 901 else { throw WorkbenchError.invalidAudio }
            return duration
        }
    }
    /// Sample conversion is streamed; the downloaded song is never loaded whole into memory.
    public static func excerpt(_ url: URL, start: Double, seconds: Double, to output: URL) async throws -> Double {
        try await detached {
            guard start.isFinite, seconds.isFinite, start >= 0, (1...180).contains(seconds) else { throw WorkbenchError.invalidAudio }
            let source = try AVAudioFile(forReading: url)
            let input = source.processingFormat, target = format()
            guard (1...2).contains(input.channelCount), (8_000...192_000).contains(input.sampleRate),
                  let converter = AVAudioConverter(from: input, to: target),
                  let read = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 8192),
                  let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 4096) else { throw WorkbenchError.invalidAudio }
            guard start <= Double(source.length) / input.sampleRate, source.length <= AVAudioFramePosition(input.sampleRate * 901) else { throw WorkbenchError.invalidAudio }
            let first = min(source.length, AVAudioFramePosition(start * input.sampleRate))
            let end = min(source.length, first + AVAudioFramePosition(seconds * input.sampleRate))
            guard end > first else { throw WorkbenchError.invalidAudio }
            source.framePosition = first
            let expected = AVAudioFramePosition(Double(end - first) / input.sampleRate * 44_100)
            let writer = try makeWriter(at: output)
            var readError: Error?, stalled = 0
            while writer.framePosition < expected {
                try Task.checkCancellation()
                var error: NSError?
                let result = converter.convert(to: converted, error: &error) { requested, status in
                    let count = min(AVAudioFrameCount(max(0, end - source.framePosition)), min(requested, read.frameCapacity))
                    guard count > 0 else { status.pointee = .endOfStream; return nil }
                    do { try source.read(into: read, frameCount: count); status.pointee = .haveData; return read }
                    catch { readError = error; status.pointee = .endOfStream; return nil }
                }
                if let readError { throw readError }
                if let error { throw error }
                guard result != .error else { throw WorkbenchError.invalidAudio }
                converted.frameLength = min(converted.frameLength, AVAudioFrameCount(expected - writer.framePosition))
                if converted.frameLength > 0 { try writer.write(from: converted); stalled = 0 }
                else { stalled += 1 }
                if result == .endOfStream { break }
                guard stalled < 8 else { throw WorkbenchError.invalidAudio }
            }
            guard writer.framePosition > 44_100 else { throw WorkbenchError.invalidAudio }
            return Double(writer.framePosition) / 44_100
        }
    }
    public static func channels(_ url: URL) async throws -> ([Float], [Float]) {
        try await detached {
            let file = try AVAudioFile(forReading: url)
            guard file.processingFormat.sampleRate == 44_100, file.processingFormat.channelCount == 2,
                  file.length > 0, file.length <= 44_100 * 181,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else { throw WorkbenchError.invalidAudio }
            var left = [Float](), right = [Float]()
            left.reserveCapacity(Int(file.length)); right.reserveCapacity(Int(file.length))
            while file.framePosition < file.length {
                try Task.checkCancellation(); try file.read(into: buffer)
                guard buffer.frameLength > 0, let data = buffer.floatChannelData else { throw WorkbenchError.invalidAudio }
                let count = Int(buffer.frameLength)
                left.append(contentsOf: UnsafeBufferPointer(start: data[0], count: count))
                right.append(contentsOf: UnsafeBufferPointer(start: data[1], count: count))
            }
            guard left.allSatisfy(\.isFinite), right.allSatisfy(\.isFinite) else { throw WorkbenchError.invalidAudio }
            return (left, right)
        }
    }
    public static func writeChannels(_ left: [Float], _ right: [Float], to url: URL) async throws {
        try await detached {
            guard left.count == right.count, !left.isEmpty, left.count <= 44_100 * 181,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format(), frameCapacity: 4096), let data = buffer.floatChannelData else { throw WorkbenchError.invalidAudio }
            let file = try makeWriter(at: url)
            for offset in stride(from: 0, to: left.count, by: 4096) {
                try Task.checkCancellation()
                let count = min(4096, left.count - offset)
                buffer.frameLength = AVAudioFrameCount(count)
                for n in 0..<count {
                    guard left[offset+n].isFinite, right[offset+n].isFinite else { throw WorkbenchError.invalidAudio }
                    data[0][n] = left[offset+n]; data[1][n] = right[offset+n]
                }
                try file.write(from: buffer)
            }
        }
    }
    public static func waveform(_ source: URL) async throws -> [Float] {
        try await detached {
            let file = try AVAudioFile(forReading: source)
            guard file.length > 0, file.processingFormat.sampleRate > 0,
                  Double(file.length) / file.processingFormat.sampleRate <= 901,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else { return [] }
            var peaks = Array(repeating: Float(0), count: 120)
            while file.framePosition < file.length {
                try Task.checkCancellation()
                let offset = file.framePosition
                try file.read(into: buffer)
                guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
                for n in 0..<Int(buffer.frameLength) {
                    let index = min(119, Int((offset + Int64(n)) * 120 / file.length))
                    let value = abs(data[0][n])
                    if value.isFinite { peaks[index] = max(peaks[index], value) }
                }
            }
            let peak = max(0.01, peaks.max() ?? 1)
            return peaks.map { $0 / peak }
        }
    }
    /// AudioKit graph, rendered in small blocks with cancellation and bounded context retries.
    /// Change the finished stereo mix once, not each stem independently. At
    /// 100% the caller bypasses this stage entirely to preserve the original.
    public static func tempo(_ input: URL, rate: Double, to output: URL,
                             progress: @escaping @Sendable (Double) -> Void) async throws {
        try await detached {
            guard rate.isFinite, (0.8...1.4).contains(rate) else { throw WorkbenchError.invalidAudio }
            let file = try AVAudioFile(forReading: input)
            let total = AVAudioFramePosition((Double(file.length) / rate).rounded())
            guard file.processingFormat.sampleRate == 44_100, file.processingFormat.channelCount == 2,
                  total > 0, total <= 44_100 * 180 else { throw WorkbenchError.invalidAudio }
            let engine = AVAudioEngine(), player = AVAudioPlayerNode(), pitch = AVAudioUnitTimePitch()
            pitch.rate = Float(rate); pitch.pitch = 0; pitch.overlap = 32
            pitch.auAudioUnit.isRenderingOffline = true
            engine.attach(player); engine.attach(pitch)
            engine.connect(player, to: pitch, format: file.processingFormat)
            engine.connect(pitch, to: engine.mainMixerNode, format: file.processingFormat)
            defer { player.stop(); engine.stop(); engine.disableManualRenderingMode() }
            try engine.enableManualRenderingMode(.offline, format: format(), maximumFrameCount: 4096)
            player.scheduleFile(file, at: nil)
            try engine.start(); player.play()
            let latency = pitch.auAudioUnit.latency
            guard latency.isFinite, (0...2).contains(latency) else { throw WorkbenchError.renderFailed }
            var skip = AVAudioFramePosition((latency * 44_100).rounded())
            let writer = try makeWriter(at: output)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format(), frameCapacity: 4096) else { throw WorkbenchError.renderFailed }
            var retries = 0
            while writer.framePosition < total {
                try Task.checkCancellation()
                let count = AVAudioFrameCount(min(4096, total - writer.framePosition + skip))
                switch try engine.renderOffline(count, to: buffer) {
                case .success:
                    guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { throw WorkbenchError.renderFailed }
                    let omitted = min(skip, Int64(buffer.frameLength))
                    skip -= omitted
                    let kept = Int(buffer.frameLength) - Int(omitted)
                    if omitted > 0, kept > 0 {
                        for channel in 0..<2 { for frame in 0..<kept { channels[channel][frame] = channels[channel][frame + Int(omitted)] } }
                    }
                    buffer.frameLength = AVAudioFrameCount(kept)
                    if kept > 0 { try writer.write(from: buffer) }
                    retries = 0; progress(Double(writer.framePosition) / Double(total))
                case .cannotDoInCurrentContext:
                    retries += 1
                    guard retries < 32 else { throw WorkbenchError.renderFailed }
                default: throw WorkbenchError.renderFailed
                }
            }
        }
    }

    public static func mix(files: [String: URL], gains: [String: Float], bass: Float, warmth: Float,
                           reverb: Float, compress: Bool, seconds: Double, to output: URL,
                           progress: @escaping @Sendable (Double) -> Void) async throws {
        try await detached {
            guard !files.isEmpty, files.count <= 4, (1...180).contains(seconds), seconds.isFinite,
                  gains.values.allSatisfy({ $0.isFinite && (0...1.5).contains($0) }),
                  bass.isFinite, (-6...6).contains(bass), warmth.isFinite, (-4...4).contains(warmth),
                  reverb.isFinite, (0...0.35).contains(reverb) else { throw WorkbenchError.invalidAudio }
            let engine = AudioEngine()
            let mixer = Mixer()
            var players = [AudioKit.AudioPlayer]()
            for key in files.keys.sorted() {
                let player = AudioKit.AudioPlayer()
                try player.load(url: files[key]!, buffered: false)
                player.volume = gains[key] ?? 1
                mixer.addInput(player); players.append(player)
            }
            let low = ParametricEQ(mixer, centerFreq: 100, q: 0.7, gain: bass)
            let warm = ParametricEQ(low, centerFreq: 350, q: 0.6, gain: warmth)
            let compressor = Compressor(warm, threshold: compress ? -18 : 20, headRoom: 6, masterGain: 0)
            // Keep the original timbre. No ambience node, including for old drafts
            // that happened to store a non-zero reverb setting.
            let limiter = PeakLimiter(compressor)
            engine.output = limiter
            let av = engine.avEngine, outputFormat = format()
            defer { players.forEach { $0.stop() }; av.stop(); av.disableManualRenderingMode() }
            try av.enableManualRenderingMode(.offline, format: outputFormat, maximumFrameCount: 4096)
            av.reset(); try av.start(); players.forEach { $0.play() }
            let writer = try makeWriter(at: output)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 4096) else { throw WorkbenchError.renderFailed }
            let total = AVAudioFramePosition(seconds * 44_100)
            var retries = 0
            while writer.framePosition < total {
                try Task.checkCancellation()
                let count = AVAudioFrameCount(min(4096, total - writer.framePosition))
                switch try av.renderOffline(count, to: buffer) {
                case .success:
                    guard buffer.frameLength > 0 else { throw WorkbenchError.renderFailed }
                    try writer.write(from: buffer); retries = 0
                    progress(Double(writer.framePosition) / Double(total))
                case .cannotDoInCurrentContext:
                    retries += 1
                    guard retries < 32 else { throw WorkbenchError.renderFailed }
                default: throw WorkbenchError.renderFailed
                }
            }
        }
    }
}
