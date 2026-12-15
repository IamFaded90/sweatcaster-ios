// On-device text inference and background model downloads.
import CoreML
import CastBrowserFeature
import CoreMLLLM
import CoreGraphics
import Foundation
import FoundationModels
import Observation
import UIKit
import UserNotifications

enum PhoneModelError: Error {
    case unavailable, invalidBundle, emptyResponse, downloadBusy, contextLimit
}

enum PhoneModels {
    static let miniCPMCatalogID = "minicpm5-1b"
    static let selectionKey = AppStorageKeys.phoneModel
    static let favoritesKey = AppStorageKeys.phoneModelFavorites
    static let liteBatteryKey = AppStorageKeys.phoneModelLiteBattery
    static let downloadedRoot = URL.documentsDirectory.appending(path: "Models", directoryHint: .isDirectory)

    struct ChatExchange {
        let prompt: String
        let reply: String
    }

    struct TextOption: Identifiable {
        let id: String
        let name: String
    }

    static var textOptions: [TextOption] {
        let known = Set(catalog.map(\.selectionID))
        return [.init(id: "apple", name: "Apple Foundation Models")] +
            catalog.map { TextOption(id: $0.selectionID, name: $0.name) } +
            [.init(id: DolphinPhoneRuntime.modelID, name: DolphinPhoneRuntime.modelName)] +
            [.init(id: "imported", name: "Importeret model")] +
            GGUFPhoneModel.installed.filter { !known.contains($0.id) }
                .map { TextOption(id: $0.id, name: $0.name) }
    }

    static func textModelName(_ id: String) -> String {
        switch selectionID(for: id) {
        case "apple": "Apple Foundation Models"
        case "imported": "Importeret model"
        case DolphinPhoneRuntime.modelID: DolphinPhoneRuntime.modelName
        default: GGUFPhoneModel.installed(id: id)?.name ?? catalog.first(where: { $0.id == id || $0.selectionID == id })?.name ?? id
        }
    }

    /// Settings, agents and chat may store a catalog ID or the runtime ID.
    /// Both refer to the same installed files; never create a per-feature copy.
    static func selectionID(for id: String) -> String {
        catalog.first(where: { $0.id == id })?.selectionID ?? id
    }

    static func favoriteIDs(from stored: String) -> Set<String> {
        Set(stored.split(separator: "|").map { selectionID(for: String($0)) })
    }

    static func agentModelKey(_ id: UUID) -> String { "agent-phone.model." + id.uuidString.lowercased() }
    static func agentPCModelKey(_ id: UUID) -> String { "agent-pc.model." + id.uuidString.lowercased() }
    static func agentVoiceKey(_ id: UUID) -> String { "agent-chat.voice." + id.uuidString.lowercased() }

    struct Entry: Identifiable {
        enum PackageFormat: String {
            case coreML = "Core ML"
            case coreAI = "Core AI"
            case gguf = "GGUF"
        }

        let id, name, description: String
        let bestFor: String
        let model: ModelDownloader.ModelInfo?
        let modelCardRepository: String
        let packageFormat: PackageFormat
        let estimatedDownloadBytes: Int64
        let minimumFreeBytes: Int64
        let unavailableReason: String?
        var selectionID: String {
            if id == PhoneModels.miniCPMCatalogID { return GGUFPhoneModel.miniCPMID }
            if id == Qwen35HauhauCS.catalogID { return Qwen35HauhauCS.phoneID }
            if id == Dolphin8B.catalogID { return Dolphin8B.phoneID }
            return id
        }
        var ggufFile: GGUFHub.File? {
            if id == PhoneModels.miniCPMCatalogID { return GGUFHub.miniCPM }
            if id == Qwen35HauhauCS.catalogID { return GGUFHub.qwenHauhau }
            if id == Dolphin8B.catalogID { return GGUFHub.dolphin8B }
            return nil
        }

