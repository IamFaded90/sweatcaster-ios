import Darwin
import FadedAILlamaRuntime
import Foundation

struct GGUFPhoneModel: Identifiable, Sendable {
    static let prefix = "gguf:"
    static let miniCPMFolder = UUID(uuidString: "8e646703-e08f-492d-9074-3fde197f2cd4")!
    static var miniCPMID: String { prefix + miniCPMFolder.uuidString.lowercased() }
    static let maximumBytes: Int64 = 20 * 1_073_741_824
    static let root = URL.applicationSupportDirectory.appending(path: "GGUFModels", directoryHint: .isDirectory)

    let uuid: UUID
    let url: URL
    let bytes: Int64
    var id: String { Self.prefix + uuid.uuidString.lowercased() }
    var name: String {
        if isQwenHauhau { return Qwen35HauhauCS.name }
        if isDolphin8B { return Dolphin8B.name }
        if uuid == Self.miniCPMFolder { return "MiniCPM5 1B" }
        return OfflineAgentModels.matches(self) ? "Qwen3 4B · samtale" : url.deletingPathExtension().lastPathComponent
    }
    var isQwenHauhau: Bool { Qwen35HauhauCS.matches(filename: url.lastPathComponent, bytes: bytes) }
    var isDolphin8B: Bool { Dolphin8B.matches(filename: url.lastPathComponent, bytes: bytes) }
    var usesCompactQwenProfile: Bool {
        PhoneMemoryBudget.CompactQwen9B.matches(filename: url.lastPathComponent, bytes: bytes)
    }
    var memoryEstimateMiB: UInt64 { requiredMemoryMiB(taskMode: false) }

    func requiredMemoryMiB(taskMode: Bool) -> UInt64 {
        PhoneMemoryBudget.ggufRequiredMiB(bytes: bytes, filename: url.lastPathComponent, taskMode: taskMode)
    }
    var contextWindow: UInt32 {
        if isQwenHauhau { return Qwen35HauhauCS.contextTokens }
        return OfflineAgentModels.matches(self) ? 4_096 : 2_048
    }

    func chatPrompt(from formatted: String) -> String {
        if isQwenHauhau || usesCompactQwenProfile { return Qwen35HauhauCS.nonThinkingPrompt(formatted) }
        guard uuid == Self.miniCPMFolder ||
            (url.lastPathComponent == GGUFHub.miniCPM.name && bytes == GGUFHub.miniCPM.bytes) else { return formatted }
        // MiniCPM's template includes BOS even though its tokenizer does not add it.
        let prompt = formatted.hasPrefix("<s>") ? formatted : "<s>" + formatted
        return prompt.hasSuffix("<|im_start|>assistant\n") ? prompt + "<think>\n\n</think>\n\n" : prompt
    }

    static var installed: [Self] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            UUID(uuidString: folder.lastPathComponent).flatMap { installed($0) }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func installed(id: String) -> Self? {
        guard id.hasPrefix(prefix), let uuid = UUID(uuidString: String(id.dropFirst(prefix.count))) else { return nil }
        return installed(uuid)
    }

