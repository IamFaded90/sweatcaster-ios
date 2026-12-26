import CryptoKit
import Foundation
import Observation
import Security

enum GGUFHub {
    struct Repository: Decodable, Identifiable, Sendable {
        private struct Card: Decodable, Sendable {
            let license: String?

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                license = try? fields.decode(String.self, forKey: .license)
            }

            private enum CodingKeys: String, CodingKey { case license }
        }

        private enum Access: Decodable, Equatable, Sendable {
            case open, gated, unknown

            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let flag = try? value.decode(Bool.self) { self = flag ? .gated : .open }
                else if let mode = try? value.decode(String.self), ["auto", "manual"].contains(mode) { self = .gated }
                else { self = .unknown }
            }
        }

        let id: String
        private let pipeline: String?
        private let lastModified: String?
        private let card: Card?
        private let access: Access?

        private enum CodingKeys: String, CodingKey {
            case id, lastModified
            case pipeline = "pipeline_tag", card = "cardData", access = "gated"
        }

        var cardURL: URL? { GGUFHub.modelCardURL(id) }
        var license: String? { card?.license }
        var modifiedOn: Date? {
            guard let lastModified else { return nil }
            return try? Date.ISO8601FormatStyle(includingFractionalSeconds: lastModified.contains(".")).parse(lastModified)
        }
        var requiresAccess: Bool { access == .gated }

        var purpose: String {
            switch pipeline {
            case "text-generation", "text2text-generation", "conversational": "Chat og tekst"
            case "image-text-to-text", "visual-question-answering", "image-to-text": "Billedanalyse"
            case "text-to-image", "image-to-image": "Billedgenerering"
            case "text-to-video", "image-to-video": "Videogenerering"
            case "text-to-speech", "text-to-audio": "Tekst til tale eller lyd"
            case "automatic-speech-recognition": "Tale til tekst"
            case "feature-extraction", "sentence-similarity": "Embeddings og tekstsammenligning"
            case "text-classification", "token-classification": "Klassificering af tekst"
            case "translation": "Oversættelse"
            case "summarization": "Resuméer"
            case "question-answering": "Spørgsmål og svar"
            case "fill-mask": "Udfyldning af tekst"
            case "image-classification", "object-detection": "Billedgenkendelse"
            default: "Formål ikke oplyst"
            }
        }

        var offersTextOnly: Bool { pipeline == "image-text-to-text" }

        var canTryTextGGUF: Bool {
            switch pipeline {
            case nil, "", "text-generation", "text2text-generation", "conversational", "image-text-to-text": true
            default: false
            }
        }
    }

    struct Detail: Sendable {
        let repository: Repository
        let files: [File]
    }

    struct File: Codable, Equatable, Identifiable, Sendable {
        let repository: String
        let revision: String
        let name: String
        let bytes: Int64
        let sha256: String
        var id: String { repository + "/" + revision + "/" + name }
        var requiredStorage: Int64 { bytes + 100_000_000 }
        var isCatalogMiniCPM: Bool {
            repository == GGUFHub.miniCPM.repository && name == GGUFHub.miniCPM.name &&
                bytes == GGUFHub.miniCPM.bytes && sha256 == GGUFHub.miniCPM.sha256
        }
        var catalogFolder: UUID? {
            if self == GGUFHub.liquid8 { return GGUFHub.liquidFolder }
            if self == GGUFHub.gemma4E4 { return GGUFHub.gemmaFolder }
            if isCatalogMiniCPM { return GGUFPhoneModel.miniCPMFolder }
            if repository == Qwen35HauhauCS.repository, revision == Qwen35HauhauCS.revision,
               name == Qwen35HauhauCS.filename, bytes == Qwen35HauhauCS.bytes, sha256 == Qwen35HauhauCS.sha256 {
                return Qwen35HauhauCS.folder
            }
            if repository == Dolphin8B.repository, revision == Dolphin8B.revision,
               name == Dolphin8B.filename, bytes == Dolphin8B.bytes, sha256 == Dolphin8B.sha256 {
                return Dolphin8B.folder
            }
            return nil
        }
    }

    static let miniCPM = File(repository: "openbmb/MiniCPM5-1B-GGUF",
                              revision: "5385560dd3e232bcc3577fd9442c332cad2facbd",
                              name: "MiniCPM5-1B-Q4_K_M.gguf", bytes: 688_065_920,
                              sha256: "81b64d05a23b17b34c475f42b3e72fbde62d4b92cc34541f7a8031d0752deafa")
    static let qwenHauhau = File(repository: Qwen35HauhauCS.repository, revision: Qwen35HauhauCS.revision,
                                name: Qwen35HauhauCS.filename, bytes: Qwen35HauhauCS.bytes, sha256: Qwen35HauhauCS.sha256)
    static let dolphin8B = File(repository: Dolphin8B.repository, revision: Dolphin8B.revision,
                               name: Dolphin8B.filename, bytes: Dolphin8B.bytes, sha256: Dolphin8B.sha256)

    static let liquidFolder = UUID(uuidString: "11b96c05-a436-4d54-bd5c-15628c16b870")!
    static let gemmaFolder = UUID(uuidString: "734e6162-7aa4-402c-90b6-6d3fc83edd22")!
    static let liquid8 = File(repository: "LiquidAI/LFM2.5-8B-A1B-GGUF",
        revision: "49c14831707011e64d70b2ebd8462ba08d608434",
        name: "LFM2.5-8B-A1B-Q4_K_M.gguf", bytes: 5_155_564_768,
        sha256: "4923ec14f06b968b74d663e5949867d2d9c3bf13a20b8be1a9f9af39989b2bb0")
    static let gemma4E4 = File(repository: "unsloth/gemma-4-E4B-it-GGUF",
        revision: "bfc15c382204943c3a8fff0c750b94ae2364d7a3",
        name: "gemma-4-E4B-it-Q4_K_M.gguf", bytes: 4_977_171_584,
        sha256: "85a896a047553e842f25297ee5b031d64ff30147d9c4af17b1e4b394cd1fab87")

    static func catalogFile(in folder: UUID) -> File? {
        switch folder {
        case liquidFolder: liquid8
        case gemmaFolder: gemma4E4
        case GGUFPhoneModel.miniCPMFolder: miniCPM
        case Qwen35HauhauCS.folder: qwenHauhau
        case Dolphin8B.folder: dolphin8B
        default: nil
        }
    }

    enum Failure: Error {
        case request, credentials, invalidHash, invalidModelCard, rateLimited

        var message: String {
            switch self {
            case .request: "Kunne ikke hente modeller fra Hugging Face. Tjek forbindelsen og prøv igen."
            case .credentials: "Modellen kræver adgang på Hugging Face. Acceptér vilkårene dér, og gem en læsenøgle."
            case .invalidHash: "Den hentede model stemmer ikke med originalen. Hent den igen."
            case .invalidModelCard: "Indsæt adressen til selve modelkortet på huggingface.co, eller skriv udgiver/model."
            case .rateLimited: "Hugging Face har nået sin forespørgselsgrænse. Prøv igen om lidt."
            }
        }
    }

    private struct ModelInfo: Decodable {
        struct Sibling: Decodable {
            struct LFS: Decodable { let sha256: String? }
            let rfilename: String
            let size: Int64?
            let lfs: LFS?
        }
        let sha: String
        let siblings: [Sibling]
        let repository: Repository

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            sha = try fields.decode(String.self, forKey: .sha)
            siblings = try fields.decodeIfPresent([Sibling].self, forKey: .siblings) ?? []
            repository = try Repository(from: decoder)
        }

        private enum CodingKeys: String, CodingKey { case sha, siblings }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let origin = URL(string: "https://huggingface.co")!
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private static func repoComponents(_ value: String) -> [String]? {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts.allSatisfy({
            (1...96).contains($0.count) && $0 != "." && $0 != ".." &&
                $0.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
                    (97...122).contains($0) || [45, 46, 95].contains($0) }
        }) else { return nil }
        return parts
    }

    static func modelCardRepository(_ input: String) throws -> String {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if modelCardURL(raw) != nil { return raw }
        guard raw.count <= 400, let parts = URLComponents(string: raw),
              parts.scheme?.lowercased() == "https", parts.host?.lowercased() == origin.host,
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.percentEncodedPath.hasPrefix("/") else { throw Failure.invalidModelCard }
        var repository = String(parts.percentEncodedPath.dropFirst())
        if repository.hasSuffix("/") { repository.removeLast() }
        guard modelCardURL(repository) != nil else { throw Failure.invalidModelCard }
        return repository
    }

    static func modelCardURL(_ repository: String) -> URL? {
        guard let parts = repoComponents(repository),
              !["api", "collections", "datasets", "docs", "models", "organizations", "spaces"]
                .contains(parts[0].lowercased()) else { return nil }
        return parts.reduce(origin) { $0.appending(component: $1) }
    }

    static func search(_ query: String, recent: Bool = false) async throws -> [Repository] {
        var items: [URLQueryItem] = [.init(name: "filter", value: "gguf"), .init(name: "limit", value: "25"),
                                     .init(name: "expand[]", value: "pipeline_tag"), .init(name: "expand[]", value: "lastModified")]
        if !query.isEmpty { items.append(.init(name: "search", value: query)) }
        if recent {
            items += [.init(name: "pipeline_tag", value: "text-generation"),
                      .init(name: "sort", value: "lastModified"), .init(name: "direction", value: "-1")]
        }
        var url = URLComponents(url: origin.appending(path: "api/models"), resolvingAgainstBaseURL: false)!
        url.queryItems = items
        let results: [Repository] = try await json(url.url!)
        return results.filter { $0.cardURL != nil }
    }

    static func model(in repository: String) async throws -> Detail {
        guard modelCardURL(repository) != nil, let path = repoComponents(repository) else { throw Failure.invalidModelCard }
        let base = path.reduce(origin.appending(path: "api/models")) { $0.appending(component: $1) }
        var url = URLComponents(url: base.appending(path: "revision/main"), resolvingAgainstBaseURL: false)!
        url.queryItems = [.init(name: "blobs", value: "true")]
        let info: ModelInfo
        do {
            info = try await json(url.url!)
        } catch Failure.credentials {
            guard let token = GGUFHubKey.load() else { throw Failure.credentials }
            info = try await json(url.url!, token: token)
        }
        return try modelDetail(info, repository: repository)
    }

    private static func modelDetail(_ info: ModelInfo, repository: String) throws -> Detail {
        guard validHex(info.sha, length: 40), info.repository.id.lowercased() == repository.lowercased() else {
            throw Failure.request
        }
        let files: [File] = info.siblings.compactMap { sibling -> File? in
            guard GGUFPhoneModel.validFileName(sibling.rfilename),
                  let size = sibling.size, (24...GGUFPhoneModel.maximumBytes).contains(size),
                  let hash = sibling.lfs?.sha256, validHex(hash, length: 64) else { return nil }
            return File(repository: info.repository.id, revision: info.sha, name: sibling.rfilename, bytes: size, sha256: hash)
        }.sorted { lhs, rhs in
            let left = lhs.name.localizedCaseInsensitiveContains("Q4_K_M")
            let right = rhs.name.localizedCaseInsensitiveContains("Q4_K_M")
            return left == right ? lhs.bytes < rhs.bytes : left
        }
        return Detail(repository: info.repository, files: info.repository.canTryTextGGUF ? files : [])
    }

    private static func validHex(_ value: String, length: Int) -> Bool {
        value.utf8.count == length && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func json<T: Decodable>(_ url: URL, token: String? = nil) async throws -> T {
        var request = URLRequest(url: url)
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.request }
        if [401, 403].contains(http.statusCode) { throw Failure.credentials }
        if http.statusCode == 429 { throw Failure.rateLimited }
        guard http.statusCode == 200, data.count <= 2_000_000 else { throw Failure.request }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func signedLink(for file: File) async throws -> URL {
        guard let path = repoComponents(file.repository), validHex(file.revision, length: 40),
              GGUFPhoneModel.validFileName(file.name) else { throw Failure.request }
        let base = path.reduce(origin) { $0.appending(component: $1) }
        let url = base.appending(path: "resolve").appending(component: file.revision).appending(component: file.name)
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let (_, response) = try await session.data(for: request)
        guard var http = response as? HTTPURLResponse else { throw Failure.request }
        var usedSavedKey = false
        if [401, 403].contains(http.statusCode), let token = GGUFHubKey.load() {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            usedSavedKey = true
            let (_, authorized) = try await session.data(for: request)
            guard let authorized = authorized as? HTTPURLResponse else { throw Failure.request }
            http = authorized
        }
        if [401, 403].contains(http.statusCode) { throw Failure.credentials }
        if http.statusCode == 429 { throw Failure.rateLimited }
        if http.statusCode == 200, !usedSavedKey { return url }
        guard (300..<400).contains(http.statusCode),
              let location = http.value(forHTTPHeaderField: "Location"),
              let target = URL(string: location, relativeTo: url)?.absoluteURL, permittedHost(target) else {
            throw Failure.request
        }
        return target
    }

    static func permittedHost(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        return host == "huggingface.co" || host.hasSuffix(".huggingface.co") || host.hasSuffix(".hf.co")
    }
}