        var modelCardURL: URL? { URL(string: "https://huggingface.co/\(modelCardRepository)") }
        static let largeDownloadBytes: Int64 = 3_000_000_000
        var recommendsPC: Bool { estimatedDownloadBytes > Self.largeDownloadBytes }

        func downloadBudget() -> (remaining: Int64, free: Int64) {
            if let model, let variant = QwenPhoneRuntime.Variant(modelID: id) {
                let folder = PhoneModels.downloadedRoot.appending(path: model.folderName, directoryHint: .isDirectory)
                let weightsReady = PhoneModels.compatibleBundle(folder, qwen: variant, requireTokenizer: false)
                if let budget = QwenPhoneRuntime.downloadBudget(for: variant, in: folder, weightsReady: weightsReady) {
                    return budget
                }
            }
            return (estimatedDownloadBytes, minimumFreeBytes)
        }
    }

    static func hasDownloadSpace(bytes: Int64) -> Bool {
        let values = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let capacity = values?.volumeAvailableCapacityForImportantUsage ?? values?.volumeAvailableCapacity.map { Int64($0) }
        return (capacity ?? 0) >= bytes
    }

    static func modelFoldersOnDisk() -> [String: URL] {
        var folders: [String: URL] = [:]
        let root = downloadedRoot.resolvingSymlinksInPath().standardizedFileURL
        for entry in catalog {
            guard let model = entry.model else { continue }
            let folder = root.appendingPathComponent(model.folderName, isDirectory: true)
            guard folder.path == folder.resolvingSymlinksInPath().path,
                  let flags = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  flags.isDirectory == true, flags.isSymbolicLink != true else { continue }
            folders[entry.id] = folder
        }
        if FileManager.default.fileExists(atPath: importedFolder.path) { folders["imported"] = importedFolder }
        if DolphinPhoneRuntime.hasLocalFiles { folders[DolphinPhoneRuntime.modelID] = DolphinPhoneRuntime.modelFolder }
        for model in GGUFPhoneModel.installed { folders[model.id] = model.url.deletingLastPathComponent() }
        return folders
    }

