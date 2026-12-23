import Foundation
import CryptoKit

enum LabMoEMessages {
    static func make(prompt: String, rules: String, history: [(String,String)]) throws -> [[String:String]] {
        var remaining = 16384 - rules.utf8.count - prompt.utf8.count
        guard remaining >= 0 else { throw PhoneModelError.contextLimit }
        var pairs: [[String:String]] = []
        for (question, answer) in history.suffix(31).reversed() {
            let size = question.utf8.count + answer.utf8.count
            guard size <= remaining else { break }
            remaining -= size
            pairs.append(["role":"assistant","content":answer])
            pairs.append(["role":"user","content":question])
        }
        return [["role":"system","content":rules]] + Array(pairs.reversed()) + [["role":"user","content":prompt]]
    }
}

enum LabMoEPack {
    static let folder = URL.applicationSupportDirectory.appendingPathComponent("SwiftletHeretic35")
    static var chatModels: [GGUFPhoneModel] {
        var models = GGUFPhoneModel.installed
        if ready {
            models.append(GGUFPhoneModel(uuid: UUID(uuidString: "27C16EAA-D8EA-4256-98D4-1B77F7881FB0")!,
                                        url: folder, bytes: packageBytes, format: .swiftletHeretic35))
        }
        return models
    }
    static let staging = URL.applicationSupportDirectory.appendingPathComponent("SwiftletHeretic35.partial")
    static var ready: Bool { complete(folder) }
    // jbenzaquen/Qwen3.6-35B-A3B-Uncensored-Heretic-QPack @ 15d6c8355e798f312417b460eb116f623f3b81fe
    fileprivate static let files: [(String, Int64, String)] = [
        ("chat_template.jinja", 11269, "94e944287ffaf8c3ed8b5840a0c92fd4ca3caefa721f4f5e31e92605e63f1ad4"),
        ("config.json", 23644, "05c928be0c5bc0871b0638c69a0458177bc70c7eb73b4e98b4b92c2583c48378"),
        ("generation_config.json", 226, "6416dfba22335cc3bf4925f9517a7701f4c3e286edacd3e5a9f6bda9ea5fed41"),
        ("manifest.json", 2177, "18ec3e39a1bd937315d0bfebe948f84e59e2937f3467c93968f4cb64e27d84b2"),
        ("model.safetensors", 1389558168, "72a1fb7a01d36dddf573d7f31863ef0720941eb22bef94ab4c8b5836cf1bdd67"),
        ("packed_experts/layer_00.bin", 452984832, "0da99c4c74af596613ac6ceec8badb6ad5edee6543a005a9005475a15f01ab78"),
        ("packed_experts/layer_01.bin", 452984832, "a0117031ff2b2ca01aba61668a8bdf6eb71b27e579be172892e766f039debba4"),
        ("packed_experts/layer_02.bin", 452984832, "98d75aa0154f933f97c7fe70118d3328188c8c9bb9f88b3a771aeef6513d5d59"),
        ("packed_experts/layer_03.bin", 452984832, "500ad7b536a9476a9c12be6ab25c3ee01087c7d8af3412a05fa98e52126bc3cf"),
        ("packed_experts/layer_04.bin", 452984832, "d1d113842714f065f6fcade466829cf5a40c1e2f8afba81020fd999eb7be201f"),
        ("packed_experts/layer_05.bin", 452984832, "358b8ff994a93b6642487eb32e5e2d7838d76b4e720bcfdbbd8928fb16f98fc5"),
        ("packed_experts/layer_06.bin", 452984832, "3721af91782396ebddce4ce567ad1ce486d971d3bbfdc997daf1d5943cf61c3a"),
        ("packed_experts/layer_07.bin", 452984832, "5a8374c037c0d8a1a155bcd1ad6e04f1eae42f1bb8a5c21c0073dfb9912d8f61"),
        ("packed_experts/layer_08.bin", 452984832, "7a4de4bf6b7dfe0077757f898cd45d65570ffbb164d3c740303ef0266673bb8a"),
        ("packed_experts/layer_09.bin", 452984832, "bcf3bafd8405256a6d51b87a136589225c68f38a60eade004e22984e10c37a39"),
        ("packed_experts/layer_10.bin", 452984832, "27b610ed5eb319731c52c1d938161288473f3e3053b5220e4180c576e6213a39"),
        ("packed_experts/layer_11.bin", 452984832, "f8740fcddcee1031e9cf944857f4cb0666b39790f25624e07c805b2adf50b33b"),
        ("packed_experts/layer_12.bin", 452984832, "caca078f86b9393f65520320bc44497a096311b1812e5130746bc8284dd3d4bb"),
        ("packed_experts/layer_13.bin", 452984832, "593d7d93a84280fb003c7c7b3c3198832d463fb76bfc5687bc639b4a077261b9"),
        ("packed_experts/layer_14.bin", 452984832, "9e0c386ab92c5ace824ed978a50c5cf456c1bc8f52c638f535a47c990fa17e49"),
        ("packed_experts/layer_15.bin", 452984832, "d9de945bd89571f4f6bbd59201fb7f19211255c02f71577824b50f7035787dbb"),
        ("packed_experts/layer_16.bin", 452984832, "343e3f41700300859f53c137f9f7834d91ccf457c4a1fcdf5f5b07737f47e7e9"),
        ("packed_experts/layer_17.bin", 452984832, "36d1853b18d3c6f31b442fbf0c154084a22e0f3aa7e495611e2e7f02b3f7dc5b"),
        ("packed_experts/layer_18.bin", 452984832, "25e2b64600466adf71f9c1f986d8828c98be523d3075d87ba6642af54944e3ae"),
        ("packed_experts/layer_19.bin", 452984832, "9f8d595c53ee8b767ac505c8e3236d098da1f9e273aa359a1dc4c2c28393d4f9"),
        ("packed_experts/layer_20.bin", 452984832, "9dcf14618916bea843d7fb962d4cce4c2e5bc6b712e4f05f0df33257668b43b1"),
        ("packed_experts/layer_21.bin", 452984832, "81ea6018ce7ce5dacd98f74588ada852ebfbfa894d3a8926077a713053adc568"),
        ("packed_experts/layer_22.bin", 452984832, "35f05b1c1d054c6654cfa5e1ddf12da40b5167955d0e7ff7e8c80343881f5499"),
        ("packed_experts/layer_23.bin", 452984832, "edd57da56109297b81658fbd7aabb7a5a4a55a21297bfee6744842b1adb65935"),
        ("packed_experts/layer_24.bin", 452984832, "8403652b5b3488d6edd3e6337c11f8124f11d8711635fe2750c662d69e7c3b72"),
        ("packed_experts/layer_25.bin", 452984832, "f382ea1cc8422a1cef7f1aa10ba6b9368324d8012258656c2fabd0a22dc05736"),
        ("packed_experts/layer_26.bin", 452984832, "a9ccb4c672686727e54427738e4646b6068f0d8d8a9309b0db368637c81335f5"),
        ("packed_experts/layer_27.bin", 452984832, "3a400c8e870c5432b7b18ddeb65d4720eebb899102049186156b1af813ff2cba"),
        ("packed_experts/layer_28.bin", 452984832, "d489e915ea1522c8f1a154df1954470963fa1a43e01407aed08721013ae669b0"),
        ("packed_experts/layer_29.bin", 452984832, "83d621d1a5ec0c86bc8d0aad353ecd7fe77607151ae1010813cca8a01ff3651d"),
        ("packed_experts/layer_30.bin", 452984832, "96e9998e933311c4cfa1406f70ae9faf427d6189c601840fff695082595f4251"),
        ("packed_experts/layer_31.bin", 452984832, "5b9bc6d4621d4533f67cc65331b9018c4ae13017b41dcdae61783153755c6a90"),
        ("packed_experts/layer_32.bin", 452984832, "c3f117232af79c2b6582ca52032cf91dad93260bb548ed835b3929e5ac62b0bb"),
        ("packed_experts/layer_33.bin", 452984832, "b10efcd04251f6461a446fbdd00dfc0e47dc033479a9991fd733268c71414321"),
        ("packed_experts/layer_34.bin", 452984832, "5d4c83249d09ace009c97913460e57dfd1d564f9abcc90a073a309687ce8c218"),
        ("packed_experts/layer_35.bin", 452984832, "51c73f0ab7760874810429edc691531ef47fcaaa6320c3a6c3fc6596367579d1"),
        ("packed_experts/layer_36.bin", 452984832, "902f8eea41025401be9a5501ee882db68b6820f2e4cc58c2a0b6a89636aab144"),
        ("packed_experts/layer_37.bin", 452984832, "374743b66876be997cf17a04d4342fac180d4cfb3c8952dd246cf1b8e27e290c"),
        ("packed_experts/layer_38.bin", 452984832, "76b39e0a48850856dab305c324cd07887bb9d5028fd52f8d7e9d0431443e6d24"),
        ("packed_experts/layer_39.bin", 452984832, "d09cfd67c4c9d170a95397e27c6cb7bd5036d70516910884a4bcddbb09fa823c"),
        ("packed_experts/layout.json", 2048, "f43c7b28483e51924e7639d646af25c85e3c733207e0cfb247047600f2e15b3e"),
        ("source-lock.json", 291, "b2298697b93c813f45ebc43423115f6a3f11458f88441c626428b9825186dfca"),
        ("tokenizer.json", 19989510, "639e352c0f904c1875d448ebed6f6faac005fd3eb58393b7f1fb3ff044e5ca03"),
        ("tokenizer_config.json", 12853, "cdc595fd84791afcb73ff62058b3ecb12c2cc37a94ed06e1bc0aba9b0b3c2aeb"),
    ]
    // Check metadata only at dispatch. SHA-256 verification stays in the installer.
    static func complete(_ folder: URL, entries: [(String, Int64, String)] = files) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.appendingPathComponent(".verified-v1").path),
              !entries.isEmpty else { return false }
        return entries.allSatisfy { name, bytes, _ in
            guard let attrs = try? fm.attributesOfItem(atPath: folder.appendingPathComponent(name).path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular,
                  let size = attrs[.size] as? NSNumber else { return false }
            return size.int64Value == bytes
        }
    }

    static var fileCount: Int { files.count }
    static var packageBytes: Int64 { files.reduce(0) { $0 + $1.1 } }

    static func install(_ source: URL, progress: @escaping @MainActor @Sendable (Int) -> Void) async throws {
        try await installVerified(source, files: files, staging: staging, folder: folder, progress: progress)
    }

    fileprivate static func installVerified(_ source: URL, files: [(String, Int64, String)],
                                            staging: URL, folder: URL,
                                            progress: @escaping @MainActor @Sendable (Int) -> Void) async throws {
        let fm = FileManager.default
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard !files.isEmpty else { throw PhoneModelError.invalidBundle }
        guard ![staging, folder].contains(where: { fm.fileExists(atPath: $0.path) }) else {
            throw CocoaError(.fileWriteFileExists)
        }
        let bytes = files.reduce(Int64(0)) { $0 + $1.1 }
        let base = folder.deletingLastPathComponent()
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        if let free = try base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free < bytes + 1_073_741_824 { throw CocoaError(.fileWriteOutOfSpace) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        var stage = staging
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try stage.setResourceValues(flags)
        try fm.createDirectory(at: stage.appendingPathComponent("packed_experts"), withIntermediateDirectories: false)
        for (index, entry) in files.enumerated() {
            try Task.checkCancellation()
            let (path, count, digest) = entry
            let src = source.appendingPathComponent(path)
            let info = try src.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == Int(count),
                  src.resolvingSymlinksInPath().path.hasPrefix(source.resolvingSymlinksInPath().path + "/")
            else { throw PhoneModelError.invalidBundle }
            let out = stage.appendingPathComponent(path)
            let input = try FileHandle(forReadingFrom: src)
            defer { try? input.close() }
            guard fm.createFile(atPath: out.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let output = try FileHandle(forWritingTo: out)
            defer { try? output.close() }
            var hash = SHA256()
            var size: Int64 = 0
            while let data = try autoreleasepool(invoking: { try input.read(upToCount: 1_048_576) }), !data.isEmpty {
                try Task.checkCancellation()
                size += Int64(data.count)
                guard size <= count else { throw PhoneModelError.invalidBundle }
                hash.update(data: data)
                try output.write(contentsOf: data)
            }
            try output.synchronize()
            guard size == count, hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest
            else { throw PhoneModelError.invalidBundle }
            await progress(index + 1)
        }
        try Task.checkCancellation()
        try Data().write(to: stage.appendingPathComponent(".verified-v1"))
        try fm.moveItem(at: stage, to: folder)
    }
}
extension LabMoEPack {
    @MainActor static var changing = false
    static var partial: Bool { FileManager.default.fileExists(atPath: staging.path) }
    static var installedFiles: Bool { FileManager.default.fileExists(atPath: folder.path) }
    static let sourceURL = URL(string: "https://huggingface.co/jbenzaquen/Qwen3.6-35B-A3B-Uncensored-Heretic-QPack/resolve/15d6c8355e798f312417b460eb116f623f3b81fe/")!

    @MainActor static func removeLocal() throws {
        guard !changing, !LabVoiceGate.busy else { throw LabVoiceFailure.busy }
        if partial { try FileManager.default.removeItem(at: staging) }
        if installedFiles { try FileManager.default.removeItem(at: folder) }
    }

    private static func valid(_ url: URL, bytes: Int64, digest: String) throws -> Bool {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == Int(bytes) else { return false }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256()
        while let chunk = try autoreleasepool(invoking: { try input.read(upToCount: 1_048_576) }), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == digest
    }


    static func verifyPackage() throws {
        for (path, size, digest) in files {
            let url = staging.appendingPathComponent(path)
            guard try valid(url, bytes:size, digest:digest) else {
                try FileManager.default.removeItem(at:url)
                throw PhoneModelError.invalidBundle
            }
        }
        try Data().write(to: staging.appendingPathComponent(".verified-v1"))
        try FileManager.default.moveItem(at:staging,to:folder)
    }
}

#if os(iOS)
import UIKit
import Combine

@MainActor final class SwiftletTransfer: NSObject, ObservableObject, @preconcurrency URLSessionDownloadDelegate {
    static let shared = SwiftletTransfer()
    static let identifier = "faded.swiftlet.15d6c835.v1"
    private let key = "swiftlet.transfer.state.v1"
    private let fm = FileManager.default
    private var jobs = [Int:URLSessionDownloadTask]()
    private var received = [Int:Int64]()
    private var done = Set<Int>()
    private var wake = [() -> Void]()
    private var initialized = false
    private var failed = false
    private var sampleTime = 0.0
    private var sampleBytes: Int64 = 0
    @Published private(set) var speed = ""
    @Published private(set) var busy = false
    @Published private(set) var bytes: Int64 = 0
    @Published private(set) var message = ""
    @Published private(set) var running = false
    private var entries: [(String,Int64,String)] { LabMoEPack.files }
    private var mode: String {
        get { UserDefaults.standard.string(forKey:key) ?? "" }
        set { UserDefaults.standard.set(newValue,forKey:key) }
    }
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier:Self.identifier)
        c.isDiscretionary = false
        c.sessionSendsLaunchEvents = true
        c.httpMaximumConnectionsPerHost = 3
        c.allowsCellularAccess = false
        c.timeoutIntervalForResource = 7 * 86400
        return URLSession(configuration:c,delegate:self,delegateQueue:.main)
    }()
    func restore(_ completion: (() -> Void)? = nil) {
        if let completion { wake.append(completion) }
        // iOS can deliver the session identifier after an ordinary launch
        // with no saved mode, including a late callback after deletion.
        guard !initialized, !mode.isEmpty || completion != nil else { return }
        initialized = true
        busy = true
        Task {
            let existing: [URLSessionTask] = await withCheckedContinuation { continuation in
                session.getAllTasks { tasks in continuation.resume(returning: tasks) }
            }
            for case let task as URLSessionDownloadTask in existing {
                guard let i = index(task), !mode.isEmpty, jobs[i] == nil,
                      task.state == .running || task.state == .suspended else { task.cancel(); continue }
                if mode == "pause", task.state == .running { task.suspend() }
                jobs[i] = task
                received[i] = max(0,task.countOfBytesReceived)
            }
            busy = false
            if mode == "verify" {
                mode = "pause"
                scan()
                message = "Kontrollen blev afbrudt. Tryk på Fortsæt hentning for at kontrollere filerne igen."
            }
            else if mode == "run" {
                // Older versions kept "run" during verification. Avoid a launch loop.
                scan()
                if jobs.isEmpty && done.count == entries.count && !LabMoEPack.installedFiles {
                    mode = "pause"
                    message = "Alle filer er hentet. Tryk på Fortsæt hentning for at kontrollere dem."
                } else {
                    start()
                }
            }
            else { scan(); message = mode == "pause" ? "Hentning sat på pause" : "" }
        }
    }
    private func index(_ task: URLSessionTask) -> Int? {
        guard let tag = task.taskDescription, let i = Int(tag), entries.indices.contains(i),
              task.originalRequest?.url == LabMoEPack.sourceURL.appendingPathComponent(entries[i].0) else { return nil }
        return i
    }
    private func scan() {
        done = Set(entries.indices.filter { i in
            let url = LabMoEPack.staging.appendingPathComponent(entries[i].0)
            return (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) == Int(entries[i].1)
        })
        update()
    }
    private func update() {
        bytes = entries.indices.reduce(Int64(0)) { sum, i in
            sum + (done.contains(i) ? entries[i].1 : min(entries[i].1,received[i] ?? 0))
        }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - sampleTime
        if running, elapsed >= 2 {
            let rate = Double(max(0,bytes - sampleBytes)) / elapsed
            speed = rate > 0 ? ByteCountFormatter.string(fromByteCount:Int64(rate),countStyle:.file) + "/s" : ""
            sampleTime = now
            sampleBytes = bytes
        }
        if running && !failed { message = "\(done.count) af \(entries.count) filer hentet · kun Wi-Fi" }
    }
    func start() {
        guard !busy, !running, !LabMoEPack.changing, !LabMoEPack.installedFiles else { return }
        do {
            var dir = LabMoEPack.staging
            try fm.createDirectory(at:dir.appendingPathComponent("packed_experts"),withIntermediateDirectories:true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try dir.setResourceValues(flags)
            scan()
            if let free = try dir.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               free < LabMoEPack.packageBytes - bytes + 1_073_741_824 {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            mode = "run"
            initialized = true
            sampleTime = ProcessInfo.processInfo.systemUptime
            sampleBytes = bytes
            speed = ""
            running = true
            LabMoEPack.changing = true
            failed = false
            for i in entries.indices where !done.contains(i) {
                let task = jobs[i] ?? session.downloadTask(with:LabMoEPack.sourceURL.appendingPathComponent(entries[i].0))
                task.taskDescription = String(i)
                jobs[i] = task
                if task.state == .suspended { task.resume() }
            }
            update()
            finishIfReady()
        } catch {
            pause()
            message = "Hentning stoppet. " + error.localizedDescription
        }
    }
    func pause() {
        guard !busy else { return }
        mode = "pause"
        running = false
        speed = ""
        LabMoEPack.changing = false
        for task in jobs.values where task.state == .running { task.suspend() }
        message = "Hentning sat på pause"
    }
    func remove() throws {
        guard !running, !busy, !LabMoEPack.changing, !LabVoiceGate.busy else { throw LabVoiceFailure.busy }
        mode = ""
        for task in jobs.values { task.cancel() }
        jobs.removeAll()
        received.removeAll()
        try LabMoEPack.removeLocal()
        done.removeAll()
        bytes = 0
        message = ""
    }
    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                    didWriteData count: Int64, totalBytesWritten total: Int64, totalBytesExpectedToWrite expected: Int64) {
        guard running, let i = index(task), jobs[i]?.taskIdentifier == task.taskIdentifier else { return }
        if total - (received[i] ?? 0) >= 1_048_576 { received[i] = total; update() }
    }
    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard !mode.isEmpty, let i = index(task), busy || jobs[i]?.taskIdentifier == task.taskIdentifier else { return }
        let (path,size,_) = entries[i]
        do {
            guard let http = task.response as? HTTPURLResponse, [200,206].contains(http.statusCode),
                  try location.resourceValues(forKeys:[.fileSizeKey]).fileSize == Int(size) else { throw PhoneModelError.invalidBundle }
            let target = LabMoEPack.staging.appendingPathComponent(path)
            if fm.fileExists(atPath:target.path) { try fm.removeItem(at:target) }
            try fm.moveItem(at:location,to:target)
            done.insert(i)
        } catch {
            failed = true
            message = "En fil kunne ikke gemmes. " + error.localizedDescription
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let i = index(task), jobs[i]?.taskIdentifier == task.taskIdentifier else { return }
        jobs[i] = nil
        received[i] = nil
        if let error { failed = true; message = "Forbindelsen blev afbrudt. " + error.localizedDescription }
        update()
        finishIfReady()
    }
    private func finishIfReady() {
        guard running, !busy, jobs.isEmpty else { return }
        guard done.count == entries.count else {
            pause()
            message = "Nogle filer mangler. Tryk på Fortsæt hentning. Færdige filer bevares."
            return
        }
        busy = true
        speed = ""
        mode = "verify"
        message = "Kontrollerer de hentede filer. Åbn appen igen, hvis kontrollen afbrydes."
        Task {
            defer {
                running = false
                busy = false
                LabMoEPack.changing = false
                if mode.isEmpty { NotificationCenter.default.post(name:.labModelInstalled,object:nil) }
            }
            do {
                try await Task.detached(priority:.utility) { try LabMoEPack.verifyPackage() }.value
                mode = ""
                message = ""
            } catch {
                mode = "pause"
                scan()
                message = "Kontrollen mislykkedes. Fortsæt for at prøve igen. " + error.localizedDescription
            }
        }
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let callbacks = wake
        wake.removeAll()
        for callback in callbacks { callback() }
    }
}
#endif
