import AVFAudio
import Foundation
import OfflineSongRuntime
import FadedAIWhisperRuntime

/// Only explicit, direct files from personal storage. Never follow redirects to a
/// sign-in, a streaming service or a different host. Signed links stay in memory.
enum SongOwnedAudio {
    static let supportedStores = ["storage.googleapis.com", "s3.amazonaws.com", "blob.core.windows.net", "dropboxusercontent.com"]
    static func linkHelp(_ raw: String) -> String? {
        guard !raw.isEmpty else { return nil }
        guard let host = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased()
            else { return "Indsæt et direkte HTTPS-link, eller vælg filen på telefonen." }
        if host == "dropbox.com" || host.hasSuffix(".dropbox.com") {
            return "Det er et Dropbox-delingslink. Gem lydfilen i Filer, og vælg den ovenfor."
        }
        if host.hasSuffix(".amazonaws.com") && host != "s3.amazonaws.com" && !host.hasSuffix(".s3.amazonaws.com") {
            return "Kun S3-links på s3.amazonaws.com og dets underdomæner virker. Gem i stedet filen på telefonen."
        }
        guard supportedStores.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else {
            return "Denne tjeneste understøttes ikke. Vælg en lydfil på telefonen."
        }
        return directFile(raw) == nil ? "Brug et direkte HTTPS-link uden login til en MP3-, WAV-, FLAC-, AAC- eller M4A-fil." : nil
    }

    static func directFile(_ raw: String) -> URL? {
        guard raw.count <= 8192, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.fragment == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased(),
              ["mp3", "wav", "m4a", "flac", "aac"].contains(url.pathExtension.lowercased()) else { return nil }
        return supportedStores.contains(where: { host == $0 || host.hasSuffix("." + $0) }) ? url : nil
    }

    static func download(_ url: URL) async throws -> URL {
        guard directFile(url.absoluteString) != nil else { throw URLError(.badURL) }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        let limit = 36_000_000
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= Int64(limit),
              response.mimeType?.hasPrefix("audio/") == true || response.mimeType == "application/octet-stream"
        else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            if data.count.isMultiple(of: 65_536) { try Task.checkCancellation() }
            data.append(byte)
        }
        try Task.checkCancellation()
        guard !data.isEmpty else { throw URLError(.zeroByteResource) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(url.pathExtension.lowercased())
        try data.write(to: file, options: .atomic)
        return file
    }
}