    // Only immutable descriptors. Download state, free space and readiness
    // must always come from the live runtime.
    static let catalog: [Entry] = [
            .init(id: ModelDownloader.ModelInfo.lfm2_5_350m.id, name: "LFM2.5 350M",
                  description: "Den letteste tekstmodel i kataloget.", bestFor: "Korte svar og automatisk skift ved lavt batteri.",
                  model: .lfm2_5_350m, modelCardRepository: "mlboydaisuke/lfm2.5-350m-coreml", packageFormat: .coreML,
                  estimatedDownloadBytes: 850_000_000, minimumFreeBytes: 1_200_000_000,
                  unavailableReason: nil),
            .init(id: ModelDownloader.ModelInfo.qwen35_08b.id, name: "Qwen3.5 0.8B",
                  description: "Kompakt tekstmodel til almindelig chat.", bestFor: "Korte spørgsmål, enkle opgaver og kodeforklaringer.",
                  model: .qwen35_08b, modelCardRepository: "mlboydaisuke/qwen3.5-0.8B-CoreML", packageFormat: .coreML,
                  estimatedDownloadBytes: 1_261_991_992 + QwenPhoneRuntime.Variant.compact.tokenizerBytes,
                  minimumFreeBytes: 2_200_000_000,
                  unavailableReason: nil),
            .init(id: miniCPMCatalogID, name: "MiniCPM5 1B",
                  description: "Lille tekstmodel til korte spørgsmål og opfølgninger.", bestFor: "Korte svar, også når PC’en er slukket.",
                  model: nil, modelCardRepository: GGUFHub.miniCPM.repository, packageFormat: .gguf,
                  estimatedDownloadBytes: GGUFHub.miniCPM.bytes, minimumFreeBytes: GGUFHub.miniCPM.bytes + 100_000_000,
                  unavailableReason: nil),
            .init(id: ModelDownloader.ModelInfo.qwen3vl_2b.id, name: "Qwen3-VL 2B",
                  description: "Denne pakke kan læse tekst og analysere ét billede ad gangen.", bestFor: "At beskrive billeder og svare på spørgsmål om dem.",
                  model: .qwen3vl_2b, modelCardRepository: "mlboydaisuke/qwen3-vl-2b-coreml", packageFormat: .coreML,
                  estimatedDownloadBytes: QwenPhoneRuntime.visionWeightsBytes + QwenPhoneRuntime.Variant.vision.tokenizerBytes,
                  minimumFreeBytes: 7_000_000_000, unavailableReason: nil),
            .init(id: ModelDownloader.ModelInfo.gemma4e2b.id, name: "Gemma 4 E2B",
                  description: "Større model til tekst og billedanalyse, når billedfilerne er installeret.", bestFor: "Komplekse spørgsmål og længere svar.",
                  model: .gemma4e2b, modelCardRepository: "mlboydaisuke/gemma-4-E2B-coreml", packageFormat: .coreML,
                  estimatedDownloadBytes: 5_400_000_000, minimumFreeBytes: 7_000_000_000,
                  unavailableReason: nil),
            .init(id: Qwen35HauhauCS.catalogID, name: Qwen35HauhauCS.name,
                  description: "Qwen3.5-9B-Uncensored · HauhauCS-Aggressive · Q4_K_M. Stor lokal tekstmodel.",
                  bestFor: "Chat, tekster og agentopgaver. Kræver meget RAM; hentning garanterer ikke, at den kan køre på din iPhone.",
                  model: nil, modelCardRepository: Qwen35HauhauCS.repository, packageFormat: .gguf,
                  estimatedDownloadBytes: Qwen35HauhauCS.bytes, minimumFreeBytes: Qwen35HauhauCS.bytes + 1_000_000_000,
                  unavailableReason: nil),
            .init(id: Dolphin8B.catalogID, name: Dolphin8B.name,
                  description: "Dolphin 3.0 med Llama 3.1 8B · Q3_K_M. En mere komprimeret iPhone-udgave.",
                  bestFor: "Lokal chat, tekster og agentopgaver. Kræver meget RAM og en prøve på din iPhone.",
                  model: nil, modelCardRepository: Dolphin8B.repository, packageFormat: .gguf,
                  estimatedDownloadBytes: Dolphin8B.bytes, minimumFreeBytes: Dolphin8B.bytes + 1_000_000_000,
                  unavailableReason: nil)
        ]

    static var appleAvailable: Bool {
        if #available(iOS 26.0, *), case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static var importedFolder: URL {
        URL.applicationSupportDirectory.appending(path: "ImportedPhoneModels", directoryHint: .isDirectory)
    }

    static func supportsLocalInference(_ id: String) -> Bool {
        let id = selectionID(for: id)
        if id == "apple" || id == "imported" { return true }
        if id == DolphinPhoneRuntime.modelID { return true }
        if id.hasPrefix(GGUFPhoneModel.prefix) { return GGUFPhoneModel.installed(id: id) != nil }
        return catalog.contains { $0.id == id && $0.model != nil && $0.unavailableReason == nil }
    }

    static func isReady(_ id: String) -> Bool {
        let id = selectionID(for: id)
        if id == "apple" { return appleAvailable }
        if id == DolphinPhoneRuntime.modelID { return DolphinPhoneRuntime.isInstalled }
        if id.hasPrefix(GGUFPhoneModel.prefix) { return GGUFPhoneModel.installed(id: id) != nil }
        return installedDirectory(id) != nil
    }

    static func installedDirectory(_ id: String) -> URL? {
        guard supportsLocalInference(id) else { return nil }
        if id == "imported" {
            return compatibleBundle(importedFolder) ? importedFolder : nil
        }
        guard let model = catalog.first(where: { $0.id == id })?.model else { return nil }
        let downloader = ModelDownloader.shared
        guard !downloader.isDownloading || downloader.downloadingModelId != id else { return nil }
        let folder = downloadedRoot.appending(path: model.folderName, directoryHint: .isDirectory)
        let chunked = id == ModelDownloader.ModelInfo.gemma4e2b.id
        return compatibleBundle(folder, expectsChunked: chunked, qwen: .init(modelID: id)) ? folder : nil
    }

