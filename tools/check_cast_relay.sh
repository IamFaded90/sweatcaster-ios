#!/bin/sh
# Linux Swift 6.2.1, no network, Xcode or app build. Example from repo root:
# docker run --rm --pull=never --network none -v "$PWD:/src:ro" swift:6.2.1 sh /src/tools/check_cast_relay.sh
# Exercise the real relay pipe, delegate, HTTP framing, HLS rewrite and meter.
# URLProtocol provides the origin and the NWConnection stub controls send callbacks.
# No live receiver, iPhone, encrypted routing, Wi-Fi or lock-screen behavior is tested.
set -eu
root=$(cd "${1:-/src}" && pwd)
cast="$root/Dependencies/CastBrowser/Sources/CastBrowserFeature"
tmp=$(mktemp -d /tmp/faded-cast-relay.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
swiftc -parse "$cast/PhoneStreamProxy.swift" "$cast/CastRelayHTTP.swift" "$cast/CastTransferMeter.swift"
cat > main.swift <<'STUBS'
import Foundation
import FoundationNetworking
final class NWConnection {
    enum SendCompletion { case contentProcessed(@Sendable (Error?) -> Void) }
    var callbacks: [@Sendable (Error?) -> Void] = []
    var sent: [Data] = []
    func send(content: Data?, completion: SendCompletion) {
        if let content { sent.append(content) }
        switch completion { case .contentProcessed(let f): callbacks.append(f) }
    }
}
STUBS
# Keep private types in the same file. Leave the Apple-only listener and
# CryptoKit plumbing out of the Linux fixture instead of mocking encryption.
tr -d '\r' < "$cast/PhoneStreamProxy.swift" | sed -n \
    -e '/^private struct FilmHeaders:/,/^}$/p' \
    -e '/^private final class RelayDispatcher:/,$p' >> main.swift
echo >> main.swift
cat >> main.swift <<'FIXTURES'
final class Fake: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let f = url.lastPathComponent
        var headers = ["Content-Type":"video/mp4","Content-Length":"1024"]
        var status = 200
        var body = Data(repeating: 3, count: 1024)
        switch f {
        case "head.mp4":
            precondition(request.httpMethod == "HEAD")
            body = Data()
        case "range.mp4":
            body = Data([1, 2]); status = 206; headers["Content-Length"] = "2"; headers["Content-Range"] = "bytes 0-1/1024"
        case "bad.mp4":
            body = Data(); status = 416; headers["Content-Length"] = "0"; headers["Content-Range"] = "bytes */1024"
        case "probe.mp4":
            if request.httpMethod == "HEAD" {
                status = 405; body = Data()
            } else {
                precondition(request.value(forHTTPHeaderField: "Range") == "bytes=0-0")
                status = 206; body = Data([1]); headers["Content-Length"] = "1"; headers["Content-Range"] = "bytes 0-0/1024"
            }
        case "unknown.ts":
            headers = ["Content-Type":"video/mp2t"]
        case "big.mp4":
            body = Data(repeating:1, count:770000)
            headers["Content-Length"] = "\(body.count)"
        case "movie.m3u8":
            body = Data("#EXTM3U\n#EXTINF:2,\ns1.m4s\n#EXTINF:2,\ns2.m4s\n#EXT-X-ENDLIST\n".utf8)
            headers = ["Content-Type":"application/x-mpegurl", "Content-Length":"\(body.count)"]
        case "live.m3u8":
            body = Data("#EXTM3U\n#EXTINF:2,\ns1.ts\n".utf8)
            headers = ["Content-Type":"application/x-mpegurl", "Content-Length":"\(body.count)"]
        default: break
        }
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive:http, cacheStoragePolicy:.notAllowed)
        if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
