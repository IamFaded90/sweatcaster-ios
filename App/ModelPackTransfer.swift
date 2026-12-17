// Model transfers use the paired PC and optionally a public, revision-pinned mirror.
// The persistent checkpoint is the length of each .part file in Application Support.
import Foundation
import CryptoKit

struct ModelPackTransfer: Sendable {
    typealias Entry = (String, Int64, String)
    typealias Progress = @MainActor @Sendable (String, Int64, Int64) -> Void
    struct Route: Sendable {
        let name: String
        let read: @Sendable (Entry, Int64, Int64, Bool) async throws -> Data
    }

    let pack: String
    let files: [Entry]
    let staging: URL
    let folder: URL
    let publicRoot: URL?
    static let chunk: Int64 = 8 * 1024 * 1024

    enum Failure: LocalizedError {
        case noPC, unavailable, invalidRange, integrity, unsafe
        var errorDescription: String? {
            switch self {
            case .noPC: return "Ingen PC med pakken svarer. Start den opdaterede FadedAI på din parrede PC med 18B-mappen, eller importér fra Filer."
            case .unavailable: return "Ingen kilde svarede med de rigtige data. Tjek forbindelsen og prøv igen."
            case .invalidRange: return "Kilden sendte et forkert filudsnit."
            case .integrity: return "Filkontrollen mislykkedes. Den beskadigede fil skal hentes igen."
            case .unsafe: return "En uventet lokal fil blokerer hentningen. Slet delpakken fra iPhone og prøv igen."
            }
        }
    }

    @MainActor static func pairedPCs(_ current: LiveAPI?) -> [LiveAPI] {
        func saved(_ key: String) -> LiveAPI? {
            guard let address = UserDefaults.standard.string(forKey: key),
                  let server = try? Server(address), let token = try? Pairing.load(server.address)
            else { return nil }
            return try? LiveAPI(server: server, token: token)
        }
        guard let pc = current ?? saved(Pairing.addressKey) else { return [] }
        let other: ConnectionProfile = pc.server.profile == .home ? .tailscale : .home
        guard let alternate = saved(other.storageKey), alternate.server.profile == other,
              alternate.phoneAgendaPairID == pc.phoneAgendaPairID else { return [pc] }
        return [pc, alternate]
    }

