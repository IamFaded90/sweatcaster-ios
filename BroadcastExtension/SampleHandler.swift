import CoreImage
import ImageIO
import ReplayKit

final class SampleHandler: RPBroadcastSampleHandler {
    private let context = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let lock = NSLock()
    private var busy = false
    private var ending = false
    private var lastFrame = 0.0
    private var configuration: PhoneBroadcastConfiguration?
    private var upload: URLSessionDataTask?
    private var failures = 0
    private let session = URLSession(configuration: .ephemeral, delegate: RedirectBlock(), delegateQueue: nil)

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        guard let config = PhoneBroadcastConfiguration.read() else {
            finishBroadcastWithError(NSError(domain: "FadedAI", code: 1,
                                            userInfo: [NSLocalizedDescriptionKey: "Åbn skærmdeling hos din agent i FadedAI først."]))
            return
        }
        lock.withLock { configuration = config }
    }

    override func broadcastFinished() {
        let (configuration, upload) = lock.withLock {
            let finished = (self.configuration, self.upload)
            self.configuration = nil
            self.upload = nil
            ending = true
            return finished
        }
        upload?.cancel()
        if let configuration {
            var request = URLRequest(url: configuration.endpoint.deletingLastPathComponent().appendingPathComponent("finish"),
                                     cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            request.httpMethod = "PUT"
            request.setValue("Bearer " + configuration.token, forHTTPHeaderField: "Authorization")
            session.dataTask(with: request).resume()
        }
        session.finishTasksAndInvalidate()
        if let configuration, PhoneBroadcastConfiguration.read()?.id == configuration.id { PhoneBroadcastConfiguration.clear() }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let config = lock.withLock { () -> PhoneBroadcastConfiguration? in
            guard !ending, !busy, now - lastFrame >= 2, let configuration else { return nil }
            busy = true
            lastFrame = now
            return configuration
        }
        guard let config else { return }
        guard let active = PhoneBroadcastConfiguration.read(), active.id == config.id else {
            let notify = lock.withLock {
                guard !ending else { return false }
                ending = true
                busy = false
                return true
            }
            if notify { finish(code: 2, message: "Skærmdelingen er afsluttet.") }
            return
        }
        guard !active.paused else { releaseFrame(); return }
        autoreleasepool {
            guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { releaseFrame(); return }
            var image = CIImage(cvPixelBuffer: buffer)
            if let orientation = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber {
                image = image.oriented(forExifOrientation: orientation.int32Value)
            }
            let longestEdge = max(image.extent.width, image.extent.height)
            guard longestEdge.isFinite, longestEdge > 0 else { releaseFrame(); return }
            let factor = min(1, 1280 / longestEdge)
            image = image.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
            guard let jpeg = context.jpegRepresentation(of: image, colorSpace: colorSpace,
                                                         options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.65]),
                  jpeg.count < 600_000 else { releaseFrame(); return }
            var request = URLRequest(url: config.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            request.httpMethod = "PUT"
            request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer " + config.token, forHTTPHeaderField: "Authorization")
            request.httpBody = jpeg
            lock.withLock {
                guard !ending, configuration?.id == config.id else { return }
                upload = session.dataTask(with: request) { [weak self] _, response, error in
                    self?.uploadCompleted(status: (response as? HTTPURLResponse)?.statusCode, failed: error != nil)
                }
                upload?.resume()
            }
        }
    }

    private func uploadCompleted(status: Int?, failed: Bool) {
        let error = lock.withLock { () -> (Int, String)? in
            guard !ending else { return nil }
            upload = nil
            busy = false
            if status == 401 || status == 409 {
                ending = true
                return (3, "Åbn en ny skærmdeling i FadedAI.")
            }
            failures = failed || status != 200 ? failures + 1 : 0
            guard failures >= 8 else { return nil }
            ending = true
            return (4, "Forbindelsen til PC’en blev afbrudt.")
        }
        if let (code, message) = error { finish(code: code, message: message) }
    }

    private func finish(code: Int, message: String) {
        finishBroadcastWithError(NSError(domain: "FadedAI", code: code, userInfo: [NSLocalizedDescriptionKey: message]))
    }

    private func releaseFrame() { lock.withLock { busy = false } }
}

private final class RedirectBlock: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
