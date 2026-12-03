// iPhone audio loader for the song-reference pipeline. PC reference conversion
// remains independent; this path still needs real-device testing.
#if canImport(AVFAudio)
import Foundation
import AVFAudio

enum ACEReferenceAudioLoader {
    struct Prepared {
        /// Caller owns this unique scratch file and must remove it after use.
        let url: URL
        let info: ACEReferencePCMResult
    }

    enum Failure: LocalizedError {
        case unsupportedInput, conversion, outputBuffer, invalidCopy
        var errorDescription: String? {
            switch self {
            case .unsupportedInput: return "Vælg en læsbar lydfil med én eller to kanaler."
            case .conversion: return "Lydfilen kunne ikke omdannes til 48 kHz stereo."
            case .outputBuffer: return "Der var ikke plads til lydudsnittet."
            case .invalidCopy: return "Appens lydkopi kunne ikke læses. Vælg lydfilen igen; originalen er ikke ændret."
            }
        }
    }

    /// Create a temporary 48 kHz stereo float WAV, padded to a whole ACE hop.
    /// Conversion is block-based; no complete recording is held in memory.
    /// This path requires Apple-platform compilation and real-device testing.
    static func prepare(_ sourceURL: URL, in scratchDirectory: URL,
                        maxSeconds: Double = 30) async throws -> Prepared {
        let worker = Task.detached(priority: .userInitiated) {
            try coordinatedConvert(sourceURL, in: scratchDirectory, maxSeconds: maxSeconds)
        }
        return try await withTaskCancellationHandler {
            let prepared = try await worker.value
            do {
                try Task.checkCancellation()
                return prepared
            } catch {
                try? FileManager.default.removeItem(at: prepared.url)
                throw error
            }
        } onCancel: {
            worker.cancel()
        }
    }

