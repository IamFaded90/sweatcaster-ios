import Foundation

/// Bounded, local sprite exports. Reject a malformed atlas before allocating its bitmap.
struct VillageAnimationManifest: Decodable {
    struct Clip: Decodable {
        let file: String
        let frames: Int
        let fps: Double
        let columns: Int
        let loop: Bool
        var framesPerPage: Int? = nil
        var pages: [String]? = nil

        var pageFrameCount: Int { framesPerPage ?? frames }
        func pageName(for index: Int) -> String {
            guard let pages, !pages.isEmpty, let framesPerPage, framesPerPage > 0 else { return file }
            return pages[min(pages.count - 1, max(0, index / framesPerPage))]
        }
        func localFrame(_ index: Int) -> Int { index % max(1, pageFrameCount) }

        func frame(at elapsed: Double) -> Int {
            guard elapsed.isFinite, elapsed > 0, frames > 0, fps.isFinite, fps > 0 else { return 0 }
            let duration = Double(frames) / fps
            if !loop && elapsed >= duration { return frames - 1 }
            let t = loop ? elapsed.truncatingRemainder(dividingBy: duration) : elapsed
            return min(frames - 1, max(0, Int((t * fps).rounded(.down))))
        }
    }

    let version: Int
    let character: String
    let frameWidth: Int
    let frameHeight: Int
    let directions: [Int]
    let clips: [String: Clip]

    func isValid(for requestedCharacter: String) -> Bool {
        guard version == 1, character == requestedCharacter,
              (256...1024).contains(frameWidth), (256...1024).contains(frameHeight),
              directions == [0], clips["idle"] != nil, (1...8).contains(clips.count) else { return false }
        let names: Set<String> = ["idle", "listening", "thinking", "speaking", "greeting"]
        return clips.allSatisfy { name, clip in
            guard names.contains(name), clip.file == "\(character)-\(name).png",
                  !character.isEmpty, character.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "-") }),
                  (1...64).contains(clip.frames), (1...clip.frames).contains(clip.columns),
                  clip.fps.isFinite, (1...30).contains(clip.fps) else { return false }
            if let pages = clip.pages, let pageSize = clip.framesPerPage {
                guard (1...clip.frames).contains(pageSize), clip.columns <= pageSize,
                      clip.frames % pageSize == 0, pages.count == clip.frames / pageSize,
                      pages.enumerated().allSatisfy({ index, file in
                          file == (index == 0 ? clip.file : "\(character)-\(name)-\(index).png")
                      }) else { return false }
            } else if clip.pages != nil || clip.framesPerPage != nil { return false }
            let rows = (clip.pageFrameCount + clip.columns - 1) / clip.columns
            return clip.columns * frameWidth <= 16_384 && rows * frameHeight <= 16_384
                && clip.columns * rows * frameWidth * frameHeight * 4 <= 40 * 1024 * 1024
        }
    }

    func clipName(for state: VillagePresence, elapsed: Double, greet: Bool) -> String {
        if greet, state == .idle, let greeting = clips["greeting"],
           elapsed.isFinite, elapsed >= 0, elapsed < Double(greeting.frames) / greeting.fps {
            return "greeting"
        }
        switch state {
        case .listening: return clips["listening"] == nil ? "idle" : "listening"
        case .thinking: return clips["thinking"] == nil ? "idle" : "thinking"
        case .speaking: return clips["speaking"] == nil ? "idle" : "speaking"
        case .idle, .resting: return "idle"
        }
    }
}
