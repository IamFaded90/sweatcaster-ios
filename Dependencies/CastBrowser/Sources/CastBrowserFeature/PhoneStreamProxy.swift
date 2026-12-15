import Foundation
import Network
import Darwin
import CryptoKit

struct HLSFormats {
    let audioSegmentFormat: Int?
    let videoSegmentFormat: Int?
}

/// Captured once per film. A pending probe or a redirected segment never reads
/// the browser session of a later film.
private struct FilmHeaders: @unchecked Sendable {
    let cookies: [HTTPCookie]
    let userAgent: String
    let referer: String
    let capturedHeadersByURL: [String: [String: String]]
    let allowsCellular: Bool

    init(_ cookies: [HTTPCookie], _ userAgent: String?, _ referer: String?,
         _ headers: [String: [String: String]], allowsCellular: Bool = true) {
        self.cookies = cookies
        self.userAgent = userAgent.flatMap { $0.isEmpty ? nil : $0 } ?? "Mozilla/5.0"
        self.referer = referer ?? ""
        self.capturedHeadersByURL = headers
        self.allowsCellular = allowsCellular
    }

    func request(for url: URL, timeout: TimeInterval = 25) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.allowsCellularAccess = allowsCellular
        request.httpShouldHandleCookies = false
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let pageReferer = referer.isEmpty ? url.absoluteString : referer
        request.setValue(pageReferer, forHTTPHeaderField: "Referer")
        if let page = URL(string: pageReferer), let scheme = page.scheme, let host = page.host {
            request.setValue("\(scheme)://\(host)" + (page.port.map { ":\($0)" } ?? ""), forHTTPHeaderField: "Origin")
        }
        let cookie = cookieHeader(for: url)
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        applyCapturedHeaders(to: &request, for: url)
        return request
    }

    private func applyCapturedHeaders(to request: inout URLRequest, for url: URL) {
        let exact = capturedHeadersByURL[url.absoluteString]
        let sameHost = exact == nil ? capturedHeadersByURL.first(where: {
            guard let original = URL(string: $0.key) else { return false }
            return original.scheme == url.scheme && original.host == url.host && original.port == url.port
        })?.value : nil
        let headers = exact ?? sameHost ?? [:]
        let blocked: Set<String> = ["cookie", "host", "content-length", "connection", "transfer-encoding", "accept-encoding", "range", "if-range"]
        for (name, value) in headers {
            let key = name.lowercased()
            guard !blocked.contains(key), !value.contains("\r"), !value.contains("\n") else { continue }
            request.setValue(value, forHTTPHeaderField: name)
        }
    }

    private func cookieHeader(for url: URL) -> String {
        guard let host = url.host?.lowercased() else { return "" }
        let path = url.path.isEmpty ? "/" : url.path
        return cookies.filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let matchesHost = host == domain || host.hasSuffix("." + domain)
            let matchesPath = path == cookie.path || path.hasPrefix(cookie.path.hasSuffix("/") ? cookie.path : cookie.path + "/")
            let secureOK = !cookie.isSecure || url.scheme?.lowercased() == "https"
            let notExpired = cookie.expiresDate.map { $0 > Date() } ?? true
            return matchesHost && matchesPath && secureOK && notExpired
        }.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }
}

/// Serves media over home Wi-Fi while the iPhone app is awake. All mutable
/// listener, connection and transfer state lives on the relay queue.
final class PhoneStreamProxy: @unchecked Sendable {
    static let shared = PhoneStreamProxy()

    private let queue = DispatchQueue(label: "webcast.phone-stream-proxy")
    private let queueKey = DispatchSpecificKey<Bool>()
    private var listener: NWListener?
    private var upstream: URLSession?
    private var baseURL: URL?
    private var routeKey: SymmetricKey?
    private var sessionHeaders: FilmHeaders?
    private var diagnosticHeaders: FilmHeaders?
    private var transfer: (@Sendable (CastTransferMeter.Event) -> Void)?
    private var connections = [ObjectIdentifier: NWConnection]()
    private var pipes = [ObjectIdentifier: FilmRelayPipe]()
    private var activity: ((String) -> Void)?
    var onActivity: ((String) -> Void)? {
        get { synchronized { activity } }
        set { synchronized { activity = newValue } }
    }

