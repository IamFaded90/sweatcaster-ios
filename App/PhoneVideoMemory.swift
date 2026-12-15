import Foundation

enum PhoneVideoLength: Int, CaseIterable, Identifiable, Sendable {
    case twoSeconds = 33
    case threeSeconds = 49

    static let framesPerSecond: Int32 = 16
    var id: Int { rawValue }
    var title: String { self == .twoSeconds ? "2 sekunder" : "3 sekunder" }
    var duration: TimeInterval { Double(rawValue) / Double(Self.framesPerSecond) }
    var baseWanMinimumMiB: UInt64 { self == .twoSeconds ? 5_500 : 5_800 }

    func acceptsExportDuration(_ seconds: TimeInterval) -> Bool {
        // The last presentation timestamp and the end of its frame differ by
        // one frame. Accept normal container rounding around either boundary.
        seconds.isFinite && abs(seconds - duration) <= 1 / Double(Self.framesPerSecond) + 0.001
    }
}

enum PhoneVideoPrompt {
    static func validate(_ prompt: String) -> Result<String, Problem> {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.empty) }
        guard text.count <= 1_000 else { return .failure(.tooLong) }
        // A NUL in a pasted string would silently cut it short in the native API.
        guard !text.utf8.contains(0) else { return .failure(.invalidCharacter) }
        return .success(text)
    }

    enum Problem: LocalizedError, Equatable {
        case empty, tooLong, invalidCharacter

        var errorDescription: String? {
            switch self {
            case .empty: "Skriv, hvad der skal bevæge sig."
            case .tooLong: "Forkort beskrivelsen til højst 1.000 tegn."
            case .invalidCharacter: "Beskrivelsen indeholder et ugyldigt tegn. Prøv at skrive den del igen."
            }
        }
    }
}

/// Resource readings only. Prompts, images and file paths never enter this log.
struct PhoneVideoMemory: Sendable {
    enum Phase: String, CaseIterable, Sendable {
        case preparation, loading, text, sampling, decoding, exporting
        var title: String {
            switch self {
            case .preparation: "Klargøring"
            case .loading: "Indlæsning"
            case .text: "Tekstencoder"
            case .sampling: "Videomodel"
            case .decoding: "Videodecoder"
            case .exporting: "Gemning"
            }
        }
    }
    struct Reading: Sendable, Equatable {
        var lowestAvailableMiB: UInt64
        var highestFootprintMiB: UInt64?
        var samples: Int
    }
    private(set) var readings: [Phase: Reading] = [:]
    private(set) var phase: Phase = .preparation
    private(set) var elapsedSeconds: Int = 0
    private(set) var availableMiB: UInt64 = 0

    mutating func record(phase: Phase? = nil, availableBytes: UInt64,
                         footprintBytes: UInt64?, elapsed: TimeInterval) {
        if let phase { self.phase = phase }
        availableMiB = availableBytes / 1_048_576
        let used = footprintBytes.map { $0 / 1_048_576 }
        var reading = readings[self.phase] ?? Reading(
            lowestAvailableMiB: availableMiB, highestFootprintMiB: nil, samples: 0)
        reading.lowestAvailableMiB = min(reading.lowestAvailableMiB, availableMiB)
        if let used { reading.highestFootprintMiB = max(reading.highestFootprintMiB ?? 0, used) }
        reading.samples += 1
        readings[self.phase] = reading
        if elapsed.isFinite { elapsedSeconds = max(elapsedSeconds, Int(min(max(elapsed, 0), 86_400))) }
    }

    var summary: String {
        let phases = Phase.allCases.compactMap { phase -> String? in
            guard let reading = readings[phase] else { return nil }
            let peak = reading.highestFootprintMiB.map { "\($0)" } ?? "?"
            return "\(phase.title): top \(peak) MiB, mindste råderum \(reading.lowestAvailableMiB) MiB"
        }
        return "\(elapsedSeconds) sek. · " + phases.joined(separator: " · ")
    }
}

/// Check the visible raster both before compression and after decoding the MP4.
/// One reference frame is enough. Never mistake padding or alpha for motion.
struct PhoneVideoFrameCheck {
    enum Problem: LocalizedError, Equatable {
        case unreadable(Int)
        case timing(Int)
        case count(expected: Int, actual: Int)
        case blank
        case frozen

