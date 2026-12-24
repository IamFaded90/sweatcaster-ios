// On-device text inference and background model downloads.
import CoreML
import CastBrowserFeature
import CoreMLLLM
import CoreGraphics
import Foundation
import FoundationModels
import Combine
import Observation
import UIKit
import UserNotifications
import CryptoKit

enum SwiftletPack {
    static let compact = CompactSwiftletPack()
    static func supports(_ model: String) -> Bool { model == id || model == compact.id }
    static func verifiedFolder(for model: String) -> URL? {
        if model == id { return ready ? folder : nil }
        if model == compact.id { return compact.ready ? compact.folder : nil }
        return nil
    }

    static let id = "swiftlet:heretic35"
    static let thoroughKey = "faded.swiftlet.heretic35.thorough.v1"
    static let name = "Qwen3.6 35B A3B · Heretic"
    static let folder = URL.applicationSupportDirectory.appendingPathComponent("SwiftletHeretic35")
    static let staging = URL.applicationSupportDirectory.appendingPathComponent("SwiftletHeretic35.partial")
    static var ready: Bool { complete(folder) }
    static var hasFiles: Bool { [folder, staging].contains { FileManager.default.fileExists(atPath: $0.path) } }
    @MainActor static var importing = false
    @MainActor static func remove() throws {
        try removeFiles(staging: staging, folder: folder)
    }

    @MainActor fileprivate static func removeFiles(staging: URL, folder: URL) throws {
        guard !importing, !LocalCompute.isRunning, LocalCompute.queuedCount == 0 else { throw PhoneModelError.downloadBusy }
        let fm = FileManager.default
        for item in [staging, folder] where fm.fileExists(atPath: item.path) { try fm.removeItem(at: item) }
    }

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
    static var fileCount: Int { files.count }
    static var packageBytes: Int64 { files.reduce(0) { $0 + $1.1 } }