    func fetch(pcs: [LiveAPI], progress: @escaping Progress) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var routes = pcs.map { pc in
            Route(name: pc.server.profile == .home ? "Lokalt netværk" : "Tailscale") { file, offset, length, probe in
                let span = "bytes=\(offset)-\(offset + length - 1)"
                let req = pc.packRequest(pack: pack, digest: file.2, span: span)
                return try await Self.receive(session, req, file.1, offset, length, probe, publicSource: false)
            }
        }
        if let root = publicRoot {
            routes.append(Route(name: "Hugging Face") { file, offset, length, probe in
                let req = URLRequest(url: root.appendingPathComponent(file.0))
                return try await Self.receive(session, req, file.1, offset, length, probe, publicSource: true)
            })
        }
        try await run(routes: routes, progress: progress)
    }

    private static func receive(_ session: URLSession, _ req: URLRequest, _ size: Int64, _ offset: Int64,
                                _ length: Int64, _ probe: Bool, publicSource: Bool) async throws -> Data {
        var request = req
        request.setValue("bytes=\(offset)-\(offset + length - 1)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.timeoutInterval = probe ? 5 : 20
        let guardrail = PackDownloadGuard(web: publicSource, limit: length, timeout: probe ? 6 : 60)
        let (temp, response) = try await session.download(for: request, delegate: guardrail)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let http = response as? HTTPURLResponse,
              publicSource ? http.url?.scheme == "https" : http.url == req.url,
              validResponse(http, offset: offset, length: length, size: size),
              try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize == Int(length)
        else { throw Failure.invalidRange }
        return try Data(contentsOf: temp)
    }

    static func validResponse(_ http: HTTPURLResponse, offset: Int64, length: Int64, size: Int64) -> Bool {
        if http.statusCode == 200 { return offset == 0 && length == size }
        return http.statusCode == 206 &&
            http.value(forHTTPHeaderField: "Content-Range") == "bytes \(offset)-\(offset + length - 1)/\(size)"
    }

    static func ranked(_ routes: [Route], sample: Entry) async -> [Route] {
        let length = min(sample.1, 1_048_576)
        return await withTaskGroup(of: (Route, TimeInterval)?.self) { group in
            for route in routes {
                group.addTask {
                    let start = ProcessInfo.processInfo.systemUptime
                    guard !Task.isCancelled, let bytes = try? await route.read(sample, 0, length, true),
                          bytes.count == Int(length) else { return nil }
                    return (route, ProcessInfo.processInfo.systemUptime - start)
                }
            }
            var successful: [(Route, TimeInterval)] = []
            for await result in group {
                if let result { successful.append(result) }
            }
            return successful.sorted { $0.1 < $1.1 }.map(\.0)
        }
    }

    private func verify(_ url: URL, _ file: Entry) throws -> Bool {
        guard try regularLength(url) == file.1 else { return false }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256()
        while let block = try input.read(upToCount: 4 * 1_048_576), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == file.2
    }

    private func regularLength(_ url: URL) throws -> Int64 {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize else { throw Failure.unsafe }
        return Int64(size)
    }

    private func append(_ bytes: Data, at offset: Int64, to file: URL) throws {
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        guard try output.seekToEnd() == UInt64(offset) else { throw Failure.unsafe }
        try output.write(contentsOf: bytes)
    }

    func run(routes: [Route], progress: @escaping Progress) async throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: folder.path), !files.isEmpty else { throw PhoneModelError.downloadBusy }
        let total = files.reduce(Int64(0)) { $0 + $1.1 }
        var completed: Int64 = 0
        var pending: [(Entry, Int64)] = []
        let experts = staging.appendingPathComponent("packed_experts")
        for dir in [staging, experts] where fm.fileExists(atPath: dir.path) {
            let info = try dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw Failure.unsafe }
        }
        // Re-hash completed files rather than trusting a checkpoint from a previous launch.
        for file in files {
            try Task.checkCancellation()
            let dest = staging.appendingPathComponent(file.0)
            let part = dest.appendingPathExtension("part")
            if fm.fileExists(atPath: dest.path) {
                await progress("Kontrollerer gemte filer…", completed, total)
                if try verify(dest, file) {
                    completed += file.1
                    if fm.fileExists(atPath: part.path) { try fm.removeItem(at: part) }
                    continue
                }
                try fm.removeItem(at: dest)
            }
            var offset: Int64 = 0
            if fm.fileExists(atPath: part.path) {
                offset = try regularLength(part)
                if offset == file.1, try verify(part, file) {
                    try fm.moveItem(at: part, to: dest)
                    completed += offset
                    continue
                }
                if offset >= file.1 {
                    try fm.removeItem(at: part)
                    offset = 0
                }
            }
            completed += offset
            pending.append((file, offset))
        }
        var candidates: [Route] = []
        let sample = files.first { $0.0 == "packed_experts/layer_00.bin" } ?? files[0]
        if !pending.isEmpty {
            let base = staging.deletingLastPathComponent()
            try fm.createDirectory(at: base, withIntermediateDirectories: true)
            #if os(iOS)
            if let free = try base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               free < total - completed + 1_073_741_824 { throw CocoaError(.fileWriteOutOfSpace) }
            #endif
            await progress("Måler tilgængelige forbindelser…", completed, total)
            candidates = await Self.ranked(routes, sample: sample)
            try Task.checkCancellation()
            guard !candidates.isEmpty else { throw publicRoot == nil ? Failure.noPC : Failure.unavailable }
            try fm.createDirectory(at: experts, withIntermediateDirectories: true)
            var stage = staging
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try stage.setResourceValues(flags)
        }

        var rechecked = false
        for (file, saved) in pending {
            let dest = staging.appendingPathComponent(file.0)
            let part = dest.appendingPathExtension("part")
            var offset = saved
            var mixed = saved > 0
            while true {
                try Task.checkCancellation()
                if offset == 0, !fm.fileExists(atPath: part.path), !fm.createFile(atPath: part.path, contents: nil) {
                    throw CocoaError(.fileWriteUnknown)
                }
                while offset < file.1 {
                    try Task.checkCancellation()
                    guard let route = candidates.first else { throw Failure.unavailable }
                    let length = min(Self.chunk, file.1 - offset)
                    let data: Data
                    do {
                        data = try await route.read(file, offset, length, false)
                        guard data.count == Int(length) else { throw Failure.invalidRange }
                    } catch {
                        try Task.checkCancellation()
                        candidates.removeFirst()
                        mixed = offset > 0
                        await progress("Forbindelsen afbrudt. Tjekker andre kilder…", completed, total)
                        if candidates.isEmpty && !rechecked {
                            rechecked = true
                            candidates = await Self.ranked(routes, sample: sample)
                            try Task.checkCancellation()
                        }
                        continue
                    }
                    try Task.checkCancellation()
                    try append(data, at: offset, to: part)
                    offset += length
                    completed += length
                    await progress(route.name, completed, total)
                }
                await progress("Kontrollerer filen…", completed, total)
                if try verify(part, file) {
                    try fm.moveItem(at: part, to: dest)
                    break
                }
                // A stored prefix could be the bad part. Retry that file once from zero
                // before discarding the current source, never the whole model.
                try fm.removeItem(at: part)
                completed -= offset
                offset = 0
                if !mixed { candidates.removeFirst() }
                mixed = false
                guard !candidates.isEmpty else { throw Failure.integrity }
                await progress("Filkontrol fejlede. Henter filen igen…", completed, total)
            }
        }
        try Task.checkCancellation()
        guard completed == total else { throw Failure.integrity }
        try Data().write(to: staging.appendingPathComponent(".verified-v1"), options: .atomic)
        try fm.moveItem(at: staging, to: folder)
    }
}

private final class PackDownloadGuard: NSObject, URLSessionDownloadDelegate, Sendable {
    let web: Bool
    let limit: Int64
    let deadline: TimeInterval
    init(web: Bool, limit: Int64, timeout: TimeInterval) {
        self.web = web
        self.limit = limit
        self.deadline = ProcessInfo.processInfo.systemUptime + timeout
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard web, request.url?.scheme == "https" else { return nil }
        var next = request
        next.setValue(task.originalRequest?.value(forHTTPHeaderField: "Range"), forHTTPHeaderField: "Range")
        next.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return next
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit || ProcessInfo.processInfo.systemUptime > deadline {
            downloadTask.cancel()
        }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