    private static func compatibleBundle(_ folder: URL, expectsChunked: Bool? = nil,
                                         qwen: QwenPhoneRuntime.Variant? = nil,
                                         requireTokenizer: Bool = true) -> Bool {
        // Checking availability must not call the package's cache invalidation code.
        guard let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true else { return false }
        let root = folder.resolvingSymlinksInPath()
        func hasFile(_ path: String, exactSize: Int? = nil) -> Bool {
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            let file = root.appending(path: path)
            guard file.path == file.resolvingSymlinksInPath().path,
                  let info = try? file.resourceValues(forKeys: keys) else { return false }
            guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0 else { return false }
            return exactSize.map { size == $0 } ?? true
        }
        func hasCompiledModel(_ name: String) -> Bool {
            hasFile("\(name).mlmodelc/coremldata.bin") && hasFile("\(name).mlmodelc/weights/weight.bin")
        }
        func hasModel(_ name: String) -> Bool {
            let package = hasFile("\(name).mlpackage/Manifest.json")
                && hasFile("\(name).mlpackage/Data/com.apple.CoreML/model.mlmodel")
                && hasFile("\(name).mlpackage/Data/com.apple.CoreML/weights/weight.bin")
            return hasCompiledModel(name) || package
        }
        if let qwen {
            let weightsAreComplete: Bool
            switch qwen {
            case .compact: weightsAreComplete = qwen.requiredModels.allSatisfy(hasModel)
            case .vision:
                weightsAreComplete = qwen.requiredModels.allSatisfy(hasCompiledModel) || (QwenPhoneRuntime.visionAssets?.allSatisfy {
                    hasFile($0.path, exactSize: Int($0.bytes))
                } ?? false)
            }
            return (!requireTokenizer || qwen.tokenizerFiles.allSatisfy { hasFile("hf_model/\($0.name)", exactSize: $0.bytes) })
                && hasFile("\(qwen.chunks)/embed_weight.bin", exactSize: qwen.embeddingBytes)
                && weightsAreComplete
        }
        guard hasFile("model_config.json"), hasFile("hf_model/tokenizer.json"), hasFile("hf_model/tokenizer_config.json") else {
            return false
        }
        let chunked = ["chunk1.mlmodelc", "chunk1.mlpackage"].contains { name in
            FileManager.default.fileExists(atPath: folder.appending(path: name).path)
        }
        if let expectsChunked, expectsChunked != chunked { return false }
        guard chunked else { return hasModel("model") }
        let fourChunks = ["chunk2", "chunk3", "chunk4"].allSatisfy(hasModel)
        let threeChunks = ["chunk2_3way", "chunk3_3way"].allSatisfy(hasModel)
        let sidecars = ["embed_tokens_q8.bin", "embed_tokens_scales.bin", "embed_tokens_per_layer_q8.bin",
                        "embed_tokens_per_layer_scales.bin", "per_layer_projection.bin", "per_layer_norm_weight.bin",
                        "cos_sliding.npy", "sin_sliding.npy", "cos_full.npy", "sin_full.npy"]
        return hasModel("chunk1") && (fourChunks || threeChunks) && sidecars.allSatisfy { hasFile($0) }
    }

    static var compactQwenWeightsFolder: URL? {
        let model = ModelDownloader.ModelInfo.qwen35_08b
        let folder = downloadedRoot.appending(path: model.folderName, directoryHint: .isDirectory)
        return compatibleBundle(folder, qwen: .compact, requireTokenizer: false) ? folder : nil
    }