    static func transfer(compact small: Bool) -> ModelPackTransfer {
        if small {
            return ModelPackTransfer(pack: "heretic18", files: compact.files,
                                     staging: compact.staging, folder: compact.folder, publicRoot: nil)
        }
        return ModelPackTransfer(pack: "heretic35", files: files,
                                 staging: staging, folder: folder, publicRoot: sourceURL)
    }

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
            throw PhoneModelError.downloadBusy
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
            while let data = try input.read(upToCount: 4 * 1_048_576), !data.isEmpty {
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

/// Only locally packaged weights whose full file list is pinned in the app.
/// Independent from the 35B download, its selection and its Auto preference.
struct CompactSwiftletPack: Sendable {
    let id: String
    let name: String
    let sourceURL: URL
    let folder: URL
    let staging: URL
    let files: [(String, Int64, String)]
    var fileCount: Int { files.count }
    var packageBytes: Int64 { files.reduce(0) { $0 + $1.1 } }
    var hasFiles: Bool { [folder, staging].contains { FileManager.default.fileExists(atPath: $0.path) } }
    var ready: Bool {
        SwiftletPack.complete(folder, entries: files)
    }

    @MainActor func remove() throws {
        try SwiftletPack.removeFiles(staging: staging, folder: folder)
    }

    func install(_ source: URL, progress: @escaping @MainActor @Sendable (Int) -> Void) async throws {
        try await SwiftletPack.installVerified(source, files: files, staging: staging, folder: folder, progress: progress)
    }

    init() {
        // BEGIN GENERATED COMPACT LOCK
        id = "swiftlet:heretic18"
        name = "Qwen3.5 18B A3B · Heretic Coding REAP"
        sourceURL = URL(string: "https://huggingface.co/tvall43/qwen3.5-18b-a3b-reap-coding-heretic-v0/tree/2acbf053c8389ffd99091e70f94fb2db92f78ba1")!
        folder = URL.applicationSupportDirectory.appendingPathComponent("SwiftletHeretic18V1")
        staging = URL.applicationSupportDirectory.appendingPathComponent("SwiftletHeretic18V1.partial")
        files = [
            ("chat_template.jinja", 7756, "a4aee8afcf2e0711942cf848899be66016f8d14a889ff9ede07bca099c28f715"),
            ("config.json", 6829, "754e761740927fcaa307162cd1876672d77bf2012a575075b3f23167022a68ea"),
            ("generation_config.json", 213, "03f22309bf9ee165bf770f4b42fef2953471eb60a1392e8acfa569bf22adbe6e"),
            ("manifest.json", 1967, "4ffd222b9478a4c7c4a5175d5001da0fe66ddd22fb26da66c5687043ee1f790c"),
            ("model.safetensors", 1380735616, "acdafa7cdd2a7fe6afd91f861626bf656a7089214857ac17edd8fe88f2a3c425"),
            ("packed_experts/layer_00.bin", 226492416, "1aec68503f82cd63cb0ff84a110d216ad4c2435f29f998d77502c26a5cb12573"),
            ("packed_experts/layer_01.bin", 226492416, "7bb6468f8b3a35f1083f87529db8c222fdf43767f537fd2927402373d8bab121"),
            ("packed_experts/layer_02.bin", 226492416, "40fb45c3bf019347db9800bf0085e190507232cebf3b1ef90f51e392690cad04"),
            ("packed_experts/layer_03.bin", 226492416, "35c64d0bcb13ed71dcbed7c0463060be8dccfa813351f7d7b14c9da28c192394"),
            ("packed_experts/layer_04.bin", 226492416, "197af60c1145bb9f265f0e0ebdf5bdcb6fa0192151e570c3dd734f7568306c3c"),
            ("packed_experts/layer_05.bin", 226492416, "d9f43452778af530d919466a10a5957c0e33acf425d2d559a10d315b7fd27234"),
            ("packed_experts/layer_06.bin", 226492416, "25076593714f48721a3ef953451f589a1a8a195836c53bcebae807331368c913"),
            ("packed_experts/layer_07.bin", 226492416, "0551b44ee8f273f6fcb43065a3af39bcde23f638cb849bcc0efacb43008559d8"),
            ("packed_experts/layer_08.bin", 226492416, "0b13b4b262401272d894da37c4de78df02729df87c76faf8d0fdc070c8c57949"),
            ("packed_experts/layer_09.bin", 226492416, "217a6c439a9cc4981244659ee4f5332e69d4cde252df2da20426949bc96cb3dc"),
            ("packed_experts/layer_10.bin", 226492416, "2bfd583f8621af512e40fedba6de84fe97e7e0fef1e09f70023fb0c89c63aa83"),
            ("packed_experts/layer_11.bin", 226492416, "64e0e593462df3fe2d3a3b7b6e54124b7eeca679a76622f125982fe14159f42d"),
            ("packed_experts/layer_12.bin", 226492416, "fe53c58055ed54ad6e0cf0014194c5acbf774256b08a32d67344ef59d49ceea2"),
            ("packed_experts/layer_13.bin", 226492416, "0c32455fe2ae100e40b6448533a7ec59f917242b58228e69d3c8cfad26571194"),
            ("packed_experts/layer_14.bin", 226492416, "3839dd2d776668211f53e987db7643821c3ca7e372a94127c5fdb3ba09c3b95d"),
            ("packed_experts/layer_15.bin", 226492416, "1626cc927a465c500c9257aab32afff857a1e62b1309b1dd97ea011134787fd8"),
            ("packed_experts/layer_16.bin", 226492416, "a270e14a3afe9440b327b4e1492bd53883eae874e473faba71a4a1d672c7eece"),
            ("packed_experts/layer_17.bin", 226492416, "616af421ed4f6d9e9b0bc39c7f9616dc24671bbfb4bbd56ff5f3a7ff6dc29434"),
            ("packed_experts/layer_18.bin", 226492416, "64af8d98b58f0a2332981b779fd0cb7a924c2258c8804cce31beff9a49e085a6"),
            ("packed_experts/layer_19.bin", 226492416, "38cb496ecab9b98390fa048f97dfbaac5908e6deca97193441c5c6cef52a02e0"),
            ("packed_experts/layer_20.bin", 226492416, "319fbb8d2f5bf417ed8ce0818f1a0cd949dd92197989a2a770d7a9fc1eaba202"),
            ("packed_experts/layer_21.bin", 226492416, "8493dbe7f472f9e02e288cfd50411e34413799c09441e0c7b30758565f1f2325"),
            ("packed_experts/layer_22.bin", 226492416, "9222c838e69b8782e80fad86ee312de82e3df0870823beb570d50291ec2e6a2b"),
            ("packed_experts/layer_23.bin", 226492416, "65802b8dae642da5f51e1ac14828bf47cf7b46f95ddff827b2d6411d82dbbe27"),
            ("packed_experts/layer_24.bin", 226492416, "25202215c54154a7b2929a28a8eea0fcdf36077998a036b6727a473cfcf7f827"),
            ("packed_experts/layer_25.bin", 226492416, "e4ae14b2b399e7888a605f9c9e24327cac4ceb99af6fe04ea5247e1f69eca4ed"),
            ("packed_experts/layer_26.bin", 226492416, "1be4d4b0de71d15209b72658f1549a6607121958d3fd1c70ab018e221e6e26ba"),
            ("packed_experts/layer_27.bin", 226492416, "8a3aa7e8178d4388cc577908b75f6dfd42738bd6f7bca68f18e6e9901cea4fb8"),
            ("packed_experts/layer_28.bin", 226492416, "0e2bd95a3012c98621954b932865f4e402e945f09d44895f70c9fd1049b0c8ba"),
            ("packed_experts/layer_29.bin", 226492416, "3491f01c58b54e2820088dc9acd32410f2bb11ffe5292d2a3392b2488418ab44"),
            ("packed_experts/layer_30.bin", 226492416, "cab56bf60007c5c9c68ca3949c1af03e50f00cb7beb9524200e447c1ca9ca1db"),
            ("packed_experts/layer_31.bin", 226492416, "dfa91a49d6cf152aa1ab8a734cefd6a34ffa5741fa101f0ff9a5464ace4d1341"),
            ("packed_experts/layer_32.bin", 226492416, "bb5c5121cd87eb0a1d069fbdabcb26b958d92ee806e5aca9f6aba70725938a0b"),
            ("packed_experts/layer_33.bin", 226492416, "7d501887d8165e8c40a165f9b755252b53cee58f378d235d3352fd2f443c5f26"),
            ("packed_experts/layer_34.bin", 226492416, "506c13f3e7147f2ac39be40d8b926e97cad348260563d9f399172bc6a0661c46"),
            ("packed_experts/layer_35.bin", 226492416, "281cc864663e9d81881b9143a77ec9386f4da38a71f9ee3f85fd89d18d417101"),
            ("packed_experts/layer_36.bin", 226492416, "26460da78e0cc7ba171734ad404c21b6fa799b6582af1d8b988299543c63e3e6"),
            ("packed_experts/layer_37.bin", 226492416, "e046ebf3f70159b38c18a109396f898f41402e8d42811481ca71af4cc99c51be"),
            ("packed_experts/layer_38.bin", 226492416, "a531d8d88ebf67dc3146b1772f4e940e05d5ac2ab24a51611de906fb374e6244"),
            ("packed_experts/layer_39.bin", 226492416, "86983834982e54be3e6298af126c484fd609808deafbc0cd70858946168700f5"),
            ("packed_experts/layout.json", 1090, "ad8dfc14fa4027275d8cb69fb3255e176ecfa912fafdefc5be6bb06e275b506b"),
            ("tokenizer.json", 19989510, "639e352c0f904c1875d448ebed6f6faac005fd3eb58393b7f1fb3ff044e5ca03"),
            ("tokenizer_config.json", 8986, "6ed354941bbd2facd39d1d2a059f865c20788b1fb32aefd97f35e1790939f305"),
        ]
        // END GENERATED COMPACT LOCK
    }
}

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
        var choices: [TextOption] = [.init(id: "apple", name: "Apple Foundation Models")] +
            catalog.map { TextOption(id: $0.selectionID, name: $0.name) } +
            [.init(id: DolphinPhoneRuntime.modelID, name: DolphinPhoneRuntime.modelName)] +
            [.init(id: "imported", name: "Importeret model")] +
            GGUFPhoneModel.installed.filter { !known.contains($0.id) }
                .map { TextOption(id: $0.id, name: $0.name) }
        if SwiftletPack.ready { choices.append(.init(id: SwiftletPack.id, name: SwiftletPack.name)) }
        let compact = SwiftletPack.compact
        if compact.ready { choices.append(.init(id: compact.id, name: compact.name)) }
        return FadedModelRegistry.unique(choices)
    }

