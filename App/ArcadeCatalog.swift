import Foundation

enum ArcadeSystem: String, Codable, CaseIterable, Identifiable, Sendable {
    case gameBoy, gameBoyAdvance, nes, snes, n64, ds
    var id: String { rawValue }
    var title: String {
        switch self {
        case .gameBoy: "Game Boy / Color"
        case .gameBoyAdvance: "Game Boy Advance"
        case .nes: "Nintendo"
        case .snes: "Super Nintendo"
        case .n64: "Nintendo 64"
        case .ds: "Nintendo DS"
        }
    }
    var extensions: [String] {
        switch self {
        case .gameBoy: ["gb", "gbc"]
        case .gameBoyAdvance: ["gba"]
        case .nes: ["nes"]
        case .snes: ["sfc", "smc"]
        case .n64: ["z64", "n64", "v64"]
        case .ds: ["nds"]
        }
    }
    static func matching(_ name: String) -> Self? {
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        return allCases.first { $0.extensions.contains(ext) }
    }
}

struct ArcadeGame: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var system: ArcadeSystem
    var fileName: String
    var imported: Date
    var lastPlayed: Date?
    var favorite = false
    var coverFileName: String?

    var hasSafeFileName: Bool {
        ArcadeFilePolicy.isLeaf(fileName) && system.extensions.contains(URL(fileURLWithPath: fileName).pathExtension.lowercased())
    }
}

enum ArcadeFilePolicy {
    static let maximumROMBytes: Int64 = 1_073_741_824
    static let maximumArchiveEntries = 4096
    static func isLeaf(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.contains(":")
    }
    static func isSafeArchivePath(_ path: String) -> Bool {
        let parts = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains(":") }
    }
    static func isAcceptedDownload(_ name: String) -> Bool {
        ArcadeSystem.matching(name) != nil || URL(fileURLWithPath: name).pathExtension.lowercased() == "zip"
    }
    static func readableTitle(_ name: String) -> String {
        let title = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return String((title.isEmpty ? "Mit spil" : title).prefix(140))
    }
}

enum ArcadeError: LocalizedError {
    case unsupported, invalidFile, tooLarge, unsafeArchive, noGame, multipleGames, missingFile
    var errorDescription: String? {
        switch self {
        case .unsupported: "Vælg et spil til Game Boy, GBA, NES, SNES, Nintendo 64 eller DS. ZIP kan også importeres."
        case .invalidFile: "Filen ligner ikke et komplet spil til den valgte konsol."
        case .tooLarge: "Spilfilen er for stor. Grænsen er 1 GB."
        case .unsafeArchive: "ZIP-filen kunne ikke importeres. Vælg den udpakkede spilfil fra Filer."
        case .noGame: "Der blev ikke fundet en understøttet spilfil i ZIP-filen."
        case .multipleGames: "ZIP-filen indeholder flere spil. Pak den ud i Filer, og vælg det spil, du vil importere."
        case .missingFile: "Spilfilen eller den gemte position mangler."
        }
    }
}