    @MainActor static func effectiveModelID(_ selected: String) -> String {
        liteModeActive(for: selected) ? ModelDownloader.ModelInfo.lfm2_5_350m.id : selectionID(for: selected)
    }

    @MainActor static func liteModeActive(for selected: String) -> Bool {
        selected != ModelDownloader.ModelInfo.lfm2_5_350m.id && shouldUseLiteModel
    }

    @MainActor static var shouldUseLiteModel: Bool {
        let level = UIDevice.current.batteryLevel
        return UserDefaults.standard.bool(forKey: liteBatteryKey)
            && level >= 0 && level < 0.20
            && installedDirectory(ModelDownloader.ModelInfo.lfm2_5_350m.id) != nil
    }

    static func prefersPC(_ message: String, previousCharacters: Int) -> Bool {
        if message.count + previousCharacters > 3_000 || message.count > 1_200 { return true }
        let text = message.lowercased()
        return ["video", "klip", "render", "researcher", "søg på", "søg efter", "websøg",
                "seneste nyt", "min pc", "på pc", "file explorer", "agent-hub"].contains { text.contains($0) }
    }

    static func minimumMemory(for modelID: String) -> UInt64 {
        let modelID = selectionID(for: modelID)
        if modelID == DolphinPhoneRuntime.modelID { return DolphinPhoneRuntime.minimumMemoryMiB }
        if let model = GGUFPhoneModel.installed(id: modelID) { return model.memoryEstimateMiB }
        return switch modelID {
        case "apple": 256
        case ModelDownloader.ModelInfo.lfm2_5_350m.id: 512
        case ModelDownloader.ModelInfo.qwen35_08b.id: 1_536
        case ModelDownloader.ModelInfo.qwen3vl_2b.id: 2_560
        default: 2_048
        }
    }

    static var readyVisionModelIDs: [String] {
        let qwen = ModelDownloader.ModelInfo.qwen3vl_2b.id
        let gemma = ModelDownloader.ModelInfo.gemma4e2b.id
        var ready: [String] = []
        if installedDirectory(qwen) != nil { ready.append(qwen) }
        if let folder = installedDirectory(gemma), ["vision.mlmodelc", "vision.mlpackage"].contains(where: { name in
            let url = folder.appending(path: name)
            let flags = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return flags?.isDirectory == true && flags?.isSymbolicLink != true
        }) { ready.append(gemma) }
        return ready
    }

    static func routingCapabilities(for id: String) -> [String] {
        switch id {
        case ModelDownloader.ModelInfo.qwen35_08b.id: ["code"]
        case ModelDownloader.ModelInfo.gemma4e2b.id: ["vision", "long_context"]
        case ModelDownloader.ModelInfo.qwen3vl_2b.id: ["vision"]
        case PhoneModels.miniCPMCatalogID: ["long_context"]
        default: []
        }
    }