    private init() { queue.setSpecific(key: queueKey, value: true) }

    private func synchronized<T>(_ body: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true { return body() }
        return queue.sync(execute: body)
    }

    func inspectDirect(_ url: URL, isHLS: Bool, cookies: [HTTPCookie], userAgent: String?,
                       referer: String?, headers: [String: [String: String]], completion: @escaping (HLSFormats?) -> Void) {
        let context = FilmHeaders(cookies, userAgent, referer, headers)
        queue.async {
            self.diagnosticHeaders = context
            if isHLS { self.inspectHLS(url, context: context, completion: completion) }
            else { completion(nil) }
        }
    }

    func prepare(cookies: [HTTPCookie], userAgent: String?, referer: String?,
                 capturedHeadersByURL: [String: [String: String]] = [:],
                 onTransfer: @escaping @Sendable (CastTransferMeter.Event) -> Void,
                 completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async {
            self.clearRelay()
            self.routeKey = SymmetricKey(size: .bits256)
            self.transfer = onTransfer
            let configuration = URLSessionConfiguration.ephemeral
            configuration.allowsCellularAccess = !(UserDefaults.standard.object(forKey: "faded.bg.wifiOnly") as? Bool ?? true)
            self.sessionHeaders = FilmHeaders(cookies, userAgent, referer, capturedHeadersByURL,
                                              allowsCellular: configuration.allowsCellularAccess)
            self.diagnosticHeaders = self.sessionHeaders
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.httpShouldSetCookies = false
            let callbacks = OperationQueue()
            callbacks.maxConcurrentOperationCount = 1
            callbacks.underlyingQueue = self.queue
            self.upstream = URLSession(configuration: configuration, delegate: RelayDispatcher(), delegateQueue: callbacks)
            do {
                let parameters = NWParameters.tcp
                parameters.requiredInterfaceType = .wifi
                let listener = try NWListener(using: parameters, on: .any)
                self.listener = listener
                listener.newConnectionHandler = { [weak self, weak listener] connection in
                    guard let self, let listener, self.listener === listener else { connection.cancel(); return }
                    self.accept(connection)
                }
                listener.stateUpdateHandler = { [weak self, weak listener] state in
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready:
                        guard self.baseURL == nil else { return }
                        guard let port = listener.port?.rawValue, let host = self.wifiIPv4(),
                              let base = URL(string: "http://\(host):\(port)/") else {
                            self.clearRelay()
                            completion(.failure(ProxyError.noWiFiAddress))
                            return
                        }
                        self.baseURL = base
                        completion(.success(base))
                    case .failed(let error):
                        let pending = self.baseURL == nil
                        self.clearRelay()
                        if pending { completion(.failure(error)) }
                        else { self.activity?("Filmforbindelsen via iPhone blev afbrudt.") }
                    default: break
                    }
                }
                listener.start(queue: self.queue)
            } catch {
                self.clearRelay()
                completion(.failure(error))
            }
        }
    }

    func stopRelay() {
        queue.async { self.clearRelay() }
    }

    private func clearRelay() {
        listener?.cancel()
        listener = nil
        baseURL = nil
        routeKey = nil
        upstream?.invalidateAndCancel()
        upstream = nil
        transfer = nil
        sessionHeaders = nil
        diagnosticHeaders = nil
        for connection in Array(connections.values) { close(connection) }
    }

    func proxiedURL(for upstream: URL, video: Bool = true) -> URL? {
        synchronized { localURL(for: upstream, video: video).flatMap(URL.init(string:)) }
    }

    // Opaque, authenticated addresses expire with this relay. Unlike a FIFO
    // table they keep early VOD segments seekable after a long playlist load.
    private func localURL(for url: URL, video: Bool) -> String? {
        guard let routeKey, let baseURL, CastRelayHTTP.allowed(url), url.absoluteString.utf8.count <= 16_384 else { return nil }
        var plain = Data([video ? 1 : 0])
        plain.append(contentsOf: url.absoluteString.utf8)
        guard let box = try? AES.GCM.seal(plain, using: routeKey), let data = box.combined else { return nil }
        let token = data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return baseURL.absoluteString + "stream/" + token
    }

    private func target(for path: Substring) -> (URL, Bool)? {
        guard let routeKey, path.hasPrefix("/stream/"), path.utf8.count <= 24_000 else { return nil }
        var token = path.dropFirst(8).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        token += String(repeating: "=", count: (4 - token.utf8.count % 4) % 4)
        guard let bytes = Data(base64Encoded: token),
              let box = try? AES.GCM.SealedBox(combined: bytes),
              let plain = try? AES.GCM.open(box, using: routeKey), let role = plain.first,
              let text = String(data: plain.dropFirst(), encoding: .utf8),
              let url = URL(string: text), CastRelayHTTP.allowed(url) else { return nil }
        return (url, role == 1)
    }

    func inspectHLS(_ url: URL, usingBrowserSession: Bool = true, completion: @escaping (HLSFormats?) -> Void) {
        queue.async {
            self.inspectHLS(url, context: usingBrowserSession ? self.sessionHeaders : nil, completion: completion)
        }
    }

    /// Inspect the master and its referenced audio/video playlists so Cast
    /// receives segment formats that match this stream instead of guesses.
    private func inspectHLS(_ url: URL, context: FilmHeaders?, completion: @escaping (HLSFormats?) -> Void) {
        fetchPlaylistText(url, context: context) { [weak self] masterText, finalURL in
            guard let self, let masterText, let finalURL else { completion(nil); return }
            let lines = masterText.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let audioLine = lines.first { $0.hasPrefix("#EXT-X-MEDIA:") && $0.localizedCaseInsensitiveContains("TYPE=AUDIO") }
            let audioURL = audioLine.flatMap { self.uriAttribute(in: $0) }.flatMap { URL(string: $0, relativeTo: finalURL)?.absoluteURL }
            let videoURL: URL? = {
                for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") {
                    if let next = lines.dropFirst(index + 1).first(where: { !$0.isEmpty && !$0.hasPrefix("#") }) {
                        return URL(string: next, relativeTo: finalURL)?.absoluteURL
                    }
                }
                return nil
            }()


            guard audioURL != nil || videoURL != nil else {
                completion(HLSFormats(audioSegmentFormat: nil, videoSegmentFormat: self.videoFormat(in: masterText)))
                return
            }
            let group = DispatchGroup()
            final class Formats: @unchecked Sendable {
                // Written and read only on the same serial relay queue.
                var audio: Int?
                var video: Int?
            }
            let formats = Formats()
            if let audioURL {
                group.enter()
                self.fetchPlaylistText(audioURL, context: context) { text, _ in
                    self.queue.async {
                        if let text { formats.audio = self.audioFormat(in: text) }
                        group.leave()
                    }
                }
            }
            if let videoURL {
                group.enter()
                self.fetchPlaylistText(videoURL, context: context) { text, _ in
                    self.queue.async {
                        if let text { formats.video = self.videoFormat(in: text) }
                        group.leave()
                    }
                }
            }
            group.notify(queue: self.queue) {
                completion(HLSFormats(audioSegmentFormat: formats.audio, videoSegmentFormat: formats.video))
            }
        }
    }

    func diagnosticRequest(for url: URL) async -> URLRequest? {
        synchronized {
            guard let diagnosticHeaders, !diagnosticHeaders.referer.isEmpty else { return nil }
            return diagnosticHeaders.request(for: url)
        }
    }

    private func fetchPlaylistText(_ url: URL, context: FilmHeaders?, completion: @escaping (String?, URL?) -> Void) {
        guard CastRelayHTTP.allowed(url) else { completion(nil, nil); return }
        var request = context?.request(for: url) ?? URLRequest(url: url, timeoutInterval: 25)
        request.httpShouldHandleCookies = false
        Task {
            do {
                let (stream, reply) = try await URLSession.shared.bytes(for: request)
                defer { stream.task.cancel() }
                guard let response = reply as? HTTPURLResponse, response.statusCode == 200,
                      response.expectedContentLength <= Int64(CastRelayHTTP.maxPlaylist) else {
                    completion(nil, nil)
                    return
                }
                var data = Data()
                for try await byte in stream {
                    guard data.count < CastRelayHTTP.maxPlaylist else { completion(nil, nil); return }
                    data.append(byte)
                    if data.count == 256 && !CastRelayHTTP.playlist(data) { completion(nil, nil); return }
                }
                guard CastRelayHTTP.playlist(data), let text = String(data: data, encoding: .utf8) else {
                    completion(nil, nil)
                    return
                }
                completion(text, response.url ?? url)
            } catch { completion(nil, nil) }
        }
    }

    private func uriAttribute(in line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"URI="([^"]+)""#),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range])
    }

    private func hasFMP4Segments(_ text: String) -> Bool {
        // EXT-X-MAP identifies an initialization section; resource extensions can be misleading.
        text.localizedCaseInsensitiveContains("#EXT-X-MAP:") ||
            segmentExtensions(in: text).contains(where: { $0 == "m4s" || $0 == "mp4" })
    }

    private func audioFormat(in text: String) -> Int? {
        if hasFMP4Segments(text) { return 7 } // GCKHLSSegmentFormatFMP4
        let extensions = segmentExtensions(in: text)
        if extensions.contains("ts") { return 5 } // TS_AAC
        if extensions.contains("aac") { return 1 }
        if extensions.contains("ac3") { return 2 }
        if extensions.contains("ec3") || extensions.contains("eac3") { return 6 }
        if extensions.contains("mp3") { return 3 }
        return nil
    }

    private func videoFormat(in text: String) -> Int? {
        if hasFMP4Segments(text) { return 2 } // MPEG-4 fragmented video
        if segmentExtensions(in: text).contains("ts") { return 1 }
        return nil
    }

    private func segmentExtensions(in text: String) -> Set<String> {
        Set(text.components(separatedBy: .newlines)
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .compactMap { URL(string: $0)?.pathExtension.lowercased() })
    }

    private func accept(_ connection: NWConnection) {
        guard connections.count < 16 else { connection.cancel(); return }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .failed, .cancelled: self.close(connection)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 15) { [weak self, weak connection] in
            guard let self, let connection, self.pipes[id] == nil else { return }
            self.close(connection)
        }
        receiveHeaders(connection, accumulated: Data())
    }

    private func close(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        guard connections.removeValue(forKey: id) != nil else { return }
        pipes.removeValue(forKey: id)?.cancel()
        connection.cancel()
    }

    private func receiveHeaders(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self, self.connections[ObjectIdentifier(connection)] != nil else { connection.cancel(); return }
            var bytes = accumulated
            if let data { bytes.append(data) }
            if bytes.count > 131_072 {
                self.reply(connection, 400)
            } else if let range = bytes.range(of: Data("\r\n\r\n".utf8)) {
                guard let header = String(data: bytes[..<range.lowerBound], encoding: .utf8) else {
                    self.reply(connection, 400)
                    return
                }
                self.handle(header, connection: connection)
            } else if complete || error != nil {
                self.close(connection)
            } else {
                self.receiveHeaders(connection, accumulated: bytes)
            }
        }
    }

    private func reply(_ connection: NWConnection, _ status: Int) {
        connection.send(content: CastRelayHTTP.header(status, length: 0), completion: .contentProcessed { [weak self] _ in
            self?.close(connection)
        })
    }

    private func handle(_ rawHeader: String, connection: NWConnection) {
        let lines = rawHeader.components(separatedBy: "\r\n")
        guard let first = lines.first, let path = first.split(separator: " ").dropFirst().first,
              let (url, video) = target(for: path), let context = sessionHeaders, let transfer, let upstream,
              first.hasPrefix("GET ") || first.hasPrefix("HEAD ") || first.hasPrefix("OPTIONS ") else {
            reply(connection, 404)
            return
        }
        if first.hasPrefix("OPTIONS ") { reply(connection, 204); return }
        guard pipes.count < 8 else { reply(connection, 503); return }
        var request = context.request(for: url, timeout: 45)
        request.httpMethod = first.hasPrefix("HEAD ") ? "HEAD" : "GET"
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if ["range", "if-range"].contains(name), !value.contains("\r"), !value.contains("\n") {
                request.setValue(value, forHTTPHeaderField: name)
            }
        }
        let id = ObjectIdentifier(connection)
        let pipe = FilmRelayPipe(queue: queue, upstream: upstream, connection: connection, url: url, video: video,
                                 request: request, transfer: transfer, route: { [weak self] url, isVideo in
            self?.localURL(for: url, video: isVideo)
        }, finished: { [weak self] error in
            guard let self, self.connections[id] != nil else { return }
            if let error { self.activity?(error) }
            self.close(connection)
        })
        pipes[id] = pipe
        pipe.start()
    }

    private func wifiIPv4() -> String? {
        var addressList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addressList) == 0, let first = addressList else { return nil }
        defer { freeifaddrs(addressList) }
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = item.pointee
            guard String(cString: interface.ifa_name) == "en0", let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            let socketAddress = UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_in.self).pointee
            guard inet_ntop(AF_INET, [socketAddress.sin_addr], &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let value = String(cString: buffer)
            if !value.hasPrefix("127.") { return value }
        }
        return nil
    }

    private enum ProxyError: LocalizedError {
        case noWiFiAddress
        var errorDescription: String? { "Telefonens Wi‑Fi-adresse blev ikke fundet. Kontrollér lokalnetværksadgang." }
    }
}

