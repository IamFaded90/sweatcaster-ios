import Foundation

// Small FadedAI import boundary, based on the separate pending/copying/complete
// stages of Provenance's FileCopyProgressTracker. No emulator or PV code.
public enum AgentMediaImportCheck {
    public enum Phase: Sendable { case validating, copying }

    /// Check the local destination before adding it to the library. Unknown
    /// source lengths are permitted for providers, never empty/symlink outputs.
    public static func acceptsCopy(at destination: URL, expectedBytes: Int?) -> Bool {
        guard destination.isFileURL,
              let info = try? FileManager.default.attributesOfItem(atPath: destination.path),
              info[.type] as? FileAttributeType == .typeRegular,
              let size = (info[.size] as? NSNumber)?.int64Value, size > 0 else { return false }
        return expectedBytes.map { $0 > 0 && Int64($0) == size } ?? true
    }
}