    @MainActor static func analyzeImage(modelID: String, image: CGImage, prompt: String) async throws -> String {
        guard readyVisionModelIDs.contains(modelID) else { throw PhoneModelError.unavailable }
        return try await LocalCompute.run(minimumMiB: minimumMemory(for: modelID), label: "Billedanalyse · " + textModelName(modelID),
                                          prepare: LocalCompute.prepareForHeavyModel) {
            guard let folder = installedDirectory(modelID) else { throw PhoneModelError.unavailable }
            if let variant = QwenPhoneRuntime.Variant(modelID: modelID) {
                return try await QwenPhoneRuntime.generate(variant, folder: folder, prompt: prompt, instructions: "",
                                                           image: image, maxTokens: 256, update: { _ in }).text
            }
            LocalCompute.beginModelLoad()
            let model = try await CoreMLLLM.load(from: folder, computeUnits: .cpuAndNeuralEngine)
            try Task.checkCancellation()
            guard model.supportsVision else { throw PhoneModelError.invalidBundle }
            LocalCompute.didLoadModel()
            let result = try await model.generate(prompt, image: image, maxTokens: 256)
            try Task.checkCancellation()
            guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PhoneModelError.emptyResponse }
            return result
        }
    }

    static func importFolder(_ source: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let files = FileManager.default
        guard compatibleBundle(source) else { throw PhoneModelError.invalidBundle }
        let bytes = try inspectImportTree(source)
        guard hasDownloadSpace(bytes: bytes) else { throw CocoaError(.fileWriteOutOfSpace) }
        let parent = importedFolder.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let parentValues = try parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard parentValues.isDirectory == true, parentValues.isSymbolicLink != true else { throw PhoneModelError.invalidBundle }
        let sourcePath = source.resolvingSymlinksInPath().path
        let destinationPath = parent.resolvingSymlinksInPath().path
        guard sourcePath != destinationPath, !destinationPath.hasPrefix(sourcePath + "/") else {
            throw PhoneModelError.invalidBundle
        }
        let staging = parent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? files.removeItem(at: staging) }
        try files.copyItem(at: source, to: staging)
        guard try inspectImportTree(staging, protectFiles: true) == bytes else { throw PhoneModelError.invalidBundle }
        guard compatibleBundle(staging) else { throw PhoneModelError.invalidBundle }
        var modelDirectory = staging
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try modelDirectory.setResourceValues(values)
        if files.fileExists(atPath: importedFolder.path) {
            let existing = try importedFolder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard existing.isDirectory == true, existing.isSymbolicLink != true else { throw PhoneModelError.invalidBundle }
            _ = try files.replaceItemAt(importedFolder, withItemAt: staging)
        } else {
            try files.moveItem(at: staging, to: importedFolder)
        }
    }

    private static func inspectImportTree(_ folder: URL, protectFiles: Bool = false) throws -> Int64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let root = try folder.resourceValues(forKeys: keys)
        guard root.isDirectory == true, root.isSymbolicLink != true else { throw PhoneModelError.invalidBundle }
        var failure: Error?
        guard let contents = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys),
                                                            options: [], errorHandler: { _, error in
            failure = error
            return false
        }) else { throw PhoneModelError.invalidBundle }
        var bytes: Int64 = 0
        for case let file as URL in contents {
            let values = try file.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true else { throw PhoneModelError.invalidBundle }
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true, let size = values.fileSize, size >= 0 else {
                throw PhoneModelError.invalidBundle
            }
            if protectFiles { try LocalFileStore.protectFile(file) }
            let (total, overflow) = bytes.addingReportingOverflow(Int64(size))
            guard !overflow else { throw PhoneModelError.invalidBundle }
            bytes = total
        }
        if let failure { throw failure }
        return bytes
    }
}

@MainActor @Observable final class PhoneModelDownloads {
    static let shared = PhoneModelDownloads()
    static let backgroundIdentifier = "com.coreml-llm.model-download"
    private let key = AppStorageKeys.phoneModelPendingDownload
    private let previousSelectionKey = AppStorageKeys.phoneModelSelectionBeforeDownload
    private var observing = false
    private var tokenizerPreparation: Task<Void, Error>?
    private(set) var preparingModelID: String?
    private(set) var directModelID: String?
    private(set) var directProgress = 0.0
    private(set) var restorationNotice: String?