        var errorDescription: String? {
            switch self {
            case .unreadable(let frame): "Billede \(frame) kunne ikke læses i den forventede størrelse. Prøv at lave klippet igen."
            case .timing(let frame): "Billede \(frame) har et forkert afspilningstidspunkt. Prøv at lave klippet igen."
            case .count(let expected, let actual): "Videoen indeholdt \(actual) billeder. Der skulle være \(expected). Prøv at lave klippet igen."
            case .blank: "Alle videobilleder var ensfarvede. Prøv en beskrivelse med et tydeligt motiv og en baggrund."
            case .frozen: "Alle videobilleder var identiske. Beskriv en synlig bevægelse, og prøv igen."
            }
        }
    }

    let width: Int
    let height: Int
    let frameCount: Int
    let frameRate: Int32
    private(set) var count = 0
    private var reference: [UInt32] = []
    private var hasDetail = false
    private var hasChange = false

    init(width: Int, height: Int, frameCount: Int, frameRate: Int32) {
        self.width = width
        self.height = height
        self.frameCount = frameCount
        self.frameRate = frameRate
    }

    mutating func append(_ bytes: UnsafeRawBufferPointer, bytesPerRow: Int, presentationTime: TimeInterval) throws {
        guard count < frameCount else { throw Problem.count(expected: frameCount, actual: count + 1) }
        guard (1...4_096).contains(width), (1...4_096).contains(height),
              bytesPerRow >= width * 4, bytesPerRow <= Int.max / height,
              bytes.count >= bytesPerRow * height else { throw Problem.unreadable(count + 1) }
        // AVFoundation may round a timestamp to the container's time scale.
        // Check each expected position to avoid accepting skipped or repeated frames.
        guard frameRate > 0, presentationTime.isFinite, presentationTime >= 0,
              abs(presentationTime - Double(count) / Double(frameRate)) <= min(0.002, 0.25 / Double(frameRate))
        else { throw Problem.timing(count + 1) }

        defer { count += 1 }
        guard !hasDetail || !hasChange else { return }
        func color(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16
        }
        // Compare with the first frame across the entire clip. Even a single
        // late pixel change counts, and solid fades at either end are valid.
        let first = color(0)
        if count == 0 { reference.reserveCapacity(width * height) }
        for y in 0..<height {
            for x in 0..<width {
                let pixel = color(y * bytesPerRow + x * 4)
                if pixel != first { hasDetail = true }
                if count == 0 { reference.append(pixel) }
                else if !hasChange, pixel != reference[y * width + x] {
                    hasChange = true
                    reference = []
                }
                if hasChange && hasDetail { return }
            }
        }
    }

    func finish() throws {
        guard count == frameCount else { throw Problem.count(expected: frameCount, actual: count) }
        guard hasDetail else { throw Problem.blank }
        guard hasChange else { throw Problem.frozen }
    }
}

/// Wan's decoded tensor is RGB, normalized to -1...1. AVAssetWriter consumes BGRA8.
/// The row writer respects CVPixelBuffer padding and never creates PNGs or CGImages.
enum PhoneVideoPixels {
    static func copyRGB8(_ source: UnsafeBufferPointer<UInt8>, width: Int, height: Int,
                         to destination: UnsafeMutableRawBufferPointer, bytesPerRow: Int) -> Bool {
        guard (1...4_096).contains(width), (1...4_096).contains(height), bytesPerRow >= width * 4,
              bytesPerRow <= Int.max / height, source.count >= width * height * 3,
              destination.count >= bytesPerRow * height,
              let output = destination.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
        for y in 0..<height { for x in 0..<width {
            let i = (y * width + x) * 3, o = y * bytesPerRow + x * 4
            output[o] = source[i + 2]; output[o + 1] = source[i + 1]
            output[o + 2] = source[i]; output[o + 3] = 255
        } }
        return true
    }

    static func byte(_ value: Float) -> UInt8 {
        guard value.isFinite else { return 0 }
        return UInt8(min(max((value + 1) * 127.5, 0), 255))
    }

    static func copyRGB<T: BinaryFloatingPoint>(
        _ source: UnsafeBufferPointer<T>, width: Int, height: Int,
        to destination: UnsafeMutableRawBufferPointer, bytesPerRow: Int
    ) -> Bool {
        // Bound dimensions before arithmetic; reject truncated tensors and undersized buffers.
        guard (1...4_096).contains(width), (1...4_096).contains(height),
              bytesPerRow >= width * 4, bytesPerRow <= Int.max / height,
              source.count >= width * height * 3, destination.count >= bytesPerRow * height,
              let output = destination.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 3, o = y * bytesPerRow + x * 4
                output[o] = byte(Float(source[i + 2]))
                output[o + 1] = byte(Float(source[i + 1]))
                output[o + 2] = byte(Float(source[i]))
                output[o + 3] = 255
            }
        }
        return true
    }
}
