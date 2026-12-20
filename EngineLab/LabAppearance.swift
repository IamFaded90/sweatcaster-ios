import Foundation

enum LabBackdrop: String, CaseIterable {
    case tint, graphite, obsidian, photo

    var title: String {
        switch self {
        case .tint: "Farve"
        case .graphite: "Grafit"
        case .obsidian: "Sort"
        case .photo: "Eget foto"
        }
    }

    var asset: String? {
        switch self {
        case .graphite: "BlackGraphite"
        case .obsidian: "BlackObsidian"
        default: nil
        }
    }

    static func resolved(_ saved: String, hasPhoto: Bool) -> Self {
        guard let choice = Self(rawValue: saved), choice != .photo || hasPhoto else { return .tint }
        return choice
    }

    static func degrees(_ value: Double) -> Double {
        value.isFinite ? min(360, max(0, value)) : 310
    }

    // Let the studio's short colour strip cross red continuously. Outside
    // this range the full spectrum opens with the user's exact saved hue.
    static let studioRange: ClosedRange<Double> = 290...396
    static func warmPosition(_ degrees: Double) -> Double? {
        guard degrees.isFinite, (0...360).contains(degrees) else { return nil }
        let x = degrees < studioRange.lowerBound ? degrees + 360 : degrees
        return studioRange.contains(x) ? x : nil
    }

    static func hue(at x: Double) -> Double {
        degrees(x > 360 ? x - 360 : x)
    }
}

/// One private, replaceable, metadata-free copy, never a Photos identifier or an external file.
struct LabWallpaperFile: Sendable {
    let directory: URL
    var file: URL { directory.appendingPathComponent("wallpaper.jpg") }
    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    func replace(with jpeg: Data) throws {
        guard !jpeg.isEmpty, jpeg.count <= 8_000_000 else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        var storage = directory
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try storage.setResourceValues(flags)
        try jpeg.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try jpeg.write(to: file, options: [.atomic])
        #endif
    }

    func remove() throws {
        if exists { try FileManager.default.removeItem(at: file) }
    }
}

enum LabDaylight: Equatable {
    case dawn, day, dusk, night
    static func at(hour: Int, elevation: Double?) -> Self {
        if let elevation, elevation.isFinite {
            if elevation < -7 { return .night }
            if elevation < 7 { return hour < 12 ? .dawn : .dusk }
            return .day
        }
        switch hour {
        case 5..<8: return .dawn
        case 8..<18: return .day
        case 18..<23: return .dusk
        default: return .night
        }
    }
    static func greeting(hour: Int) -> String {
        switch hour {
        case 5..<10: "Godmorgen"
        case 10..<18: "Goddag"
        case 18..<23: "God aften"
        default: "Godnat"
        }
    }
}