    static func failureMessage(for error: Error) -> String {
        if let failure = error as? URLError {
            if failure.code == .cancelled { return "Hentningen blev stoppet." }
            if [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(failure.code) {
                return "Forbindelsen blev afbrudt. Tjek nettet, og prøv hentningen igen."
            }
        }
        if let failure = error as? CocoaError, failure.code == .fileWriteOutOfSpace {
            return "Der er for lidt ledig lagerplads til at gemme modellen på telefonen."
        }
        if case PhoneModelError.downloadBusy = error {
            return "En anden tekstmodel hentes. Vent, eller stop den øverst i listen."
        }
        if case PhoneModelError.invalidBundle = error {
            return "Der mangler gyldige modelfiler. Tryk på modellen for at prøve at hente dem igen."
        }
        return "Modellen kunne ikke hentes. Tjek nettet og den ledige plads, og prøv igen."
    }

    func activate() {
        let downloader = ModelDownloader.shared
        if !observing {
            observing = true
            observeChanges()
        }
        if downloader.isPaused, let restored = downloader.downloadingModelId {
            if !PhoneModels.supportsLocalInference(restored) { cancel() }
            else if restored == UserDefaults.standard.string(forKey: key) { downloader.resumeDownload() }
        }
        Task { await finishPendingDownload() }
    }

    func resumeInterruptedVisionDownload() async {
        await finishPendingDownload(resumeVision: true)
    }

    func download(_ model: ModelDownloader.ModelInfo) async throws {
        let downloader = ModelDownloader.shared
        guard PhoneModels.supportsLocalInference(model.id) else { throw PhoneModelError.unavailable }
        let defaults = UserDefaults.standard
        if PhoneModels.installedDirectory(model.id) != nil { return }
        guard tokenizerPreparation == nil,
              !downloader.isDownloading || (downloader.isPaused && downloader.downloadingModelId == model.id) else {
            throw PhoneModelError.downloadBusy
        }
        restorationNotice = nil
        defaults.set(model.id, forKey: key)
        // New downloads and model selections are separate actions. Remove the
        // old selection marker so this remains true after background restoration.
        defaults.removeObject(forKey: previousSelectionKey)
        do {
            switch QwenPhoneRuntime.Variant(modelID: model.id) {
            case .compact?:
                if PhoneModels.compactQwenWeightsFolder == nil || downloader.isDownloading {
                    _ = try await downloader.download(model, repair: true)
                }
                guard let folder = PhoneModels.compactQwenWeightsFolder else { throw PhoneModelError.invalidBundle }
                try await prepareQwen(.compact, modelID: model.id, folder: folder)
            case .vision?:
                let folder = PhoneModels.downloadedRoot.appending(path: model.folderName, directoryHint: .isDirectory)
                try await prepareQwen(.vision, modelID: model.id, folder: folder)
            case nil:
                _ = try await downloader.download(model, repair: true)
            }
            try Task.checkCancellation()
            guard PhoneModels.installedDirectory(model.id) != nil else { throw PhoneModelError.invalidBundle }
            await publishCompletionIfReady()
        } catch {
            AppDiagnostics.record(error)
            if defaults.string(forKey: key) == model.id && !downloader.isDownloading {
                defaults.removeObject(forKey: key)
                defaults.removeObject(forKey: previousSelectionKey)
            }
            throw error
        }
    }

    private func prepareQwen(_ variant: QwenPhoneRuntime.Variant, modelID: String, folder: URL) async throws {
        try Task.checkCancellation()
        if let work = tokenizerPreparation, preparingModelID == modelID {
            try await work.value
            return
        }
        if UserDefaults.standard.string(forKey: key) != modelID {
            guard PhoneModels.installedDirectory(modelID) != nil else { throw CancellationError() }
            return
        }
        guard tokenizerPreparation == nil else { throw PhoneModelError.downloadBusy }
        preparingModelID = modelID
        let work = Task {
            if let entry = PhoneModels.catalog.first(where: { $0.id == modelID }),
               !PhoneModels.hasDownloadSpace(bytes: entry.downloadBudget().free) {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try await QwenPhoneRuntime.prepareTokenizer(for: variant, folder: folder)
            // Existing weights can already be complete once the local tokenizer is repaired.
            if case .vision = variant, PhoneModels.installedDirectory(modelID) == nil {
                self.directModelID = modelID
                self.directProgress = 0
                try await QwenPhoneRuntime.installVisionWeights(in: folder) { self.directProgress = $0 }
            }
        }
        tokenizerPreparation = work
        defer { tokenizerPreparation = nil; preparingModelID = nil; directModelID = nil }
        try await work.value
    }

    private func finishPendingDownload(resumeVision: Bool = false) async {
        let defaults = UserDefaults.standard
        if !ModelDownloader.shared.isDownloading, tokenizerPreparation == nil,
           let modelID = defaults.string(forKey: key), PhoneModels.installedDirectory(modelID) == nil,
           let variant = QwenPhoneRuntime.Variant(modelID: modelID) {
            let folder: URL?
            switch variant {
            case .compact:
                folder = PhoneModels.compactQwenWeightsFolder
            case .vision:
                let model = ModelDownloader.ModelInfo.qwen3vl_2b
                folder = resumeVision ? PhoneModels.downloadedRoot.appending(path: model.folderName, directoryHint: .isDirectory) : nil
            }
            if let folder {
                do { try await prepareQwen(variant, modelID: modelID, folder: folder) }
                catch is CancellationError { return }
                catch {
                    AppDiagnostics.record(error)
                    if defaults.string(forKey: key) == modelID {
                        restorationNotice = PhoneModels.textModelName(modelID) + " · " + Self.failureMessage(for: error)
                    }
                    return
                }
            }
        }
        await publishCompletionIfReady()
    }

    func cancel() {
        restorationNotice = nil
        tokenizerPreparation?.cancel()
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: previousSelectionKey)
        ModelDownloader.shared.cancelDownload()
    }

    func handleBackgroundEvents(completion: @escaping () -> Void) {
        ModelDownloader.shared.backgroundCompletionHandler = {
            Task { @MainActor in
                await self.finishPendingDownload()
                completion()
            }
        }
        activate()
    }

    private func observeChanges() {
        withObservationTracking {
            _ = ModelDownloader.shared.isDownloading
            _ = ModelDownloader.shared.refreshTrigger
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeChanges()
                await self.finishPendingDownload()
            }
        }
    }