/// One URLSession per film keeps HTTP connections reusable across segments.
/// A session-level delegate also receives response and body callbacks on
/// platforms that don't implement per-task URLSessionDataDelegate callbacks.
private final class RelayDispatcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    var pipes = [Int: FilmRelayPipe]()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest proposed: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let pipe = pipes[task.taskIdentifier] else { completionHandler(nil); return }
        pipe.urlSession(session, task: task, willPerformHTTPRedirection: response,
                        newRequest: proposed, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let pipe = pipes[dataTask.taskIdentifier] else { completionHandler(.cancel); return }
        pipe.urlSession(session, dataTask: dataTask, didReceive: response, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        pipes[dataTask.taskIdentifier]?.urlSession(session, dataTask: dataTask, didReceive: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        pipes.removeValue(forKey: task.taskIdentifier)?.urlSession(session, task: task, didCompleteWithError: error)
    }
}

/// A single downstream request. URLSession callbacks, NWConnection sends and
/// cancellation all use PhoneStreamProxy.queue. A slow receiver applies back
/// pressure without blocking another audio or video request.
private final class FilmRelayPipe: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let queue: DispatchQueue
    private let upstream: URLSession
    private let connection: NWConnection
    private let url: URL
    private let video: Bool
    private let request: URLRequest
    private let transfer: @Sendable (CastTransferMeter.Event) -> Void
    private let route: (URL, Bool) -> String?
    private let finished: (String?) -> Void
    private var task: URLSessionDataTask?
    private var closed = false
    private var triedAgain = false
    private var headProbe = false
    private var response: HTTPURLResponse?
    private var sentHeader = false
    private var probe = Data()
    private var isList = false
    private var delivery: CastRelayHTTP.Delivery?
    private var downstreamBytes: Int64 = 0
    private var inFlight = 0
    private var throttled = false
    private var complete = false
    private var lastTransfer = DispatchTime.now()

    init(queue: DispatchQueue, upstream: URLSession, connection: NWConnection, url: URL, video: Bool,
         request: URLRequest, transfer: @escaping @Sendable (CastTransferMeter.Event) -> Void,
         route: @escaping (URL, Bool) -> String?, finished: @escaping (String?) -> Void) {
        self.queue = queue
        self.upstream = upstream
        self.connection = connection
        self.url = url
        self.video = video
        self.request = request
        self.transfer = transfer
        self.route = route
        self.finished = finished
    }

    func start() {
        guard !closed else { return }
        var actual = request
        if headProbe {
            actual.httpMethod = "GET"
            actual.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            actual.setValue(nil, forHTTPHeaderField: "If-Range")
        }
        let current = upstream.dataTask(with: actual)
        guard let dispatcher = upstream.delegate as? RelayDispatcher else { fail("Videokilden er lukket."); return }
        dispatcher.pipes[current.taskIdentifier] = self
        task = current
        current.resume()
        watchdog(current)
    }

    private func watchdog(_ current: URLSessionTask) {
        queue.asyncAfter(deadline: .now() + 30) { [weak self, weak current] in
            guard let self, let current, !self.closed, self.task === current else { return }
            if self.inFlight > 0, self.lastTransfer + .seconds(45) < .now() {
                self.finished("TV’et modtog ikke flere data fra iPhone.")
            } else {
                self.watchdog(current)
            }
        }
    }

    func cancel() {
        closed = true
        task?.cancel()
        task = nil
        probe = Data()
    }

    private func retry() {
        let old = task
        task = nil
        old?.cancel()
        triedAgain = true
        response = nil
        probe = Data()
        isList = false
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.start() }
    }

    private func fail(_ message: String) {
        guard !closed else { return }
        if sentHeader { finished(message); return }
        task?.cancel()
        task = nil
        sendFinal(CastRelayHTTP.header(502, length: 0), failure: message)
    }

    private func sendFinal(_ bytes: Data, event: CastTransferMeter.Event? = nil, failure: String? = nil) {
        sentHeader = true
        queue.asyncAfter(deadline: .now() + 45) { [weak self] in
            guard let self, !self.closed else { return }
            self.finished("TV’et modtog ikke svaret fra iPhone.")
        }
        connection.send(content: bytes, completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            if error == nil, let event { self.transfer(event) }
            self.finished(failure)
        })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest proposed: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard !closed, self.task === task, let url = proposed.url, CastRelayHTTP.allowed(url) else {
            completionHandler(nil)
            return
        }
        // Never forward the browser's custom headers or cookies to another origin.
        var next = proposed
        next.httpShouldHandleCookies = false
        if self.url.host != url.host || self.url.port != url.port || self.url.scheme != url.scheme {
            next = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
            next.httpShouldHandleCookies = false
            for field in ["Range", "If-Range", "Accept-Encoding", "User-Agent"] {
                next.setValue(task.originalRequest?.value(forHTTPHeaderField: field), forHTTPHeaderField: field)
            }
        }
        next.httpMethod = task.originalRequest?.httpMethod
        next.allowsCellularAccess = request.allowsCellularAccess
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !closed, task === dataTask, let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        let code = http.statusCode
        if request.httpMethod == "HEAD", !headProbe, [405, 501].contains(code) {
            completionHandler(.cancel)
            headProbe = true
            start()
            return
        }
        if !triedAgain, (500...599).contains(code) {
            completionHandler(.cancel)
            retry()
            return
        }
        if request.httpMethod == "HEAD" || ![200, 206].contains(code) {
            completionHandler(.cancel)
            task = nil
            let isHead = request.httpMethod == "HEAD"
            var length = isHead ? http.value(forHTTPHeaderField: "Content-Length").flatMap(Int64.init) : 0
            let type = http.value(forHTTPHeaderField: "Content-Type")
            if headProbe, code == 206 {
                length = CastTransferMeter.fileRange(status: code, range: http.value(forHTTPHeaderField: "Content-Range"),
                                                     length: length ?? 0)?.total
            }
            if isHead, url.pathExtension.lowercased() == "m3u8" || type?.lowercased().contains("mpegurl") == true {
                length = nil // The rewritten manifest will have a different size.
            }
            let probed = headProbe && code == 206
            sendFinal(CastRelayHTTP.header(probed ? 200 : code, type: type, length: length,
                                           upstream: probed ? nil : http),
                      failure: code >= 400 ? "Videokilden svarede med HTTP \(code)." : nil)
            return
        }
        self.response = http
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !closed, task === dataTask, let response, !data.isEmpty else { return }
        if sentHeader {
            guard inFlight <= CastRelayHTTP.highWater * 4 else {
                fail("TV’et modtager ikke data hurtigt nok.")
                return
            }
            sendBlock(data)
            return
        }
        guard data.count <= CastRelayHTTP.maxPlaylist - probe.count else {
            fail("Videokildens første svar var for stort.")
            return
        }
        probe.append(data)
        if isList || probe.count < 256 { return }
        if CastRelayHTTP.playlist(probe) {
            isList = true
            return
        }
        startBody(response)
    }

    private func startBody(_ response: HTTPURLResponse) {
        var type = response.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
        if CastRelayHTTP.isFMP4(probe) {
            type = "video/mp4"
        } else if type.lowercased().contains("mpegurl") || type.lowercased().hasPrefix("text/html")
                    || type.lowercased().hasPrefix("image/png") {
            fail("Videokilden returnerede ikke en brugbar stream.")
            return
        }
        // URLSession can transparently decode an origin that ignored the
        // identity request. Its encoded byte offsets no longer describe the body.
        let encoding = response.value(forHTTPHeaderField: "Content-Encoding")?.lowercased()
        let identity = encoding == nil || encoding == "identity"
        let length = identity ? response.value(forHTTPHeaderField: "Content-Length").flatMap(Int64.init) : nil
        delivery = CastRelayHTTP.Delivery(url: url, response: response, isVideo: video && identity)
        let header = CastRelayHTTP.header(response.statusCode, type: type, length: length, upstream: response)
        sentHeader = true
        sendBlock(header, header: true)
        sendBlock(probe)
        probe = Data()
    }

    private func sendBlock(_ bytes: Data, header: Bool = false) {
        guard !bytes.isEmpty, !closed else { return }
        let length = bytes.count
        let first = downstreamBytes
        if !header { downstreamBytes += Int64(length) }
        let end = downstreamBytes
        if inFlight == 0 { lastTransfer = .now() }
        inFlight += length
        if inFlight >= CastRelayHTTP.highWater, !throttled, !complete {
            throttled = true
            task?.suspend()
        }
        connection.send(content: bytes, completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            guard error == nil else { self.finished("Forbindelsen til TV’et blev afbrudt."); return }
            self.lastTransfer = .now()
            self.inFlight -= length
            if !header, let event = self.delivery?.sent(first..<end) { self.transfer(event) }
            if self.throttled, self.inFlight <= CastRelayHTTP.lowWater {
                self.throttled = false
                self.task?.resume()
            }
            self.finishIfDrained()
        })
    }

    private func finishIfDrained() {
        guard !closed, complete, inFlight == 0 else { return }
        if downstreamBytes > 0, let event = delivery?.completed { transfer(event) }
        finished(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !closed, self.task === task else { return }
        if error != nil || response == nil {
            if !sentHeader, !triedAgain { retry() }
            else { fail("Videokilden afbrød overførslen.") }
            return
        }
        guard let response else { return }
        if !sentHeader {
            guard !probe.isEmpty else { fail("Videokilden returnerede et tomt svar."); return }
            if isList || CastRelayHTTP.playlist(probe) {
                sendPlaylist(response)
                return
            }
            startBody(response)
            if self.task == nil { return }
        }
        complete = true
        finishIfDrained()
    }

    private func sendPlaylist(_ response: HTTPURLResponse) {
        let base = response.url ?? url
        guard response.statusCode == 200,
              let text = String(data: probe, encoding: .utf8),
              let body = CastRelayHTTP.rewrite(text, base: base, video: video, route: route) else {
            fail("HLS-listen var ugyldig eller for stor.")
            return
        }
        probe = Data()
        let windows = video ? CastTransferMeter.windows(text, base: base) : [:]
        var result = CastRelayHTTP.header(200, type: "application/x-mpegurl", length: Int64(body.count))
        result.append(body)
        sendFinal(result, event: windows.isEmpty ? nil : .playlist(windows))
    }
}
