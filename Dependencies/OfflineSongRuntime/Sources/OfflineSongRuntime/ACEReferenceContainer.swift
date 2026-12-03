import Foundation

/// Downloaded audio can have a misleading suffix, such as MP4/AAC named .mp3.
/// Detect common audio containers before Core Audio chooses a decoder.
/// Correct only a temporary copy;
/// never rename the user's file or re-encode its compressed audio.
enum ACEReferenceContainer {
    static let correctedExtensions: Set<String> = ["m4a", "wav", "aiff", "caf", "flac", "mp3", "aac"]

    static func preferredExtension(header: Data) -> String? {
        guard header.count >= 12 else { return nil }
        let bytes = [UInt8](header.prefix(12))
        if Array(bytes[4..<8]) == Array("ftyp".utf8) { return "m4a" }
        if Array(bytes[0..<4]) == Array("RIFF".utf8), Array(bytes[8..<12]) == Array("WAVE".utf8) { return "wav" }
        if Array(bytes[0..<4]) == Array("FORM".utf8),
           [Array("AIFF".utf8), Array("AIFC".utf8)].contains(Array(bytes[8..<12])) { return "aiff" }
        if Array(bytes[0..<4]) == Array("caff".utf8) { return "caf" }
        if Array(bytes[0..<4]) == Array("fLaC".utf8) { return "flac" }
        if Array(bytes[0..<3]) == Array("ID3".utf8) { return "mp3" }
        // ADTS AAC has no MPEG layer bits. Do not mistake it for MP3.
        if bytes[0] == 0xff, bytes[1] & 0xf6 == 0xf0 { return "aac" }
        if bytes[0] == 0xff, bytes[1] & 0xe0 == 0xe0,
           (bytes[1] >> 3) & 3 != 1, (bytes[1] >> 1) & 3 != 0,
           bytes[2] >> 4 != 0, bytes[2] >> 4 != 15, (bytes[2] >> 2) & 3 != 3 { return "mp3" }
        return nil
    }

    static func withReadableURL<T>(_ source: URL, in directory: URL,
                                   maximumBytes: Int = 512 * 1_024 * 1_024,
                                   read: (URL) throws -> T) throws -> T {
        try Task.checkCancellation()
        guard source.isFileURL, maximumBytes > 0 else { throw CocoaError(.fileReadUnsupportedScheme) }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let header = try input.read(upToCount: 64) ?? Data()
        guard let suffix = preferredExtension(header: header), source.pathExtension.lowercased() != suffix else {
            return try read(source)
        }
        let values = try source.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values.fileSize, size > 0, size <= maximumBytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent("ace-container-" + UUID().uuidString + "." + suffix)
        guard manager.createFile(atPath: temporary.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? manager.removeItem(at: temporary) }
        #if os(iOS)
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: temporary.path)
        #endif
        let output = try FileHandle(forWritingTo: temporary)
        defer { try? output.close() }
        try input.seek(toOffset: 0)
        var written = 0
        while written < size {
            try Task.checkCancellation()
            guard let block = try input.read(upToCount: min(1_024 * 1_024, size - written)), !block.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try output.write(contentsOf: block)
            written += block.count
        }
        guard try input.seekToEnd() == UInt64(size) else { throw CocoaError(.fileReadCorruptFile) }
        try output.close()
        try Task.checkCancellation()
        return try read(temporary)
    }
}
