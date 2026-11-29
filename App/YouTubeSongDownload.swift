import Foundation
import YouTubeKit

enum YouTubeSongDownload {
    struct Result: Sendable { let file: URL; let title: String }
    static func download(_ link: YouTubeSongLink, into directory: URL,
                         progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> Result {
        let video = YouTube(videoID: link.videoID, methods: [.local])
        let streams = try await video.streams
        try Task.checkCancellation()
        guard let stream = streams.filterAudioOnly().filter({ $0.fileExtension == .m4a || $0.fileExtension == .mp4 }).highestAudioBitrateStream(),
              allowedStream(stream.url) else { throw YouTubeSongLink.Failure.unavailable }
        // Metadata is optional; a missing title must not discard working audio.
        let title = (try? await video.metadata)?.title ?? "YouTube · \(link.videoID)"
        try Task.checkCancellation()
        let file = directory.appendingPathComponent("source.m4a")
        try await AudioLinkTransfer().download(stream.url, to: file, progress: progress)
        return Result(file: file, title: String(title.prefix(100)))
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
    private let limit: Int64 = 100_000_000
    func download(_ url: URL, to output: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                guard !cancelled else { lock.unlock(); continuation.resume(throwing: CancellationError()); return }
                self.continuation = continuation; self.output = output; report = progress
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 300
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
    private func finish(_ result: Swift.Result<Void, Error>) {
        lock.lock()
        let pending = continuation, active = session
        continuation = nil; session = nil
        lock.unlock()
        active?.invalidateAndCancel()
        pending?.resume(with: result)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(YouTubeSongDownload.allowedStream) == true ? request : nil)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= limit, totalBytesExpectedToWrite <= limit else {
            finish(.failure(YouTubeSongLink.Failure.tooLarge)); return
        }
        report?(totalBytesWritten, totalBytesExpectedToWrite)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            try Task.checkCancellation()
            lock.lock(); let stopped = cancelled, destination = output; lock.unlock()
            guard !stopped else { throw CancellationError() }
            guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200,
                  let destination, let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 44, size <= limit else { throw YouTubeSongLink.Failure.invalidAudio }
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch { finish(.failure(error)) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
