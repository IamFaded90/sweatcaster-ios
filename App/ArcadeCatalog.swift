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

// The two Game Boy machines use the same Delta core. Their existing ROM
// extensions distinguish them in the library without migrating saved games.
enum ArcadeConsole: CaseIterable, Hashable {
    case gameBoy, gameBoyColor, gameBoyAdvance, nes, snes, n64, ds

    var title: String {
        switch self {
        case .gameBoy: "Game Boy"
        case .gameBoyColor: "Game Boy Color"
        case .gameBoyAdvance: "Game Boy Advance"
        case .nes: "NES"
        case .snes: "Super Nintendo"
        case .n64: "Nintendo 64"
        case .ds: "Nintendo DS"
        }
    }

    var fileTypes: [String] {
        switch self {
        case .gameBoy: ["gb"]
        case .gameBoyColor: ["gbc"]
        case .gameBoyAdvance: ArcadeSystem.gameBoyAdvance.extensions
        case .nes: ArcadeSystem.nes.extensions
        case .snes: ArcadeSystem.snes.extensions
        case .n64: ArcadeSystem.n64.extensions
        case .ds: ArcadeSystem.ds.extensions
        }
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
    var headerIdentity: ArcadeHeaderIdentity?
    var controllerLayout: ArcadeControllerLayout?

    // Plan 5 (06C/S02): spil uden eget layout bruger konsollens profil, så
    // det valg, brugeren laver i konsolkortet, faktisk når afspilleren
    // (ArcadePlayer bruger record.resolvedLayout).
    var resolvedLayout: ArcadeControllerLayout { controllerLayout ?? ArcadeConsoleProfiles.layout(for: console) }

    var safeCoverFileName: String? {
        guard let coverFileName, coverFileName.hasPrefix("cover-"), coverFileName.hasSuffix(".jpg"),
              UUID(uuidString: String(coverFileName.dropFirst(6).dropLast(4))) != nil
        else { return nil }
        return coverFileName
    }

    var console: ArcadeConsole {
        switch system {
        case .gameBoy: URL(fileURLWithPath: fileName).pathExtension.lowercased() == "gbc" ? .gameBoyColor : .gameBoy
        case .gameBoyAdvance: .gameBoyAdvance
        case .nes: .nes
        case .snes: .snes
        case .n64: .n64
        case .ds: .ds
        }
    }

    func matches(console filter: ArcadeConsole?, search: String, favoritesOnly: Bool) -> Bool {
        guard filter == nil || filter == console, !favoritesOnly || favorite else { return false }
        return search.isEmpty || title.localizedStandardContains(search) || console.title.localizedStandardContains(search)
            || headerIdentity?.title?.localizedStandardContains(search) == true
            || headerIdentity?.productCode?.localizedStandardContains(search) == true
            || (system != .gameBoy && system.title.localizedStandardContains(search))
    }

    static func mostRecentlyPlayed(in games: [Self], console: ArcadeConsole?, favoritesOnly: Bool) -> Self? {
        games.lazy.filter {
            $0.lastPlayed != nil && $0.matches(console: console, search: "", favoritesOnly: favoritesOnly)
        }.max { left, right in
            let a = left.lastPlayed ?? .distantPast, b = right.lastPlayed ?? .distantPast
            return a == b ? left.id.uuidString < right.id.uuidString : a < b
        }
    }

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


/// Read-only identification from a bounded ROM header, never from a network lookup.
struct ArcadeHeaderIdentity: Codable, Equatable, Sendable {
    let title: String?
    let productCode: String?

    static let readLimit = 0x160

    static func parse(_ data: Data, system: ArcadeSystem) -> Self? {
        let bytes = Array(data.prefix(readLimit))
        func ascii(_ range: Range<Int>) -> String? {
            guard range.lowerBound >= 0, range.upperBound <= bytes.count else { return nil }
            let text = bytes[range].prefix { $0 != 0 }
            guard !text.isEmpty, text.allSatisfy({ (32...126).contains($0) }) else { return nil }
            let value = String(decoding: text, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            return value.rangeOfCharacter(from: .alphanumerics) == nil ? nil : value
        }
        let title: String?
        let code: String?
        switch system {
        case .gameBoy:
            guard bytes.count >= 0x150 else { return nil }
            let sum = bytes[0x134..<0x14d].reduce(UInt8(0)) { ($0 &- $1) &- 1 }
            guard sum == bytes[0x14d] else { return nil }
            let color = bytes[0x143] == 0x80 || bytes[0x143] == 0xc0
            let manufacturer = color ? ascii(0x13f..<0x143) : nil
            let qualified = manufacturer.flatMap { $0.count == 4 && $0.utf8.allSatisfy(isCodeByte) ? $0 : nil }
            title = ascii(0x134..<(qualified != nil ? 0x13f : color ? 0x143 : 0x144))
            code = qualified
        case .gameBoyAdvance:
            guard bytes.count >= 0xc0, bytes[0xb2] == 0x96 else { return nil }
            let check = bytes[0xa0..<0xbd].reduce(UInt8(0)) { $0 &- $1 } &- 0x19
            guard check == bytes[0xbd] else { return nil }
            title = ascii(0xa0..<0xac)
            code = ascii(0xac..<0xb0).flatMap { $0.count == 4 && $0.utf8.allSatisfy(isCodeByte) ? $0 : nil }
        case .ds:
            guard bytes.count >= 0x160 else { return nil }
            let crc = bytes[0..<0x15e].reduce(UInt16(0xffff)) { partial, byte in
                var current = partial ^ UInt16(byte)
                for _ in 0..<8 { current = (current >> 1) ^ ((current & 1) == 1 ? 0xa001 : 0) }
                return current
            }
            guard crc == UInt16(bytes[0x15e]) | (UInt16(bytes[0x15f]) << 8) else { return nil }
            title = ascii(0..<12)
            code = ascii(12..<16).flatMap { $0.count == 4 && $0.utf8.allSatisfy(isCodeByte) ? $0 : nil }
        case .nes, .snes, .n64:
            return nil
        }
        return title == nil && code == nil ? nil : .init(title: title, productCode: code)
    }

    private static func isCodeByte(_ value: UInt8) -> Bool {
        (48...57).contains(value) || (65...90).contains(value)
    }
}


enum ArcadeControllerLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard, swapAB
    var id: String { rawValue }
    var title: String { self == .standard ? "Standard" : "Byt A og B" }

    func mapped(_ standardButton: String) -> String {
        guard self == .swapAB else { return standardButton }
        if standardButton == "a" { return "b" }
        if standardButton == "b" { return "a" }
        return standardButton
    }
}

/// Runde D (06C/06F): controllerprofil pr. konsol, adskilt fra det enkelte
/// spils eget layout (ArcadeGame.controllerLayout). Nulstilling sætter kun
/// konsollens profil tilbage til standard og rører aldrig spillets egne valg.
enum ArcadeConsoleProfiles {
    /// Plan 5 (S02-note): stabil nøgle pr. konsolnavn i stedet for den gamle
    /// positionsbaserede nøgle (allCases-indeks), så en fremtidig omrokering
    /// af ArcadeConsole.allCases ikke flytter profiler til forkerte konsoller.
    /// Gamle nøgler læses fortsat som fallback, så eksisterende profiler
    /// ikke går tabt ved skiftet.
    static func stableName(for console: ArcadeConsole) -> String {
        switch console {
        case .gameBoy: "gameBoy"
        case .gameBoyColor: "gameBoyColor"
        case .gameBoyAdvance: "gameBoyAdvance"
        case .nes: "nes"
        case .snes: "snes"
        case .n64: "n64"
        case .ds: "ds"
        }
    }
    private static func key(_ console: ArcadeConsole) -> String {
        "fadedai.arcade.console-profile." + stableName(for: console)
    }
    private static func legacyKey(_ console: ArcadeConsole) -> String {
        "fadedai.arcade.console-profile." + String(ArcadeConsole.allCases.firstIndex(of: console) ?? 0)
    }
    static func layout(for console: ArcadeConsole, defaults: UserDefaults = .standard) -> ArcadeControllerLayout {
        defaults.string(forKey: key(console)).flatMap(ArcadeControllerLayout.init(rawValue:))
            ?? defaults.string(forKey: legacyKey(console)).flatMap(ArcadeControllerLayout.init(rawValue:))
            ?? .standard
    }
    static func set(_ layout: ArcadeControllerLayout, for console: ArcadeConsole, defaults: UserDefaults = .standard) {
        defaults.set(layout.rawValue, forKey: key(console))
    }
    static func reset(_ console: ArcadeConsole, defaults: UserDefaults = .standard) {
        defaults.set(ArcadeControllerLayout.standard.rawValue, forKey: key(console))
    }
}

enum ArcadeSaveSlot: String, CaseIterable, Identifiable, Sendable {
    case resume, checkpoint
    var id: String { rawValue }
    var title: String { self == .resume ? "Seneste position" : "Checkpoint" }
    var stateFile: String { rawValue + ".state" }
    var thumbnailFile: String { rawValue + "-thumbnail.json" }
}

struct ArcadeStateThumbnail: Codable, Sendable {
    let savedAt: Date
    let stateBytes: Int
    let jpeg: Data

    static let maximumImageBytes = 250_000
    static let maximumFileBytes = 400_000

    func matches(savedAt: Date, stateBytes: Int) -> Bool {
        self.savedAt == savedAt && self.stateBytes == stateBytes && stateBytes > 0
            && !jpeg.isEmpty && jpeg.count <= Self.maximumImageBytes
    }
}