    private func publishCompletionIfReady() async {
        let downloader = ModelDownloader.shared
        let defaults = UserDefaults.standard
        guard !downloader.isDownloading,
              let id = defaults.string(forKey: key),
              let entry = PhoneModels.catalog.first(where: { $0.id == id }),
              PhoneModels.installedDirectory(id) != nil else { return }
        // Honor older pending requests that were explicitly started with “Hent og vælg”.
        if let previousSelection = defaults.string(forKey: previousSelectionKey),
           previousSelection == (defaults.string(forKey: PhoneModels.selectionKey) ?? "apple") {
            defaults.set(id, forKey: PhoneModels.selectionKey)
        }
        restorationNotice = nil
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: previousSelectionKey)
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = "Din lokale model er klar!"
        content.body = entry.name
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: "model-download-\(UUID())", content: content, trigger: nil))
    }
}

@MainActor final class FadedAIModelDownloadDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        FadedKeyboardDismiss.shared.start()
        PCChatBackgroundDelivery.register()
        FadedBackgroundWork.register()
        FadedCastControl.handle = { token, play in
            await CastLibraryBridge.controlCast(token: token, play: play) {
                RenderLiveActivity.shared.controlsEnabled &&
                    (UserDefaults.standard.object(forKey: AppStorageKeys.liveActivityEnabled) as? Bool) != false
            }
        }
        UNUserNotificationCenter.current().delegate = JobNotifications.shared
        UIDevice.current.isBatteryMonitoringEnabled = true
        PhoneModelDownloads.shared.activate()
        StudioImageDownloads.shared.activate()
        GGUFModelDownloads.shared.activate()
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        switch identifier {
        case PhoneModelDownloads.backgroundIdentifier:
            PhoneModelDownloads.shared.handleBackgroundEvents(completion: completionHandler)
        case StudioImageDownloads.backgroundIdentifier:
            StudioImageDownloads.shared.handleBackgroundEvents(completion: completionHandler)
        case GGUFModelDownloads.backgroundIdentifier:
            GGUFModelDownloads.shared.handleBackgroundEvents(completion: completionHandler)
        default:
            completionHandler()
        }
    }
}