    static func installed(_ uuid: UUID) -> Self? {
        let folder = path(for: uuid)
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]
        guard let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true,
              folder.resolvingSymlinksInPath().deletingLastPathComponent().path == root.resolvingSymlinksInPath().path,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)
        else { return nil }

        let catalog = GGUFHub.catalogFile(in: uuid)
        for file in files where validFileName(file.lastPathComponent) {
            guard let bytes = try? fileSize(file), (try? validateHeader(file)) != nil else { continue }
            if let catalog, bytes != catalog.bytes || file.lastPathComponent != catalog.name { continue }
            return Self(uuid: uuid, url: file, bytes: bytes)
        }
        return nil
    }

    static func path(for uuid: UUID) -> URL {
        root.appending(path: uuid.uuidString.lowercased(), directoryHint: .isDirectory)
    }

    static func fileSize(_ source: URL) throws -> Int64 {
        let info = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, (24...maximumBytes).contains(Int64(size)) else { throw PhoneModelError.invalidBundle }
        return Int64(size)
    }

    static func validateHeader(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 24), data.count == 24, data.prefix(4) == Data("GGUF".utf8) else {
            throw PhoneModelError.invalidBundle
        }
        let version = data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) }
        let tensors = data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self)) }
        guard [2, 3].contains(version), (1...100_000).contains(tensors) else { throw PhoneModelError.invalidBundle }
    }

    static func validFileName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return name.utf8.count <= 180 && !name.hasPrefix(".") && lower.hasSuffix(".gguf") &&
            !lower.contains("mmproj") && lower.range(of: #"-\d{5}-of-\d{5}\.gguf$"#, options: .regularExpression) == nil &&
            !name.contains("/") && !name.contains("\\") && !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    static func put(_ source: URL, uuid: UUID, filename: String, moving: Bool) throws {
        guard validFileName(filename) else { throw PhoneModelError.invalidBundle }
        let bytes = try fileSize(source)
        try validateHeader(source)
        if !moving && !PhoneModels.hasDownloadSpace(bytes: bytes + 100_000_000) { throw APIError.storage }
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let stage = root.appending(path: ".install-" + UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let payload = stage.appending(path: filename)
        if moving { try fm.moveItem(at: source, to: payload) }
        else { try fm.copyItem(at: source, to: payload) }
        guard try fileSize(payload) == bytes else { throw PhoneModelError.invalidBundle }
        var staging = stage
        var properties = URLResourceValues()
        properties.isExcludedFromBackup = true
        try staging.setResourceValues(properties)
        let destination = path(for: uuid)
        if fm.fileExists(atPath: destination.path) {
            let existing = try destination.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            // An incomplete catalog installation is repaired only after the new weights are staged.
            guard GGUFHub.catalogFile(in: uuid) != nil, installed(uuid) == nil,
                  existing.isDirectory == true, existing.isSymbolicLink != true else { throw PhoneModelError.invalidBundle }
            _ = try fm.replaceItemAt(destination, withItemAt: stage, options: .usingNewMetadataOnly)
        } else {
            try fm.moveItem(at: stage, to: destination)
        }
    }

    static func importFile(_ source: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        try put(source, uuid: UUID(), filename: source.lastPathComponent, moving: false)
    }
}

/// One RAM-only slot, owned by the ordinary chat. A fresh llama context writes it before any user tokens are evaluated.
final class PhonePromptCache: @unchecked Sendable {
    static let instructions = "Besvar brugerens seneste besked direkte. En hilsen skal bare have en kort hilsen som svar. "
        + "Brug tidligere beskeder, når de er relevante. Du udfører ingen opgaver på PC’en. Svarpræferencer:"
    static let miniCPMPrefix = "<s><|im_start|>system\n" + instructions
    static let maximumBytes = 4 * 1_024 * 1_024

    struct Scope: Sendable {
        let sessionID: UUID
        let cache: PhonePromptCache
    }

    struct Key: Equatable {
        let sessionID: UUID
        let modelHash: String
        let tokens: [Int32]
    }

    private struct Entry {
        let key: Key
        let state: Data
        let generation: UUID
        let expiry: ContinuousClock.Instant
    }

    private let lock = NSLock()
    private let idleLifetime: Duration
    private var entry: Entry?
    private var releaseTask: Task<Void, Never>?

    init(idleLifetime: Duration = .seconds(120)) {
        self.idleLifetime = idleLifetime
    }

    deinit { releaseTask?.cancel() }

    static func commonTokens(publicPrefix: [Int32], prompt: [Int32]) -> [Int32] {
        var length = 0
        // Stop before a public token that merges with the variable suffix during tokenization.
        while length < publicPrefix.count, length < prompt.count, publicPrefix[length] == prompt[length] { length += 1 }
        guard length > 0, length < prompt.count else { return [] }
        return Array(publicPrefix.prefix(length))
    }

    func state(for key: Key, now: ContinuousClock.Instant = .now) -> Data? {
        lock.withLock {
            guard let entry else { return nil }
            guard now < entry.expiry else {
                clearLocked()
                return nil
            }
            guard entry.key == key else { return nil }
            holdLocked(entry.state, for: key, now: now)
            return entry.state
        }
    }

    func save(_ state: Data, for key: Key, now: ContinuousClock.Instant = .now) {
        guard !state.isEmpty, state.count <= Self.maximumBytes else { return }
        lock.withLock { holdLocked(state, for: key, now: now) }
    }

    // The generation check follows Kilde's IdleSessions logic. A timer from a
    // previous use cannot release a refreshed entry. Active decoding owns its
    // own Data value and native context, independent of this idle cache.
    private func holdLocked(_ state: Data, for key: Key, now: ContinuousClock.Instant) {
        releaseTask?.cancel()
        let generation = UUID()
        let deadline = now.advanced(by: idleLifetime)
        entry = .init(key: key, state: state, generation: generation, expiry: deadline)
        releaseTask = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: ContinuousClock()) } catch { return }
            self?.release(generation)
        }
    }

    private func release(_ generation: UUID) {
        lock.withLock {
            guard entry?.generation == generation else { return }
            clearLocked()
        }
    }

    private func clearLocked() {
        entry = nil
        releaseTask?.cancel()
        releaseTask = nil
    }
}