enum SongReferenceAudio {
    /// Read the selected, owned reference in small chunks before loading ACE.
    /// Whisper supplies an editable draft, never a guaranteed lyric transcript.
    @MainActor static func transcribeLyrics(_ url: URL, language: String) async throws -> String {
        guard let model = AgentWhisper.availableModels(for: language).first else { throw APIError.storage }
        await AgentVoiceDownload.releaseSynthesisResources()
        let cancel = LocalWhisperEngine.Cancellation()
        return try await LocalCompute.run(minimumMiB: model.minimumMemoryMiB) {
            let work = Task.detached(priority: .userInitiated) {
                let reader = try AVAudioFile(forReading: url)
                let input = reader.processingFormat
                guard input.sampleRate.isFinite, input.sampleRate > 0,
                      let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else { throw APIError.malformed }
                let end = min(reader.length, AVAudioFramePosition(input.sampleRate * 180))
                var result: [String] = []
                while reader.framePosition < end {
                    try Task.checkCancellation(); try cancel.checkCancellation()
                    let count = AVAudioFrameCount(min(end - reader.framePosition, AVAudioFramePosition(input.sampleRate * 30)))
                    guard let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: count),
                          let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 480_064),
                          let converter = AVAudioConverter(from: input, to: target) else { throw APIError.malformed }
                    try reader.read(into: source, frameCount: count)
                    guard source.frameLength > 0 else { break }
                    var supplied = false
                    var error: NSError?
                    let state = converter.convert(to: converted, error: &error) { _, status in
                        if supplied { status.pointee = .endOfStream; return nil }
                        supplied = true; status.pointee = .haveData; return source
                    }
                    if let error { throw error }
                    guard state != .error, converted.frameLength > 0, let samples = converted.floatChannelData?[0] else { throw APIError.malformed }
                    if !AgentWhisper.hasMicrophoneSignal(UnsafeBufferPointer(start: samples, count: Int(converted.frameLength))) { continue }
                    let spans = withExtendedLifetime(converted) {
                        LocalWhisperEngine.transcribeSegments(modelPath: model.file.path, samples: samples,
                            count: Int32(converted.frameLength), language: AgentWhisper.languageCode(language),
                            timestamped: model != .danish, cancellation: cancel)
                    }
                    try cancel.checkCancellation()
                    guard let spans else { throw AgentWhisper.Failure.inference }
                    result.append(spans.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines))
                }
                let text = result.filter { !$0.isEmpty }.joined(separator: "\n")
                guard !text.isEmpty, text.count <= 6_000 else { throw APIError.malformed }
                return text
            }
            return try await withTaskCancellationHandler { try await work.value } onCancel: { cancel.cancel(); work.cancel() }
        }
    }

    static var phoneDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "FadedAI/SongReferences", directoryHint: .isDirectory)
    }

    static func importPhone(_ source: URL, voice: Bool) async throws -> (url: URL, seconds: Double) {
        try await PhoneSongEngine.importReference(source, into: phoneDirectory, maximumSeconds: voice ? 30 : 180)
    }

    /// Only discard copies made by importPhone, never a library track or a
    /// source selected in Files or the workbench.
    static func discardPhoneCopy(_ url: URL?) {
        guard let url, url.isFileURL,
              url.deletingLastPathComponent().standardizedFileURL == phoneDirectory.standardizedFileURL,
              url.pathExtension == "wav", url.lastPathComponent.hasPrefix("ace-reference-"),
              UUID(uuidString: String(url.deletingPathExtension().lastPathComponent.dropFirst(14))) != nil else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// A bounded PCM reference, never a complete copied listening library.
    static func prepare(_ url: URL, seconds: Double = 30) async throws -> Data {
        let work = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let source = try AVAudioFile(forReading: url)
            let input = source.processingFormat
            guard seconds.isFinite, (1...180).contains(seconds), (8_000...192_000).contains(input.sampleRate),
                  (1...2).contains(input.channelCount), source.length > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 4096),
                  let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 2, interleaved: true),
                  let converter = AVAudioConverter(from: input, to: target),
                  let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 4096)
            else { throw CocoaError(.fileReadCorruptFile) }
            let end = min(source.length, AVAudioFramePosition(input.sampleRate * seconds))
            let targetFrames = AVAudioFramePosition(Double(end) / input.sampleRate * 44_100)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            defer { try? FileManager.default.removeItem(at: file) }
            var output: AVAudioFile? = try AVAudioFile(forWriting: file, settings: target.settings,
                commonFormat: .pcmFormatInt16, interleaved: true)
            var written: AVAudioFramePosition = 0, stalled = 0
            while written < targetFrames {
                try Task.checkCancellation()
                var conversionError: NSError?
                var readError: Error?
                let result = converter.convert(to: converted, error: &conversionError) { requested, status in
                    guard source.framePosition < end else { status.pointee = .endOfStream; return nil }
                    do {
                        let count = AVAudioFrameCount(min(4096, Int64(requested), end - source.framePosition))
                        try source.read(into: buffer, frameCount: count)
                        guard buffer.frameLength > 0 else { status.pointee = .endOfStream; return nil }
                        status.pointee = .haveData; return buffer
                    } catch { readError = error; status.pointee = .endOfStream; return nil }
                }
                if let readError { throw readError }
                if let conversionError { throw conversionError }
                guard result != .error else { throw CocoaError(.fileReadCorruptFile) }
                converted.frameLength = min(converted.frameLength, AVAudioFrameCount(targetFrames - written))
                if converted.frameLength > 0 {
                    try output?.write(from: converted); written += Int64(converted.frameLength); stalled = 0
                } else { stalled += 1 }
                if result == .endOfStream { break }
                guard stalled < 8 else { throw CocoaError(.fileReadCorruptFile) }
            }
            guard written > 0, targetFrames - written <= 2048 else { throw CocoaError(.fileReadCorruptFile) }
            output = nil
            try Task.checkCancellation()
            return try Data(contentsOf: file)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }
}