final class Box: @unchecked Sendable { var events: [CastTransferMeter.Event] = [] }
let q = DispatchQueue(label: "mock")
let config = URLSessionConfiguration.ephemeral
config.protocolClasses = [Fake.self]
let callbacks = OperationQueue()
callbacks.maxConcurrentOperationCount = 1
callbacks.underlyingQueue = q
let upstream = URLSession(configuration: config, delegate:RelayDispatcher(), delegateQueue:callbacks)
func simulate(_ filename:String, head:Bool = false, video:Bool = true, sendError:Bool = false) -> (String,[CastTransferMeter.Event]) {
    let source = URL(string:"https://cdn.invalid/" + filename)!
    let conn = NWConnection()
    var request = URLRequest(url:source)
    if head {request.httpMethod = "HEAD"}
    let output = Box()
    let done = DispatchSemaphore(value:0)
    let pipe = FilmRelayPipe(queue:q, upstream:upstream, connection:conn, url:source,video:video,
                 request:request,transfer:{output.events.append($0)},route: {u,v in "http://local.invalid/" + u.lastPathComponent },
                 finished:{_ in done.signal()})
    q.sync { pipe.start() }
    var sent = false
    var completed = false
    for _ in 0..<600 {
        q.sync {
            if !conn.callbacks.isEmpty {
                if !sent {precondition(output.events.isEmpty,"No transfer before Wi-Fi send")}
                sent = true
                conn.callbacks.removeFirst()(sendError ? URLError(.cancelled) : nil)
            }
        }
        if done.wait(timeout:.now() + .milliseconds(5)) == .success { completed = true; break }
    }
    precondition(completed, "Missing response for \(filename)")
    q.sync {pipe.cancel()}
    let data = conn.sent.reduce(into:Data()) { $0.append($1) }
    let text = String(decoding:data,as:UTF8.self)
    print("\(head ? "HEAD" : "GET") \(filename) video=\(video) failSend=\(sendError): \(text.prefix(12)) events=\(output.events.count)")
    return (text,output.events)
}
let (a,b) = simulate("movie.mp4")
precondition(a.contains("200") && b.count == 1, "MP4 transfer missing")
let head = simulate("head.mp4",head:true)
precondition(head.0.contains("Content-Length: 1024") && head.1.isEmpty)
let range = simulate("range.mp4")
precondition(range.0.contains("206") && range.0.contains("Content-Range: bytes 0-1/1024") && range.1.count == 1)
if case let .delivered(_,bytes,total) = range.1.first {
    precondition(bytes == 0..<2 && total == 1024)
} else { fatalError("Missing MP4 range") }
let bad = simulate("bad.mp4")
precondition(bad.0.contains("416") && bad.1.isEmpty)
let list = simulate("movie.m3u8")
precondition(list.0.contains("http://local.invalid/s1") && list.1.count == 1)
precondition(simulate("movie.m3u8",video:false).1.isEmpty)
precondition(simulate("live.m3u8").1.isEmpty)
precondition(simulate("movie.mp4",sendError:true).1.isEmpty)

let probe = simulate("probe.mp4",head:true)
precondition(probe.0.contains("200") && probe.0.contains("Content-Length: 1024") && probe.1.isEmpty)
let unknown = simulate("unknown.ts")
precondition(unknown.1.count == 1)
if case .delivered(_,let bytes,let n) = unknown.1.first {
    precondition(bytes == nil && n == nil)
} else {fatalError("unknown ts")}
let large = simulate("big.mp4")
precondition(large.0.contains("200") && large.1.count == 1)
let base = URL(string:"https://cdn.invalid/live/video.m3u8")!
let longList = "#EXTM3U\n" + (0..<9001).map { "#EXTINF:2,\ns\($0).ts\n" }.joined() + "#EXT-X-ENDLIST"
let all = CastRelayHTTP.rewrite(longList, base:base, video:true) {u,flag in
    precondition(flag && u.host == "cdn.invalid");return "http://local.invalid/" + u.lastPathComponent
}
let transformed = String(decoding:all!,as:UTF8.self)
precondition(transformed.contains("http://local.invalid/s0.ts") && transformed.contains("http://local.invalid/s9000.ts"))
let windows = CastTransferMeter.windows(longList,base:base)
precondition(windows.count == 9001)
var tracker = CastTransferMeter(source:base)
tracker.receive(.playlist(windows))
let first = URL(string:"https://cdn.invalid/live/s0.ts")!
tracker.receive(.delivered(first,bytes:nil,total:nil))
let pos = tracker.fraction
tracker.receive(.delivered(first,bytes:nil,total:nil))
precondition(pos > 0 && pos == tracker.fraction)
var tokens = 0
let repeated = CastRelayHTTP.rewrite("#EXTM3U\n#EXTINF:1,\n#EXT-X-BYTERANGE:10@0\nfile.mp4\n#EXTINF:1,\n#EXT-X-BYTERANGE:10\nfile.mp4\n#EXT-X-ENDLIST\n",base:base,video:true) { u,flag in
    tokens += 1
    return "http://local.invalid/\(tokens)"
}
precondition(repeated != nil && tokens == 1)
var roles = [Bool]()
_ = CastRelayHTTP.rewrite("#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,URI=\"alt-audio.m3u8\"\n#EXT-X-STREAM-INF:BANDWIDTH=200,CODECS=\"mp4a.40.2\"\na.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2000,CODECS=\"avc1.42e01e,mp4a.40.2\"\nv.m3u8\n",base:base,video:true) {u,flag in
    roles.append(flag)
    return "http://local.invalid/" + u.lastPathComponent
}
precondition(roles == [false,false,true])
precondition(CastRelayHTTP.rewrite(String(repeating:"0",count:CastRelayHTTP.maxPlaylist + 1), base:base, video:true){_,_ in "unused"} == nil)
private let keys = FilmHeaders([], "agent", nil, [:], allowsCellular:false)
precondition(!keys.request(for:base).allowsCellularAccess)
upstream.invalidateAndCancel()
print("PASS: 11 simulated transfers + HLS, byte ranges, duplicate progress, list limit and Wi-Fi policy")
FIXTURES
swiftc -swift-version 5 -o ./check main.swift "$cast/CastRelayHTTP.swift" "$cast/CastTransferMeter.swift"
./check
