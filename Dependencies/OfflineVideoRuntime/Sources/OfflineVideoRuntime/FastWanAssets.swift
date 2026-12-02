import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

enum FastWanAssets {
    static let original = "fastwan-original.safetensors"
    static let quantized = "fastwan-vsa-Q8_0.gguf"
    static let textEncoder = "umt5-xxl-encoder-Q4_K_S.gguf"
    static let vae = "wan_2.1_vae.safetensors"
    struct Asset: Sendable {
        let name: String, url: URL, sha256: String
        let bytes: Int64
        func present(_ root: URL) -> Bool {
            (try? root.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(bytes)
        }
    }
    static let files: [Asset] = [
        .init(name: original, url: URL(string: "https://huggingface.co/FastVideo/FastWan2.1-T2V-1.3B-Diffusers/resolve/25e7ed7f41fd8ce2fdd108688c65e8caf0ce3aef/transformer/diffusion_pytorch_model.safetensors")!,
              sha256: "b01c847916349edb53f93338142b78077277140a8247332e354bcf6a00840b49", bytes: 5_959_377_056),
        .init(name: textEncoder, url: URL(string: "https://huggingface.co/city96/umt5-xxl-encoder-gguf/resolve/b535255bee98c2b0a59ea7c0ae2dcd0c6657b3b7/umt5-xxl-encoder-Q4_K_S.gguf")!,
              sha256: "4a3176f32fd70c0a335b4419fcbf8c86cc875e23498c0fc06f5b4aa0930889e0", bytes: 3_497_596_768),
        .init(name: vae, url: URL(string: "https://huggingface.co/Comfy-Org/Wan_2.1_ComfyUI_repackaged/resolve/d6258323e18f14c60d37899da97ca555f3118259/split_files/vae/wan_2.1_vae.safetensors")!,
              sha256: "2fc39d31359a4b0a64f55876d8ff7fa8d780956ae2cb13463b0223e15148976b", bytes: 253_815_318)
    ]
    struct Receipt: Codable { let source: String, hash: String; let bytes: Int; let version: Int }
    static func receipt(_ root: URL) -> Receipt? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("prepared.json")) else { return nil }
        return try? JSONDecoder().decode(Receipt.self, from: data)
    }
    static func prepared(at root: URL) -> Bool {
        guard let receipt = receipt(root), receipt.version == 1, receipt.source == files[0].sha256,
              receipt.bytes > 1_000_000_000, receipt.bytes < 3_000_000_000,
              (try? root.appendingPathComponent(quantized).resourceValues(forKeys: [.fileSizeKey]).fileSize) == receipt.bytes else { return false }
        return files.dropFirst().allSatisfy { $0.present(root) }
    }
    static func recordPrepared(at root: URL) throws {
        let url = root.appendingPathComponent(quantized)
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (1_000_000_001..<3_000_000_000).contains(bytes) else { throw PhoneVideoFailure.invalidModel }
        let receipt = Receipt(source: files[0].sha256, hash: try hash(url), bytes: bytes, version: 1)
        try JSONEncoder().encode(receipt).write(to: root.appendingPathComponent("prepared.json"), options: .atomic)
    }
    static func verifySources(at root: URL) async throws {
        let worker = Task.detached {
            for file in files {
                try Task.checkCancellation()
                guard file.present(root), try hash(root.appendingPathComponent(file.name)) == file.sha256 else { throw PhoneVideoFailure.invalidModel }
            }
        }
        try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }
    static func verifyPrepared(at root: URL) async throws {
        let worker = Task.detached {
            guard let receipt = receipt(root), try hash(root.appendingPathComponent(quantized)) == receipt.hash else { throw PhoneVideoFailure.invalidModel }
            for file in files.dropFirst() {
                try Task.checkCancellation()
                guard try hash(root.appendingPathComponent(file.name)) == file.sha256 else { throw PhoneVideoFailure.invalidModel }
            }
        }
        try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }
    static func hash(_ url: URL) throws -> String {
        #if canImport(CryptoKit)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var digest = SHA256()
        while true {
            try Task.checkCancellation()
            let data = try autoreleasepool { try file.read(upToCount: 1_048_576) ?? Data() }
            if data.isEmpty { break }
            digest.update(data: data)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
        #else
        throw PhoneVideoFailure.unavailable
        #endif
    }
    static func download(to root: URL, sharedOnly: Bool = false,
                         progress: @Sendable @escaping (String, Double?) -> Void) async throws {
        let assets = sharedOnly ? Array(files.dropFirst()) : files
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #if !os(Linux)
        let reserve: Int64 = sharedOnly ? 1_000_000_000 : 10_000_000_000
        let needed = assets.filter { !$0.present(root) }.reduce(reserve) { $0 + $1.bytes }
        if let available = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           available < needed {
            if sharedOnly { throw WanReferenceVideoProbe.Failure.space }
            throw PhoneVideoFailure.space
        }
        var excluded = root; var values = URLResourceValues(); values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        #endif
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 6 * 60 * 60
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let title = sharedOnly ? "fælles videofiler" : "FastWan"
        for (index, asset) in assets.enumerated() {
            try Task.checkCancellation()
            let target = root.appendingPathComponent(asset.name)
            progress("Kontrollerer \(title)…", nil)
            if asset.present(root), try hash(target) == asset.sha256 { continue }
            // A fully transferred file survives cancellation during its SHA
            // check, so a 6 GB download never has to start over for that reason.
            let pending = root.appendingPathComponent(asset.name + ".pending")
            if FileManager.default.fileExists(atPath: pending.path) {
                if (try? pending.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(asset.bytes),
                   try hash(pending) == asset.sha256 {
                    if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                    try FileManager.default.moveItem(at: pending, to: target)
                    continue
                }
                try FileManager.default.removeItem(at: pending)
            }
            let observer = VideoAssetProgress { received in
                progress("Henter \(title) · fil \(index + 1)/\(assets.count) · \(ByteCountFormatter.string(fromByteCount: received, countStyle: .file))",
                         min(1, Double(received) / Double(asset.bytes)))
            }
            progress("Forbinder · fil \(index + 1)/\(assets.count)…", nil)
            let resume = root.appendingPathComponent(asset.name + ".resume")
            do {
                let result: (URL, URLResponse)
                #if os(Linux)
                result = try await session.download(from: asset.url, delegate: observer)
                #else
                if let data = try? Data(contentsOf: resume), !data.isEmpty, data.count < 4_000_000 {
                    do { result = try await session.download(resumeFrom: data, delegate: observer) }
                    catch {
                        // Keep URLSession's resume data attached until the
                        // outer catch has saved it for the next download.
                        if Task.isCancelled { throw error }
                        try? FileManager.default.removeItem(at: resume)
                        throw error
                    }
                } else { result = try await session.download(from: asset.url, delegate: observer) }
                #endif
                defer { try? FileManager.default.removeItem(at: result.0) }
                guard let response = result.1 as? HTTPURLResponse, [200, 206].contains(response.statusCode),
                      asset.bytes == Int64(try result.0.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) else {
                    try? FileManager.default.removeItem(at: resume)
                    throw PhoneVideoFailure.download
                }
                try FileManager.default.moveItem(at: result.0, to: pending)
                progress("Kontrollerer fil \(index + 1)/\(assets.count)…", nil)
                guard try hash(pending) == asset.sha256 else {
                    try FileManager.default.removeItem(at: pending)
                    throw PhoneVideoFailure.invalidModel
                }
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                try FileManager.default.moveItem(at: pending, to: target)
                try? FileManager.default.removeItem(at: resume)
            } catch {
                if let data = (error as NSError).userInfo["NSURLSessionResumeData"] as? Data, data.count < 4_000_000 {
                    try? data.write(to: resume, options: .atomic)
                }
                throw error
            }
        }
    }
}

private final class VideoAssetProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let report: @Sendable (Int64) -> Void
    init(_ report: @Sendable @escaping (Int64) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) { report(totalBytesWritten) }
}