/// Input partitions adapted from Kilde's TokenUsage using only counters from
/// the local runtime. Prefix tokens cannot be cached-read and cached-write
/// during the same run.
struct PhoneInferenceTokenUsage: Sendable, Equatable {
    let newInput: Int
    let cachedInput: Int
    let cacheWrites: Int
    let output: Int

    init?(totalInput: Int, cachedRead: Int, cachedWrite: Int, output: Int) {
        guard totalInput >= 0, cachedRead >= 0, cachedWrite >= 0, output >= 0,
              cachedRead <= totalInput, cachedWrite <= totalInput - cachedRead else { return nil }
        newInput = totalInput - cachedRead - cachedWrite
        cachedInput = cachedRead
        cacheWrites = cachedWrite
        self.output = output
    }
}

enum PhoneObjectFormat {
    // llama.cpp b8668, grammars/json.gbnf. See FadedAI-GitHub-Notices.txt.
    // Constrains syntax only. Authorization and evidence stay in the agent.
    static let grammar = #"""
root   ::= object
value  ::= object | array | string | number | ("true" | "false" | "null") ws

object ::=
  "{" ws (
            string ":" ws value
    ("," ws string ":" ws value)*
  )? "}" ws

array  ::=
  "[" ws (
            value
    ("," ws value)*
  )? "]" ws

string ::=
  "\"" (
    [^"\\\x7F\x00-\x1F] |
    "\\" (["\\bfnrt] | "u" [0-9a-fA-F]{4}) # escapes
  )* "\"" ws

number ::= ("-"? ([0-9] | [1-9] [0-9]{0,15})) ("." [0-9]+)? ([eE] [-+]? [0-9] [0-9]{0,15})? ws

# Optional space: by convention, applied in this grammar after literal chars when allowed
ws ::= | " " | "\n" [ \t]{0,20}
"""#
    struct Part: Equatable {
        let text: String
        let template: Bool
    }
    // Render the template over placeholders first, then tokenize each payload
    // with special-token recognition disabled, including past turns and sources.
    static func parts(_ template: String, contents: [String]) -> [Part]? {
        var remainder = template[...]
        var parts = [Part]()
        for (index, content) in contents.enumerated() {
            let key = marker(index)
            guard let match = remainder.range(of: key) else { return nil }
            parts.append(Part(text: String(remainder[..<match.lowerBound]), template: true))
            parts.append(Part(text: content, template: false))
            remainder = remainder[match.upperBound...]
        }
        parts.append(Part(text: String(remainder), template: true))
        return parts
    }
    static func marker(_ index: Int) -> String { "FADEDAI_MESSAGE_SLOT_\(index)_END" }
}

/// A replacement at the same path must not inherit the previous model's weights.
/// Only the known XXS profile participates in this short-lived optimization.
struct PhoneWeightIdentity: Equatable, Sendable {
    let path: String
    let volume: UInt64
    let inode: UInt64
    let modified: Date
    let coldMiB: UInt64

    init?(url: URL, bytes: Int64, volume: UInt64, inode: UInt64, modified: Date) {
        let name = url.lastPathComponent
        guard PhoneMemoryBudget.CompactQwen9B.isXXS(filename: name, bytes: bytes) else { return nil }
        self.path = url.standardizedFileURL.path
        self.volume = volume
        self.inode = inode
        self.modified = modified
        coldMiB = PhoneMemoryBudget.ggufRequiredMiB(bytes: bytes, filename: name, taskMode: true)
    }
}

/// Single-owner handoff, never a pool of contexts. Only an idle weight owner
/// can be taken. Invalidation also revokes the active borrower's right to put
/// weights back, without freeing native memory underneath a running prediction.
final class PhoneWeightCache<Weights: AnyObject & Sendable>: @unchecked Sendable {
    struct Borrow: Sendable {
        fileprivate let generation: UUID
        fileprivate let key: PhoneWeightIdentity?
        let weights: Weights?

        func minimumMiB(cold: UInt64) -> UInt64 {
            guard weights != nil, key?.coldMiB == cold else { return cold }
            return PhoneMemoryBudget.CompactQwen9B.overheadMiB
        }
    }

    private struct Idle {
        let key: PhoneWeightIdentity
        let weights: Weights
        let deadline: ContinuousClock.Instant
    }
    private let lock = NSLock()
    private let lifetime: Duration
    private var generation = UUID()
    private var idle: Idle?
    private var expiry: Task<Void, Never>?

    init(lifetime: Duration = .seconds(8)) { self.lifetime = lifetime }

    /// Browsing candidates must not evict the previous model, extend its lifetime
    /// or invalidate a running prediction. Only the queue may commit to a switch.
    func estimateMiB(for key: PhoneWeightIdentity?, cold: UInt64, available: UInt64,
                     now: ContinuousClock.Instant = .now) -> UInt64 {
        lock.withLock {
            guard key?.coldMiB == cold, reusable(key, available: available, now: now) else { return cold }
            return PhoneMemoryBudget.CompactQwen9B.overheadMiB
        }
    }

    /// Keep the previous owner alive until after unlocking. Releasing a native
    /// model can wait for Metal. A UI estimate must not block behind that work.
    /// No background cleanup races the next memory admission check.
    private func changingIdle<T>(_ update: () -> T) -> T {
        lock.lock()
        let previous = idle?.weights
        defer {
            lock.unlock()
            withExtendedLifetime(previous) {}
        }
        return update()
    }

    /// The queue may reserve only the context/scratch allowance on a live hit.
    /// Calling this for another job (nil) evicts the weights before its RAM check.
    func minimumMiB(for key: PhoneWeightIdentity?, cold: UInt64, available: UInt64,
                    now: ContinuousClock.Instant = .now) -> UInt64 {
        changingIdle {
            guard key?.coldMiB == cold, reusable(key, available: available, now: now) else {
                clearLocked()
                return cold
            }
            return PhoneMemoryBudget.CompactQwen9B.overheadMiB
        }
    }

    /// Recheck expiry and headroom at the actual load. A prior queue estimate
    /// does not authorize a cold load with the smaller warm budget.
    func take(for key: PhoneWeightIdentity?, available: UInt64,
              now: ContinuousClock.Instant = .now) -> Borrow {
        changingIdle {
            let weights = reusable(key, available: available, now: now) ? idle?.weights : nil
            clearLocked()
            return Borrow(generation: generation, key: key, weights: weights)
        }
    }

    func store(_ weights: Weights, after borrow: Borrow, available: UInt64,
               now: ContinuousClock.Instant = .now, policy: PhoneMemoryBudget.IdlePolicy = .normal) {
        changingIdle {
            guard generation == borrow.generation, let key = borrow.key else { return }
            clearLocked()
            guard policy != .discard, available >= PhoneMemoryBudget.CompactQwen9B.overheadMiB * 1_048_576 else { return }
            let deadline = now.advanced(by: policy == .brief ? min(lifetime, .seconds(3)) : lifetime)
            let token = generation
            idle = Idle(key: key, weights: weights, deadline: deadline)
            expiry = Task.detached { [weak self] in
                do { try await Task.sleep(until: deadline, clock: ContinuousClock()) } catch { return }
                self?.expire(token)
            }
        }
    }

    func clear() { changingIdle { clearLocked() } }

    private func expire(_ token: UUID) {
        changingIdle { if token == generation { clearLocked() } }
    }

    private func reusable(_ key: PhoneWeightIdentity?, available: UInt64, now: ContinuousClock.Instant) -> Bool {
        guard let key, let idle, idle.key == key, now < idle.deadline else { return false }
        return available >= PhoneMemoryBudget.CompactQwen9B.overheadMiB * 1_048_576
    }

    private func clearLocked() {
        generation = UUID()
        expiry?.cancel()
        expiry = nil
        idle = nil
    }
}

enum GGUFPhoneRuntime {
    struct Report: Sendable {
        let firstToken: Double
        let tokensPerSecond: Double
        let footprint: UInt64?
        let reply: String
        let tokenUsage: PhoneInferenceTokenUsage?
        let reusedWeights: Bool
        var reachedLimit = false
    }

    enum Failure: Error { case unsupportedModel, inference, memoryPressure, thermalPressure }

    private static func checkRuntimePressure() throws {
        switch PhoneMemoryBudget.RuntimePressure.stop(available: LocalCompute.headroom,
                                                       criticalHeat: ProcessInfo.processInfo.thermalState == .critical) {
        case .memory: throw Failure.memoryPressure
        case .thermal: throw Failure.thermalPressure
        case nil: break
        }
    }

    private static let initialized: Void = llama_backend_init()

    // The LocalCompute slot and cache transfer exclusive use of this immutable
    // handle. No context, vocabulary buffer, sampler, prompt or KV state is cached.
    private final class Weights: @unchecked Sendable {
        let pointer: OpaquePointer
        init(_ file: GGUFPhoneModel) throws {
            var params = llama_model_default_params()
            #if targetEnvironment(simulator)
            params.n_gpu_layers = 0
            #else
            params.n_gpu_layers = llama_supports_gpu_offload() ? 99 : 0
            #endif
            guard let loaded = llama_model_load_from_file(file.url.path, params) else { throw Failure.unsupportedModel }
            pointer = loaded
        }
        deinit { llama_model_free(pointer) }
    }

    private static let idleWeights = PhoneWeightCache<Weights>()

    private static func identity(_ file: GGUFPhoneModel) -> PhoneWeightIdentity? {
        guard file.usesCompactQwenProfile,
              let attrs = try? FileManager.default.attributesOfItem(atPath: file.url.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              (attrs[.size] as? NSNumber)?.int64Value == file.bytes,
              let volume = attrs[.systemNumber] as? NSNumber,
              let inode = attrs[.systemFileNumber] as? NSNumber,
              let modified = attrs[.modificationDate] as? Date else { return nil }
        return PhoneWeightIdentity(url: file.url, bytes: file.bytes, volume: volume.uint64Value,
                                   inode: inode.uint64Value, modified: modified)
    }

    static func releaseIdleWeights() { idleWeights.clear() }

    /// Read-only candidate cost. Never use as authorization to load a model:
    /// LocalCompute checks it again inside its exclusive slot, then generate takes ownership.
    static func routingMiB(for model: GGUFPhoneModel, taskMode: Bool) -> UInt64 {
        idleWeights.estimateMiB(for: identity(model), cold: model.requiredMemoryMiB(taskMode: taskMode),
                                available: LocalCompute.headroom)
    }

    static func minimumMiB(for model: GGUFPhoneModel?, cold: UInt64) -> UInt64 {
        idleWeights.minimumMiB(for: model.flatMap(identity), cold: cold, available: LocalCompute.headroom)
    }

    @MainActor static func generate(
        _ model: GGUFPhoneModel, prompt: String, instructions: String, history: [PhoneModels.ChatExchange],
        maximumTokens: Int32, prefixCache: PhonePromptCache.Scope? = nil, taskContext: Bool = false,
        objectReply: Bool = false, reuseWeights: Bool = false, update: @escaping @MainActor (String) -> Void
    ) async throws -> Report {
        let borrow = idleWeights.take(for: taskContext || reuseWeights ? identity(model) : nil,
                                      available: LocalCompute.headroom)
        try checkRuntimePressure()
        let required = borrow.minimumMiB(cold: model.requiredMemoryMiB(taskMode: taskContext)) * 1_048_576
        let fit = PhoneMemoryBudget.assess(required: required, physical: ProcessInfo.processInfo.physicalMemory,
                                           available: LocalCompute.headroom).fit
        guard fit != .unavailable else { throw LocalComputeError.lowMemory }
        if borrow.weights == nil { LocalCompute.beginModelLoad() }
        let messages = (instructions.isEmpty ? [] : [Message("system", instructions)]) +
            history.flatMap { [Message("user", $0.prompt), Message("assistant", $0.reply)] } + [Message("user", prompt)]
        let worker = Task.detached(priority: .userInitiated) {
            try await run(model, messages: messages, maximumTokens: maximumTokens, prefixCache: prefixCache, taskContext: taskContext,
                          objectReply: objectReply, borrow: borrow, ready: { await LocalCompute.didLoadModel() }, update: update)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
            releaseIdleWeights()
        }
    }

    private struct Message: Sendable {
        let role: String
        let text: String
        init(_ role: String, _ text: String) { self.role = role; self.text = text }
    }

    private static func run(
        _ file: GGUFPhoneModel, messages: [Message], maximumTokens: Int32, prefixCache: PhonePromptCache.Scope?, taskContext: Bool,
        objectReply: Bool, borrow: PhoneWeightCache<Weights>.Borrow,
        ready: @Sendable () async -> Void, update: @escaping @MainActor (String) -> Void
    ) async throws -> Report {
        let start = ContinuousClock.now
        _ = initialized
        try Task.checkCancellation()
        try checkRuntimePressure()
        let weights = try borrow.weights ?? Weights(file)
        defer { withExtendedLifetime(weights) {} }
        let report = try await decode(file, model: weights.pointer, start: start, reusedWeights: borrow.weights != nil,
                                      messages: messages, maximumTokens: maximumTokens, prefixCache: prefixCache,
                                      taskContext: taskContext, objectReply: objectReply, ready: ready, update: update)
        // All per-call native allocations have been destroyed by decode's defers.
        try Task.checkCancellation()
        if !report.reachedLimit, let key = borrow.key, identity(file) == key {
            let system = ProcessInfo.processInfo
            let room = LocalCompute.headroom
            let policy = PhoneMemoryBudget.IdlePolicy.choose(available: room,
                lowPower: system.isLowPowerModeEnabled || system.thermalState == .fair,
                hot: system.thermalState == .serious || system.thermalState == .critical)
            idleWeights.store(weights, after: borrow, available: room, policy: policy)
        }
        return report
    }

    private static func decode(
        _ file: GGUFPhoneModel, model: OpaquePointer, start: ContinuousClock.Instant, reusedWeights: Bool,
        messages: [Message], maximumTokens: Int32, prefixCache: PhonePromptCache.Scope?, taskContext: Bool,
        objectReply: Bool, ready: @Sendable () async -> Void, update: @escaping @MainActor (String) -> Void
    ) async throws -> Report {
        let clock = ContinuousClock()
        try Task.checkCancellation()
        guard let vocabulary = llama_model_get_vocab(model) else { throw Failure.unsupportedModel }

        typealias Profile = PhoneMemoryBudget.CompactQwen9B
        let compact = file.usesCompactQwenProfile
        let xxs = Profile.isXXS(filename: file.url.lastPathComponent, bytes: file.bytes)
        func currentBatch() -> UInt32 {
            let system = ProcessInfo.processInfo
            return Profile.prefillBatch(available: LocalCompute.headroom,
                lowPower: system.isLowPowerModeEnabled || system.thermalState == .fair,
                hot: system.thermalState == .serious || system.thermalState == .critical)
        }
        let replyTokens = compact && taskContext
            ? min(maximumTokens, PhoneMemoryBudget.CompactQwen9B.taskReplyTokens) : maximumTokens
        try checkRuntimePressure()

        var contextParameters = llama_context_default_params()
        // Only the existing, known long-context GGUF families opt into the agent budget.
        // Arbitrary imported models retain their declared conservative window.
        let knownTaskModel = OfflineAgentModels.matches(file) || file.isQwenHauhau || file.isDolphin8B || file.uuid == GGUFPhoneModel.miniCPMFolder
        contextParameters.n_ctx = taskContext && knownTaskModel ? max(file.contextWindow, 8_192) : file.contextWindow
        contextParameters.n_batch = 256
        contextParameters.n_ubatch = 256
        if compact {
            contextParameters.n_ctx = taskContext ? Profile.taskContext : Profile.chatContext
            contextParameters.n_batch = Profile.batchTokens
            contextParameters.n_ubatch = Profile.batchTokens
        } else if file.isQwenHauhau {
            contextParameters.n_batch = Qwen35HauhauCS.batchTokens
            contextParameters.n_ubatch = Qwen35HauhauCS.batchTokens
        }
        contextParameters.n_threads = 4
        contextParameters.n_threads_batch = 4
        var fittedMessages = messages
        var formatted = ""
        var tokens = [llama_token](repeating: 0, count: Int(contextParameters.n_ctx))
        var tokenCount: Int32 = 0
        var pressure = PhoneModels.ChatExchange.ContextPressure()
        while true {
            try Task.checkCancellation()
            let slots = compact ? fittedMessages.enumerated().map { Message($0.element.role, PhoneObjectFormat.marker($0.offset)) } : fittedMessages
            formatted = file.chatPrompt(from: try format(slots, model: model))
            guard let parts = PhoneObjectFormat.parts(formatted, contents: compact ? fittedMessages.map(\.text) : [])
            else { throw Failure.unsupportedModel }
            tokenCount = tokens.withUnsafeMutableBufferPointer { buffer -> Int32 in
                var used = 0
                for part in parts where !part.text.isEmpty {
                    guard used < buffer.count else { return -1 }
                    let n = llama_tokenize(vocabulary, part.text, Int32(part.text.utf8.count),
                                           buffer.baseAddress?.advanced(by: used), Int32(buffer.count - used),
                                           used == 0, part.template)
                    guard n >= 0 else { return -1 }
                    used += Int(n)
                }
                return Int32(used)
            }
            if tokenCount > 0, replyTokens > 0, replyTokens <= Int32(contextParameters.n_ctx) - tokenCount { break }
            // Never trim a JSON tool envelope or the current question.
            let first = fittedMessages.first?.role == "system" ? 1 : 0
            guard fittedMessages.count > first + 2 else { throw PhoneModelError.contextLimit }
            if !taskContext, pressure.tryShorterReply(measured: Int(tokenCount), capacity: tokens.count) {
                let indices = fittedMessages.indices.filter { fittedMessages[$0].role == "assistant" }
                if let compact = PhoneModels.ChatExchange.compactedAnswer(indices.map { fittedMessages[$0].text }) {
                    fittedMessages[indices[compact.index]] = Message("assistant", compact.text)
                    continue
                }
            }
            let earlier = Array(stride(from: first, to: fittedMessages.count - 1, by: 2))
            let pair = taskContext ? 0 : (PhoneModels.ChatExchange.turnToRemove(earlier.map { fittedMessages[$0].text }) ?? 0)
            let startIndex = earlier[pair]
            fittedMessages.removeSubrange(startIndex ..< startIndex + 2)
        }
        // Tokenization only needs the model vocabulary. Keep the original
        // window for history fitting, then allocate exactly one native context.
        try Task.checkCancellation()
        try checkRuntimePressure()
        if xxs {
            guard let capacity = Profile.fittedContext(input: tokenCount, reply: replyTokens, task: taskContext)
            else { throw PhoneModelError.contextLimit }
            contextParameters.n_ctx = capacity
            contextParameters.n_batch = currentBatch()
            contextParameters.n_ubatch = contextParameters.n_batch
        }
        guard let context = llama_init_from_model(model, contextParameters) else { throw Failure.inference }
        defer { llama_free(context) }
        try checkRuntimePressure()
        await ready()
        try Task.checkCancellation()
        let prefix: PrefixUsage
        if let scope = prefixCache, file.uuid == GGUFPhoneModel.miniCPMFolder,
           file.bytes == GGUFHub.miniCPM.bytes, file.url.lastPathComponent == GGUFHub.miniCPM.name,
           formatted.hasPrefix(PhonePromptCache.miniCPMPrefix) {
            prefix = try preparePrefix(scope, context: context, vocabulary: vocabulary,
                                            prompt: Array(tokens.prefix(Int(tokenCount))))
        } else {
            prefix = .init(count: 0)
        }
        var startIndex = prefix.count
        var chunk = contextParameters.n_batch
        while startIndex < Int(tokenCount) {
            try Task.checkCancellation()
            try checkRuntimePressure()
            if xxs { chunk = min(chunk, currentBatch()) }
            let count = min(Int(chunk), Int(tokenCount) - startIndex)
            let code = tokens.withUnsafeMutableBufferPointer { buffer in
                llama_decode(context, llama_batch_get_one(buffer.baseAddress?.advanced(by: startIndex), Int32(count)))
            }
            guard code == 0 else { throw Failure.inference }
            startIndex += count
        }

        let sampler = try makeSampler(conversation: compact || OfflineAgentModels.matches(file) || file.isQwenHauhau || file.isDolphin8B,
                                      objectVocabulary: compact && objectReply ? vocabulary : nil,
                                      temperature: Profile.temperature(structured: xxs && objectReply))
        defer { llama_sampler_free(sampler) }
        var reply = ""
        var pendingUTF8: [UInt8] = []
        var first: ContinuousClock.Instant?
        var footprint: UInt64?
        var generated = 0
        var reachedEnd = false
        let cleansEmptyThinkingPrefix = compact || file.isQwenHauhau
        var piece = [CChar](repeating: 0, count: 4_096)
        for _ in 0..<replyTokens {
            try Task.checkCancellation()
            if generated % 16 == 0 { try checkRuntimePressure() }
            var token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocabulary, token) { reachedEnd = true; break }
            let count = piece.withUnsafeMutableBufferPointer {
                llama_token_to_piece(vocabulary, token, $0.baseAddress, Int32($0.count), 0, false)
            }
            guard count >= 0, Int(count) <= piece.count else { throw Failure.inference }
            generated += 1
            pendingUTF8.append(contentsOf: piece.prefix(Int(count)).map { UInt8(bitPattern: $0) })
            if let text = String(bytes: pendingUTF8, encoding: .utf8), !text.isEmpty {
                pendingUTF8.removeAll(keepingCapacity: true)
                reply += text
                if first == nil {
                    first = clock.now
                    footprint = await LocalCompute.footprint()
                }
                if generated % 8 == 0 || generated == 1 {
                    let visible = cleansEmptyThinkingPrefix
                        ? Qwen35HauhauCS.removingEmptyThinkingPrefix(reply, streaming: true, task: taskContext) : reply
                    if !visible.isEmpty { await update(visible) }
                }
            } else if pendingUTF8.count > 16 {
                reply += String(decoding: pendingUTF8, as: UTF8.self)
                pendingUTF8.removeAll(keepingCapacity: true)
            }
            let code = withUnsafeMutablePointer(to: &token) {
                llama_decode(context, llama_batch_get_one($0, 1))
            }
            guard code == 0 else { throw Failure.inference }
        }
        if !pendingUTF8.isEmpty { reply += String(decoding: pendingUTF8, as: UTF8.self) }
        try Task.checkCancellation()
        if cleansEmptyThinkingPrefix {
            reply = Qwen35HauhauCS.removingEmptyThinkingPrefix(reply, streaming: false, task: taskContext)
        }
        guard let first, !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PhoneModelError.emptyResponse }
        await update(reply)
        if let final = await LocalCompute.footprint() { footprint = max(footprint ?? 0, final) }
        let seconds = max(0.001, interval(first.duration(to: clock.now)))
        return Report(firstToken: interval(start.duration(to: first)), tokensPerSecond: Double(max(0, generated - 1)) / seconds,
                      footprint: footprint, reply: reply,
                      tokenUsage: PhoneInferenceTokenUsage(totalInput: Int(tokenCount), cachedRead: prefix.cachedRead,
                                                          cachedWrite: prefix.cachedWrite, output: generated),
                      reusedWeights: reusedWeights, reachedLimit: !reachedEnd)
    }

    private struct PrefixUsage {
        let count: Int
        var cachedRead = 0
        var cachedWrite = 0
    }

    private static func preparePrefix(_ scope: PhonePromptCache.Scope, context: OpaquePointer,
                                      vocabulary: OpaquePointer, prompt: [llama_token]) throws -> PrefixUsage {
        let text = PhonePromptCache.miniCPMPrefix
        var publicTokens = [llama_token](repeating: 0, count: 256)
        let count = publicTokens.withUnsafeMutableBufferPointer {
            llama_tokenize(vocabulary, text, Int32(text.utf8.count), $0.baseAddress, Int32($0.count), true, true)
        }
        guard count > 0, Int(count) <= publicTokens.count else { return .init(count: 0) }
        var verified = PhonePromptCache.commonTokens(publicPrefix: Array(publicTokens.prefix(Int(count))), prompt: prompt)
        guard !verified.isEmpty else { return .init(count: 0) }
        let key = PhonePromptCache.Key(sessionID: scope.sessionID, modelHash: GGUFHub.miniCPM.sha256, tokens: verified)
        if let state = scope.cache.state(for: key) {
            let restored = state.withUnsafeBytes {
                llama_state_seq_set_data(context, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, 0)
            }
            if restored == state.count { return .init(count: verified.count, cachedRead: verified.count) }
            llama_memory_clear(llama_get_memory(context), true)
        }
        try Task.checkCancellation()
        let code = verified.withUnsafeMutableBufferPointer {
            llama_decode(context, llama_batch_get_one($0.baseAddress, Int32($0.count)))
        }
        guard code == 0 else { throw Failure.inference }
        llama_synchronize(context)
        let size = llama_state_seq_get_size(context, 0)
        if size > 0, size <= PhonePromptCache.maximumBytes {
            var state = Data(count: size)
            let written = state.withUnsafeMutableBytes {
                llama_state_seq_get_data(context, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, 0)
            }
            if written == size {
                scope.cache.save(state, for: key)
                return .init(count: verified.count, cachedWrite: verified.count)
            }
        }
        return .init(count: verified.count)
    }

    private static func interval(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    private static func makeSampler(conversation: Bool, objectVocabulary: OpaquePointer?,
                                    temperature: Float) throws -> UnsafeMutablePointer<llama_sampler> {
        guard conversation else {
            guard let sampler = llama_sampler_init_greedy() else { throw Failure.inference }
            return sampler
        }
        guard let chain = llama_sampler_chain_init(llama_sampler_chain_default_params()) else { throw Failure.inference }
        if let vocabulary = objectVocabulary {
            guard let grammar = llama_sampler_init_grammar(vocabulary, PhoneObjectFormat.grammar, "root") else {
                llama_sampler_free(chain)
                throw Failure.inference
            }
            llama_sampler_chain_add(chain, grammar)
        }
        // Only grammar-constrained XXS calls lower the temperature.
        for factory in [{ llama_sampler_init_top_k(20) }, { llama_sampler_init_top_p(0.8, 1) },
                        { llama_sampler_init_temp(temperature) }, { llama_sampler_init_dist(UInt32.max) }] {
            guard let sampler = factory() else { llama_sampler_free(chain); throw Failure.inference }
            llama_sampler_chain_add(chain, sampler)
        }
        return chain
    }

    private static func format(_ input: [Message], model: OpaquePointer) throws -> String {
        guard let template = llama_model_chat_template(model, nil) else { throw Failure.unsupportedModel }
        var pointers: [UnsafeMutablePointer<CChar>] = []
        defer { for pointer in pointers { free(pointer) } }
        func pointer(_ text: String) throws -> UnsafePointer<CChar> {
            guard let address = text.withCString({ strdup($0) }) else { throw Failure.inference }
            pointers.append(address)
            return UnsafePointer(address)
        }
        let messages = try input.map {
            try llama_chat_message(role: pointer($0.role), content: pointer($0.text.replacingOccurrences(of: "\0", with: "")))
        }
        var buffer = [CChar](repeating: 0, count: 32_768)
        let written = messages.withUnsafeBufferPointer { messageBuffer in
            buffer.withUnsafeMutableBufferPointer { output in
                llama_chat_apply_template(template, messageBuffer.baseAddress, messageBuffer.count, true,
                                          output.baseAddress, Int32(output.count))
            }
        }
        guard written >= 0 else { throw Failure.unsupportedModel }
        guard Int(written) < buffer.count else { throw PhoneModelError.contextLimit }
        return String(decoding: buffer.prefix(Int(written)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