enum GGUFHubKey {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "FadedAI Hugging Face",
         kSecAttrAccount as String: "read"]
    }

    static func load() -> String? {
        var filter = query
        filter[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(filter as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ input: String) throws {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("hf_"), CloudModelKey.isValid(key) else { throw APIError.input }
        let data = Data(key.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw APIError.storage }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw APIError.storage }
    }

    static func remove() { SecItemDelete(query as CFDictionary) }
}

@MainActor @Observable final class GGUFModelDownloads {
    static let shared = GGUFModelDownloads()
    static let backgroundIdentifier = "dk.fadedai.gguf-download"
    private static let pendingKey = "fadedai.gguf.pending"

    struct Pending: Codable, Equatable, Sendable {
        let uuid: UUID
        let file: GGUFHub.File
        let attemptID: UUID?
        var installationID: UUID { file.catalogFolder ?? uuid }
        var taskDescription: String { ModelTransferPolicy.taskDescription(downloadID: uuid, attemptID: attemptID) }
    }

    private(set) var pending: Pending?
    private(set) var progress: Double?
    private(set) var interrupted = false
    private(set) var isPausing = false
    private(set) var notice: String?
    private(set) var noticeFile: GGUFHub.File?
    private(set) var revision = 0
    private let delegate = GGUFDownloadDelegate()
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var backgroundCompletion: (() -> Void)?
    @ObservationIgnored private lazy var session: URLSession = {
        delegate.deliver = { [weak self] event in
            DispatchQueue.main.async { self?.receive(event) }
        }
        let config = URLSessionConfiguration.background(withIdentifier: Self.backgroundIdentifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }()

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.pendingKey),
           let saved = try? JSONDecoder().decode(Pending.self, from: data) {
            pending = saved
            delegate.track(saved)
        }
    }

    func activate() {
        guard let pending else { return }
        let downloadSession = session
        Task {
            let items = await downloadSession.allTasks
            guard self.pending == pending, preparing == nil, !isPausing else { return }
            if isInstalled(pending) {
                clear(pending, notice: "Modellen er klar på iPhone.")
            } else if !items.contains(where: { $0.taskDescription == pending.taskDescription }) {
                interrupted = true
            }
        }
    }

    func start(_ file: GGUFHub.File) {
        guard pending == nil else { return }
        noticeFile = file
        if let folder = file.catalogFolder, GGUFPhoneModel.installed(folder) != nil {
            notice = "Modellen er allerede hentet."
            return
        }
        guard canStartFresh(file) else {
            notice = "Der er for lidt ledig plads til modellen."
            return
        }
        enqueue(file, downloadID: UUID())
    }

    func resume() {
        guard interrupted, !isPausing, preparing == nil, let pending else { return }
        enqueue(pending.file, downloadID: pending.uuid)
    }

    func pause() {
        guard let pending, !isPausing, !interrupted else { return }
        isPausing = true; preparing?.cancel(); notice = "Gemmer downloadposition…"
        Task {
            for task in await session.allTasks where task.taskDescription == pending.taskDescription {
                if let download = task as? URLSessionDownloadTask {
                    let data: Data? = await withCheckedContinuation { continuation in download.cancel { continuation.resume(returning: $0) } }
                    if let data {
                        delegate.saveResumeData(data, from: pending, status: (download.response as? HTTPURLResponse)?.statusCode)
                    }
                } else { task.cancel() }
            }
            guard self.pending == pending else { return }
            isPausing = false; interrupted = true
            notice = "Hentningen er på pause. Tryk Fortsæt. Serveren afgør, om den afbrudte fil kan fortsættes fra samme sted."
        }
    }

    func cancel() {
        guard let pending else { return }
        preparing?.cancel()
        preparing = nil
        let downloadSession = session
        clear(pending, notice: "Download stoppet.")
        Task {
            for task in await downloadSession.allTasks where task.taskDescription == pending.taskDescription {
                task.cancel()
            }
        }
    }

    private func canStartFresh(_ file: GGUFHub.File) -> Bool {
        PhoneModels.hasDownloadSpace(bytes: file.requiredStorage)
    }

    private func isInstalled(_ entry: Pending) -> Bool {
        GGUFPhoneModel.installed(entry.installationID) != nil ||
            (entry.installationID != entry.uuid && GGUFPhoneModel.installed(entry.uuid) != nil)
    }

    private func enqueue(_ file: GGUFHub.File, downloadID: UUID) {
        let entry = Pending(uuid: downloadID, file: file, attemptID: UUID())
        pending = entry
        delegate.track(entry)
        // The previous attempt can finish installing just before it loses the delegate slot.
        if isInstalled(entry) {
            clear(entry, notice: "Modellen er klar på iPhone.")
            return
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(entry), forKey: Self.pendingKey)
        interrupted = false
        progress = nil
        noticeFile = entry.file
        notice = nil
        preparing = Task {
            defer { if pending == entry { preparing = nil } }
            do {
                let task: URLSessionDownloadTask
                if let data = delegate.takeResumeData(entry.uuid) {
                    task = session.downloadTask(withResumeData: data)
                } else {
                    progress = 0
                    guard canStartFresh(entry.file) else { throw CocoaError(.fileWriteOutOfSpace) }
                    let url = try await GGUFHub.signedLink(for: entry.file)
                    try Task.checkCancellation()
                    task = session.downloadTask(with: url)
                }
                guard pending == entry, !Task.isCancelled else { task.cancel(); return }
                task.taskDescription = entry.taskDescription
                task.resume()
            } catch is CancellationError {
                return
            } catch {
                guard pending == entry, !Task.isCancelled else { return }
                interrupted = true
                if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
                    notice = "Der er for lidt ledig plads til at starte hentningen forfra."
                } else {
                    notice = (error as? GGUFHub.Failure)?.message ?? GGUFHub.Failure.request.message
                }
            }
        }
    }

    func handleBackgroundEvents(completion: @escaping () -> Void) {
        backgroundCompletion = completion
        _ = session
    }

    func notifyCatalogChange() { revision += 1 }

    private func receive(_ event: GGUFDownloadDelegate.Event) {
        if case .finishedEvents = event {
            let completion = backgroundCompletion
            backgroundCompletion = nil
            completion?()
            return
        }
        guard let pending else { return }
        switch event {
        case let .progress(description, value) where description == pending.taskDescription && !interrupted:
            progress = max(progress ?? 0, value)
        case let .installed(description) where description == pending.taskDescription:
            clear(pending, notice: "Modellen er klar på iPhone.")
        case let .failed(description, message) where description == pending.taskDescription && !isPausing && !interrupted:
            interrupted = true
            notice = message
        default:
            break
        }
    }

    private func clear(_ entry: Pending, notice: String) {
        delegate.track(nil)
        _ = delegate.takeResumeData(entry.uuid)
        UserDefaults.standard.removeObject(forKey: Self.pendingKey)
        pending = nil
        progress = nil
        interrupted = false
        isPausing = false
        noticeFile = entry.file
        self.notice = notice
        revision += 1
    }
}