    static func textModelName(_ id: String) -> String {
        switch selectionID(for: id) {
        case "apple": "Apple Foundation Models"
        case SwiftletPack.id: SwiftletPack.name
        case SwiftletPack.compact.id: SwiftletPack.compact.name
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
        if SwiftletPack.hasFiles { folders[SwiftletPack.id] = SwiftletPack.ready ? SwiftletPack.folder : SwiftletPack.staging }
        let compact = SwiftletPack.compact
        if compact.hasFiles { folders[compact.id] = compact.ready ? compact.folder : compact.staging }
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

    static var appleSupportsChat: Bool { appleSupports("da-DK") }
    static var appleSupportsUSChat: Bool { appleSupports("en-US") }

    private static func appleSupports(_ locale: String) -> Bool {
        guard #available(iOS 26.0, *), appleAvailable else { return false }
        return SystemLanguageModel.default.supportsLocale(Locale(identifier: locale))
    }

    static var appleDiagnostics: String {
        guard #available(iOS 26.0, *) else { return "Apple-modellen kræver iOS 26 eller nyere." }
        let model = SystemLanguageModel.default
        switch model.availability {
        case .unavailable(.appleIntelligenceNotEnabled): return "Slå Apple Intelligence til i Indstillinger."
        case .unavailable(.deviceNotEligible): return "Denne enhed understøtter ikke Apple Intelligence."
        case .unavailable(.modelNotReady): return "Apple-modellen er ved at blive klar. Prøv igen senere."
        case .available: break
        default: return "Apple-modellen er ikke tilgængelig lige nu."
        }
        var description = "Apple på iPhone · variant ikke oplyst"
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) { description = model.variant.displayName }
        #endif
        #if compiler(>=6.3)
        description += " · \(model.contextSize) tokens"
        #endif
        let da = appleSupportsChat ? "understøttet" : "ikke understøttet"
        let us = appleSupportsUSChat ? "understøttet" : "ikke understøttet"
        return "\(description)\nDansk \(da) · Engelsk (USA) \(us)"
    }

    static var importedFolder: URL {
        URL.applicationSupportDirectory.appending(path: "ImportedPhoneModels", directoryHint: .isDirectory)
    }

    static func supportsLocalInference(_ id: String) -> Bool {
        let id = selectionID(for: id)
        if id == "apple" || id == "imported" { return true }
        if SwiftletPack.supports(id) { return SwiftletPack.verifiedFolder(for: id) != nil }
        if id == DolphinPhoneRuntime.modelID { return true }
        if id.hasPrefix(GGUFPhoneModel.prefix) { return GGUFPhoneModel.installed(id: id) != nil }
        return catalog.contains { $0.id == id && $0.model != nil && $0.unavailableReason == nil }
    }

    static func isReady(_ id: String) -> Bool {
        let id = selectionID(for: id)
        if id == "apple" { return appleAvailable }
        if SwiftletPack.supports(id) { return SwiftletPack.verifiedFolder(for: id) != nil }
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
        if SwiftletPack.supports(modelID) { return 3_072 }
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
        case PhoneModels.miniCPMCatalogID, GGUFPhoneModel.miniCPMID: ["long_context"]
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
        SwiftletTransfer.shared.restore()
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        switch identifier {
        case SwiftletTransfer.identifier:
            SwiftletTransfer.shared.restore(completionHandler)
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

// Build 19's background transport uses the same manifest, destination and import lock as SweatCaster.
extension SwiftletPack {
    static let didChange = Notification.Name("FadedAI.swiftletPackChanged")
    static func complete(_ folder: URL, entries: [(String, Int64, String)] = files) -> Bool {
        let fm = FileManager.default
        guard let directory = try? fm.attributesOfItem(atPath: folder.path),
              (directory[.type] as? FileAttributeType) == .typeDirectory,
              let marker = try? fm.attributesOfItem(atPath: folder.appendingPathComponent(".verified-v1").path),
              (marker[.type] as? FileAttributeType) == .typeRegular,
              !entries.isEmpty else { return false }
        if entries.contains(where: { $0.0.hasPrefix("packed_experts/") }) {
            guard let experts = try? fm.attributesOfItem(atPath: folder.appendingPathComponent("packed_experts").path),
                  (experts[.type] as? FileAttributeType) == .typeDirectory else { return false }
        }
        return entries.allSatisfy { name, bytes, _ in
            guard let attrs = try? fm.attributesOfItem(atPath: folder.appendingPathComponent(name).path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular,
                  let size = attrs[.size] as? NSNumber else { return false }
            return size.int64Value == bytes
        }
    }

    static var installedFiles: Bool { FileManager.default.fileExists(atPath: folder.path) }
    static let sourceURL = URL(string: "https://huggingface.co/jbenzaquen/Qwen3.6-35B-A3B-Uncensored-Heretic-QPack/resolve/15d6c8355e798f312417b460eb116f623f3b81fe/")!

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

@MainActor final class SwiftletTransfer: NSObject, ObservableObject, @preconcurrency URLSessionDownloadDelegate {
    static let shared = SwiftletTransfer()
    @Published private(set) var rangeCompact: Bool?
    @Published private(set) var rangeMessage = ""
    @Published private(set) var rangeFraction: Double = 0
    private var foreground: Task<Void, Never>?
    var hasSuspendedJobs: Bool { !jobs.isEmpty || !mode.isEmpty }
    var active: Bool { running || busy || rangeCompact != nil }

    func begin(compact: Bool, pc: LiveAPI?) {
        guard !active, !SwiftletPack.importing,
              !(compact ? SwiftletPack.compact.ready : SwiftletPack.ready) else { return }
        let transfer = SwiftletPack.transfer(compact: compact)
        // Keep partially received byte ranges in their original transfer format.
        let hasRanges = transfer.files.contains {
            fm.fileExists(atPath: transfer.staging.appendingPathComponent($0.0).appendingPathExtension("part").path)
        }
        if !compact && SwiftletPack.installedFiles {
            message = "Modelpakken er ufuldstændig. Slet appens kopi, og hent pakken igen."
            return
        }
        if !compact && (!hasRanges || hasSuspendedJobs) { start(); return }
        startRange(compact: compact, pc: pc)
    }

    func startRange(compact: Bool, pc: LiveAPI?) {
        guard !active, !SwiftletPack.importing, compact || !hasSuspendedJobs,
              !(compact ? SwiftletPack.compact.ready : SwiftletPack.ready) else { return }
        let transfer = SwiftletPack.transfer(compact: compact)
        let pcs = ModelPackTransfer.pairedPCs(pc)
        rangeCompact = compact
        rangeMessage = "Forbereder hentning…"
        rangeFraction = 0
        SwiftletPack.importing = true
        foreground = Task {
            defer {
                foreground = nil
                rangeCompact = nil
                SwiftletPack.importing = false
                NotificationCenter.default.post(name: SwiftletPack.didChange, object: nil)
            }
            do {
                try await transfer.fetch(pcs: pcs) { [weak self] label, bytes, total in
                    self?.rangeFraction = Double(bytes) / Double(max(1, total))
                    self?.rangeMessage = label + " · " + ModelDiskStorage.gigabytes(bytes) + " af " + ModelDiskStorage.gigabytes(total)
                }
                rangeMessage = "Filerne er kontrolleret."
            } catch {
                rangeMessage = Task.isCancelled ? "Hentning stoppet. Gemte dele kan genoptages." : error.localizedDescription
            }
            lastRangeCompact = compact
        }
    }
    @Published private(set) var lastRangeCompact: Bool?
    func pauseRange() { foreground?.cancel() }
    func clearRangeMessage(compact: Bool) {
        if lastRangeCompact == compact { lastRangeCompact = nil; rangeMessage = "" }
    }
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
    private var entries: [(String,Int64,String)] { SwiftletPack.files }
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
        guard !initialized else { return }
        guard !mode.isEmpty || completion != nil else { return }
        if mode.isEmpty {
            // Reconnect only to drain late events, without taking the import lock.
            _ = session
            return
        }
        initialized = true
        busy = true
        SwiftletPack.importing = true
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
            SwiftletPack.importing = false
            if SwiftletPack.installedFiles {
                for task in jobs.values { task.cancel() }
                jobs.removeAll()
                mode = ""
                message = SwiftletPack.ready ? "" : "Modelpakken mangler filer. Slet appens kopi og hent igen."
                return
            }
            if mode == "verify" {
                mode = "pause"
                scan()
                message = "Kontrollen blev afbrudt. Tryk på Fortsæt hentning for at kontrollere filerne igen."
            }
            else if mode == "run" {
                // Older versions kept "run" during verification. Avoid a launch loop.
                scan()
                if jobs.isEmpty && done.count == entries.count && !SwiftletPack.installedFiles {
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
              task.originalRequest?.url == SwiftletPack.sourceURL.appendingPathComponent(entries[i].0) else { return nil }
        return i
    }
    private func scan() {
        done = Set(entries.indices.filter { i in
            let url = SwiftletPack.staging.appendingPathComponent(entries[i].0)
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
    private func start() {
        guard !busy, !running, !SwiftletPack.importing, !SwiftletPack.installedFiles else { return }
        do {
            clearRangeMessage(compact: false)
            var dir = SwiftletPack.staging
            for path in [dir, dir.appendingPathComponent("packed_experts")] where fm.fileExists(atPath: path.path) {
                let info = try path.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard info.isDirectory == true, info.isSymbolicLink != true else { throw ModelPackTransfer.Failure.unsafe }
            }
            try fm.createDirectory(at:dir.appendingPathComponent("packed_experts"),withIntermediateDirectories:true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try dir.setResourceValues(flags)
            scan()
            if let free = try dir.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               free < SwiftletPack.packageBytes - bytes + 1_073_741_824 {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            mode = "run"
            initialized = true
            sampleTime = ProcessInfo.processInfo.systemUptime
            sampleBytes = bytes
            speed = ""
            running = true
            SwiftletPack.importing = true
            failed = false
            for i in entries.indices where !done.contains(i) {
                let task = jobs[i] ?? session.downloadTask(with:SwiftletPack.sourceURL.appendingPathComponent(entries[i].0))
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
        guard !busy, rangeCompact == nil else { return }
        mode = "pause"
        running = false
        speed = ""
        SwiftletPack.importing = false
        for task in jobs.values where task.state == .running { task.suspend() }
        message = "Hentning sat på pause"
    }
    func remove() throws {
        guard !running, !busy, !SwiftletPack.importing, !LocalCompute.isRunning, LocalCompute.queuedCount == 0 else { throw PhoneModelError.downloadBusy }
        mode = ""
        for task in jobs.values { task.cancel() }
        jobs.removeAll()
        received.removeAll()
        try SwiftletPack.remove()
        clearRangeMessage(compact: false)
        NotificationCenter.default.post(name: SwiftletPack.didChange, object: nil)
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
        guard !mode.isEmpty, mode != "verify", let i = index(task), (busy && jobs[i] == nil) || jobs[i]?.taskIdentifier == task.taskIdentifier else { return }
        let (path,size,_) = entries[i]
        do {
            guard let http = task.response as? HTTPURLResponse, [200,206].contains(http.statusCode),
                  try location.resourceValues(forKeys:[.fileSizeKey]).fileSize == Int(size) else { throw PhoneModelError.invalidBundle }
            let target = SwiftletPack.staging.appendingPathComponent(path)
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
                SwiftletPack.importing = false
                if mode.isEmpty { NotificationCenter.default.post(name:SwiftletPack.didChange,object:nil) }
            }
            do {
                try await Task.detached(priority:.utility) { try SwiftletPack.verifyPackage() }.value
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