    private static func coordinatedConvert(_ sourceURL: URL, in scratchDirectory: URL,
                                          maxSeconds: Double) throws -> Prepared {
        try Task.checkCancellation()
        guard sourceURL.isFileURL else { throw Failure.unsupportedInput }
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
        // A Files picker can return an iCloud/file-provider URL. Keep the read
        // coordinated until the bounded, owned copy has been finalized.
        var coordinationError: NSError?
        var result: Result<Prepared, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: sourceURL, options: .withoutChanges,
                                                        error: &coordinationError) { readableURL in
            result = Result {
                try ACEReferenceContainer.withReadableURL(readableURL, in: scratchDirectory) { audioURL in
                    try convert(audioURL, in: scratchDirectory, maxSeconds: maxSeconds)
                }
            }
        }
        if let coordinationError {
            if let result, case .success(let prepared) = result { try? FileManager.default.removeItem(at: prepared.url) }
            throw coordinationError
        }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    private static func convert(_ sourceURL: URL, in scratchDirectory: URL,
                                maxSeconds: Double) throws -> Prepared {
        try Task.checkCancellation()
        var frames = try ACEReferencePCM(maxSeconds: maxSeconds)
        let source = try AVAudioFile(forReading: sourceURL, commonFormat: .pcmFormatFloat32, interleaved: false)
        let input = source.processingFormat
        guard source.length > 0, input.sampleRate.isFinite, input.sampleRate > 0,
              (1...2).contains(input.channelCount),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                         channels: 2, interleaved: false),
              let diskFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                             channels: 2, interleaved: true) else { throw Failure.unsupportedInput }

        let manager = FileManager.default
        try manager.createDirectory(at: scratchDirectory, withIntermediateDirectories: true)
        let output = scratchDirectory.appendingPathComponent("ace-reference-" + UUID().uuidString + ".wav")
        guard !manager.fileExists(atPath: output.path) else { throw Failure.outputBuffer }
        var keep = false
        defer { if !keep { try? manager.removeItem(at: output) } }
        // WAV stores interleaved frames. The converter/MLX buffers remain
        // planar; AVAudioFile handles the difference between disk and buffers.
        var writer: AVAudioFile? = try AVAudioFile(forWriting: output, settings: diskFormat.settings,
                                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        defer {
            if #available(iOS 18, macOS 15, *) { writer?.close() }
            writer = nil
        }
        #if os(iOS)
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: output.path)
        #endif

        func write(_ left: [Float], _ right: [Float]) throws {
            try Task.checkCancellation()
            guard left.count == right.count, let buffer = AVAudioPCMBuffer(pcmFormat: target,
                    frameCapacity: AVAudioFrameCount(left.count)),
                  let channels = buffer.floatChannelData else { throw Failure.outputBuffer }
            buffer.frameLength = AVAudioFrameCount(left.count)
            left.withUnsafeBufferPointer { if let base = $0.baseAddress { channels[0].update(from: base, count: left.count) } }
            right.withUnsafeBufferPointer { if let base = $0.baseAddress { channels[1].update(from: base, count: right.count) } }
            guard let writer else { throw Failure.outputBuffer }
            try writer.write(from: buffer)
        }

        // A prepared reference already decodes to the requested format. In
        // particular the second import must not ask Core Audio to convert a
        // 48 kHz stereo float stream to itself.
        let nativeFormat = input.sampleRate == target.sampleRate && input.channelCount == target.channelCount
        let converter = nativeFormat ? nil : AVAudioConverter(from: input, to: target)
        guard nativeFormat || converter != nil,
              let readBuffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 8_192),
              let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 8_192) else { throw Failure.conversion }

        func readInput(_ requested: AVAudioFrameCount) throws -> Bool {
            let remaining = source.length - source.framePosition
            guard remaining > 0 else { return false }
            let count = min(Int64(min(max(1, requested), readBuffer.frameCapacity)), remaining)
            try source.read(into: readBuffer, frameCount: AVAudioFrameCount(count))
            return readBuffer.frameLength > 0
        }

        var inputError: Error?
        var emptyOutputs = 0
        while frames.hasCapacity {
            try Task.checkCancellation()
            let block: AVAudioPCMBuffer
            var finished = false
            if let converter {
                var conversionError: NSError?
                let state = converter.convert(to: converted, error: &conversionError) { requested, status in
                    do {
                        if !Task.isCancelled, inputError == nil, try readInput(requested) {
                            status.pointee = .haveData
                            return readBuffer
                        }
                    } catch {
                        inputError = error
                    }
                    status.pointee = .endOfStream
                    return nil
                }
                try Task.checkCancellation()
                if let inputError { throw inputError }
                if let conversionError { throw conversionError }
                guard state != .error else { throw Failure.conversion }
                finished = state == .endOfStream
                block = converted
            } else {
                guard try readInput(readBuffer.frameCapacity) else { break }
                block = readBuffer
            }
            let count = Int(block.frameLength)
            if count > 0 {
                guard let channels = block.floatChannelData else { throw Failure.outputBuffer }
                let left = Array(UnsafeBufferPointer(start: channels[0], count: count))
                let right = Array(UnsafeBufferPointer(start: channels[1], count: count))
                try frames.append(left: left, right: right, emit: write)
                emptyOutputs = 0
            } else {
                emptyOutputs += 1
            }
            if finished { break }
            // Avoid an infinite loop if a decoder repeatedly produces no output.
            if emptyOutputs > 2 { throw Failure.conversion }
        }
        let info = try frames.finish(emit: write)
        // Explicitly finalize the header; ARC/autorelease timing must not
        // decide whether the next reader sees a complete WAV.
        if #available(iOS 18, macOS 15, *) { writer?.close() }
        writer = nil
        do {
            let check = try AVAudioFile(forReading: output)
            guard check.length == AVAudioFramePosition(info.alignedFrames),
                  check.processingFormat.sampleRate == 48_000,
                  check.processingFormat.channelCount == 2,
                  let tail = AVAudioPCMBuffer(pcmFormat: check.processingFormat, frameCapacity: 1) else {
                throw Failure.invalidCopy
            }
            check.framePosition = check.length - 1
            try check.read(into: tail, frameCount: 1)
            guard tail.frameLength == 1 else { throw Failure.invalidCopy }
        } catch { throw Failure.invalidCopy }
        try Task.checkCancellation()
        keep = true
        return Prepared(url: output, info: info)
    }
}
#endif