private final class GGUFDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case progress(String, Double), installed(String), failed(String, String), finishedEvents
    }

    var deliver: ((Event) -> Void)?
    private let lock = NSLock()
    private var active: GGUFModelDownloads.Pending?

    func track(_ entry: GGUFModelDownloads.Pending?) { lock.withLock { active = entry } }

    private func resumeURL(_ id: UUID) -> URL {
        GGUFPhoneModel.root.appending(component: ".resume-" + id.uuidString)
    }

    func takeResumeData(_ id: UUID) -> Data? {
        lock.withLock {
            let path = resumeURL(id)
            defer { try? FileManager.default.removeItem(at: path) }
            return try? Data(contentsOf: path)
        }
    }

    func saveResumeData(_ data: Data, from entry: GGUFModelDownloads.Pending, status: Int?) {
        lock.withLock {
            guard active == entry else { return }
            storeResumeData(data, downloadID: entry.uuid, status: status)
        }
    }

    private func storeResumeData(_ data: Data?, downloadID: UUID, status: Int?) {
        let path = resumeURL(downloadID)
        if let status, ModelTransferPolicy.requiresFreshRequest(status: status) {
            try? FileManager.default.removeItem(at: path)
        }
        guard let data, ModelTransferPolicy.keepResumeData(bytes: data.count, status: status) else { return }
        try? FileManager.default.createDirectory(at: GGUFPhoneModel.root, withIntermediateDirectories: true)
        try? data.write(to: path, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let description = downloadTask.taskDescription,
              let expected = lock.withLock({ active?.taskDescription == description ? active?.file.bytes : nil }) else { return }
        guard let value = ModelTransferPolicy.progress(written: totalBytesWritten, expected: expected) else { downloadTask.cancel(); return }
        deliver?(.progress(description, value))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let description = downloadTask.taskDescription, let entry = lock.withLock({ active }),
              entry.taskDescription == description else { return }
        do {
            guard let http = downloadTask.response as? HTTPURLResponse,
                  [200, 206].contains(http.statusCode), GGUFHub.permittedHost(http.url),
                  try GGUFPhoneModel.fileSize(location) == entry.file.bytes else { throw GGUFHub.Failure.request }
            let handle = try FileHandle(forReadingFrom: location)
            defer { try? handle.close() }
            var hash = SHA256()
            while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                guard lock.withLock({ active == entry }) else { return }
                hash.update(data: chunk)
            }
            let digest = hash.finalize().map { String(format: "%02x", Int($0)) }.joined()
            guard digest == entry.file.sha256 else { throw GGUFHub.Failure.invalidHash }
            try lock.withLock {
                guard active == entry else { throw CancellationError() }
                try GGUFPhoneModel.put(location, uuid: entry.installationID, filename: entry.file.name, moving: true)
            }
            deliver?(.installed(description))
        } catch is CancellationError {
            return
        } catch {
            deliver?(.failed(description, (error as? GGUFHub.Failure)?.message ?? "Modelfilen kunne ikke gemmes."))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let description = task.taskDescription else { return }
        let tracked = lock.withLock {
            guard let active, active.taskDescription == description else { return false }
            storeResumeData((error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
                            downloadID: active.uuid, status: (task.response as? HTTPURLResponse)?.statusCode)
            return true
        }
        if tracked { deliver?(.failed(description, "Download afbrudt. Tryk Fortsæt for at prøve igen.")) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { deliver?(.finishedEvents) }
}
