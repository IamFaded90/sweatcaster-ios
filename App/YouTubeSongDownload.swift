import Foundation
import YouTubeKit

/// One local extractor for playback, library downloads and the audio workbench.
/// The video object is retained by the caller if it also needs optional metadata.
enum YouTubeAudio {
    static func stream(from video: YouTube,
                       status: @escaping @Sendable (String) -> Void = { _ in }) async throws -> YouTubeKit.Stream {
        status("Henter afspilningsoplysninger fra YouTube…")
        let streams: [YouTubeKit.Stream]
        do { streams = try await video.streams }
        catch {
            if Task.isCancelled { throw CancellationError() }
            AppDiagnostics.record(error)
            throw normalized(error)
        }
        try Task.checkCancellation()
        guard let stream = streams.filterAudioOnly()
            .filter({ ($0.fileExtension == .m4a || $0.fileExtension == .mp4) && YouTubeSongDownload.allowedStream($0.url) })
            .highestAudioBitrateStream() else { throw YouTubeSongLink.Failure.unavailable }
        // Requesting the URL before this time can invalidate it permanently.
        let wait = stream.availableAt.timeIntervalSinceNow
        guard wait.isFinite, wait <= 120 else { throw YouTubeSongLink.Failure.unavailable }
        if wait > 0 { status("Venter på, at YouTube gør lyden klar…") }
        try await stream.waitUntilAvailable()
        try Task.checkCancellation()
        return stream
    }

    static func normalized(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if error is SignatureSolverError || error is DecodingError { return YouTubeSongLink.Failure.extractorChanged }
        if let failure = error as? YouTubeKitError {
            switch failure {
            case .htmlParseError, .extractError, .regexMatchError:
                return YouTubeSongLink.Failure.extractorChanged
            case .videoPrivate, .membersOnly, .videoAgeRestricted:
                return YouTubeSongLink.Failure.restricted
            default: return YouTubeSongLink.Failure.unavailable
            }
        }
        if error is URLError { return error }
        return YouTubeSongLink.Failure.unavailable
    }
}

enum YouTubeSongDownload {
    struct Result: Sendable { let file: URL; let title: String }
    static func download(_ link: YouTubeSongLink, into directory: URL,
                         status: @escaping @Sendable (String) -> Void = { _ in },
                         progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> Result {
        let video = YouTube(videoID: link.videoID, methods: [.local])
        let stream = try await YouTubeAudio.stream(from: video, status: status)
        // Metadata is optional; a missing title must not discard working audio.
        let title = (try? await video.metadata)?.title ?? "YouTube · \(link.videoID)"
        try Task.checkCancellation()
        status("Henter lyden…")
        let file = directory.appendingPathComponent("source.m4a")
        try await downloadAudio(stream.url, to: file, progress: progress)
        return Result(file: file, title: String(title.prefix(100)))
    }
    static func downloadAudio(_ url: URL, to file: URL, maximumBytes: Int64? = 100_000_000, minimumBytes: Int = 45,
                              progress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }) async throws {
        guard allowedStream(url) else { throw YouTubeSongLink.Failure.unavailable }
        try await AudioLinkTransfer(maximumBytes: maximumBytes, minimumBytes: minimumBytes).download(url, to: file, progress: progress)
        try Task.checkCancellation()
    }
    static func allowedStream(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, let host = url.host?.lowercased() else { return false }
        return host == "googlevideo.com" || host.hasSuffix(".googlevideo.com") || host == "youtube.com" || host.hasSuffix(".youtube.com")
    }
}

/// URLSession writes to disk, with a hard size limit and exactly one completion even during cancellation.
private final class AudioLinkTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var continuation: CheckedContinuation<Void, Error>?
    private var session: URLSession?
    private var output: URL?
    private var report: (@Sendable (Int64, Int64) -> Void)?
    private let maximumBytes: Int64?
    private let minimumBytes: Int

    init(maximumBytes: Int64?, minimumBytes: Int) {
        self.maximumBytes = maximumBytes
        self.minimumBytes = minimumBytes
    }

    func download(_ url: URL, to output: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                guard !cancelled else { lock.unlock(); continuation.resume(throwing: CancellationError()); return }
                self.continuation = continuation; self.output = output; report = progress
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = maximumBytes == nil ? 90 : 30
                if maximumBytes != nil { config.timeoutIntervalForResource = 300 }
                config.urlCache = nil
                let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
                self.session = session
                session.downloadTask(with: url).resume()
                lock.unlock()
            }
        } onCancel: { self.cancel() }
    }
    private func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
        finish(.failure(CancellationError()))
    }
    private func finish(_ result: Swift.Result<Void, Error>, downloaded: URL? = nil) {
        lock.lock()
        guard let pending = continuation else { lock.unlock(); return }
        let active = session
        var outcome = result
        if cancelled {
            outcome = .failure(CancellationError())
        } else if let downloaded {
            do {
                guard let output else { throw YouTubeSongLink.Failure.invalidAudio }
                try FileManager.default.moveItem(at: downloaded, to: output)
            } catch { outcome = .failure(error) }
        }
        continuation = nil; session = nil; output = nil; report = nil
        lock.unlock()
        active?.invalidateAndCancel()
        pending.resume(with: outcome)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(YouTubeSongDownload.allowedStream) == true ? request : nil)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if let maximumBytes, totalBytesWritten > maximumBytes || totalBytesExpectedToWrite > maximumBytes {
            finish(.failure(YouTubeSongLink.Failure.tooLarge)); return
        }
        lock.lock(); let notify = cancelled ? nil : report; lock.unlock()
        notify?(totalBytesWritten, totalBytesExpectedToWrite)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200,
                  let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize, size >= minimumBytes
            else { throw YouTubeSongLink.Failure.invalidAudio }
            if let maximumBytes, size > maximumBytes { throw YouTubeSongLink.Failure.tooLarge }
            // Moving the result and retiring the continuation must order
            // together; the canceled caller may clean its scratch path.
            finish(.success(()), downloaded: location)
        } catch { finish(.failure(error)) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
