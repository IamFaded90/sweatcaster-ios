import Foundation

/// Q3_K_M keeps the 8B option smaller on iPhone. It does not replace Dolphin 3B.
enum Dolphin8B {
    static let name = "Dolphin 3.0 · Llama 3.1 8B"
    static let repository = "bartowski/Dolphin3.0-Llama3.1-8B-GGUF"
    static let revision = "a6274707ba8c5f12d4521eabbce1b318bb2f27f5"
    static let filename = "Dolphin3.0-Llama3.1-8B-Q3_K_M.gguf"
    static let bytes: Int64 = 4_018_932_064
    static let sha256 = "edafac01151989038b3a811adebfe0797d5df1903377ef7875a125123eade472"
    static let folder = UUID(uuidString: "84632392-b940-4947-9245-255ebc30282f")!
    static let phoneID = "gguf:" + folder.uuidString.lowercased()
    static let catalogID = "dolphin3-llama31-8b"
    static let pcID = "dolphin3-8b"
    static let tag = "dolphin3:8b"

    static func matches(filename: String, bytes: Int64) -> Bool {
        filename == Self.filename && bytes == Self.bytes
    }
}
