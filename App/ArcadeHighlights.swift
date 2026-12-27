import ReplayKit
import SwiftUI

/// The recorder belongs to one game session. No microphone or background recording.
@MainActor final class ArcadeHighlights {
    enum State { case off, starting, buffering, saving, stopping }
    private(set) var state: State = .off {
        didSet {
            if state != .buffering { lastSample = nil; suggestedUntil = 0; recentSceneChange = false }
            changed?()
        }
    }
    private var lastSample: [UInt8]?
    private var suggestedUntil: TimeInterval = 0
    private(set) var recentSceneChange = false

    // Only while ReplayKit is explicitly enabled. Discard frames immediately and
    // suggest saving the active buffer, never start or export a recording silently.
    func inspectFrame(_ image: UIImage?) {
        guard state == .buffering, !stopRequested, let source = image?.cgImage else { return }
        var sample = [UInt8](repeating: 0, count: 16 * 12)
        let valid = sample.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: 16, height: 12, bitsPerComponent: 8,
                                          bytesPerRow: 16, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(source, in: CGRect(x: 0, y: 0, width: 16, height: 12))
            return true
        }
        guard valid else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let previous = lastSample {
            let delta = zip(previous, sample).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            if delta > sample.count * 55 { suggestedUntil = now + 8 }
        }
        lastSample = sample
        if recentSceneChange != (now < suggestedUntil) {
            recentSceneChange = now < suggestedUntil
            changed?()
        }
    }
    var changed: (() -> Void)?
    private let recorder = RPScreenRecorder.shared()
    private var stopRequested = false
    private var work: Task<Void, Never>?

    func start(report: @escaping (String) -> Void) {
        guard state == .off else { return }
        guard recorder.isAvailable, !recorder.isRecording else {
            report("Stop en eventuel anden skærmoptagelse, og prøv igen."); return
        }
        stopRequested = false; state = .starting
        recorder.isMicrophoneEnabled = false
        recorder.startClipBuffering { [self] error in
            Task { @MainActor in
                if let error {
                    state = .off
                    if !stopRequested { report(error.localizedDescription) }
                } else {
                    state = .buffering
                    if stopRequested { stop() }
                }
            }
        }
    }

    func save(title: String, completion: @escaping (Result<GamingClip, Error>) -> Void) {
        guard state == .buffering, !stopRequested else { return }
        state = .saving
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("highlight-\(UUID().uuidString).mp4")
        work = Task {
            defer {
                try? FileManager.default.removeItem(at: url)
                work = nil
                state = .buffering
                if stopRequested { stop() }
            }
            do {
                try await recorder.exportClip(to: url, duration: 15)
                try Task.checkCancellation()
                let clips = try await GamingClipStorage.shared.importClip(url, title: title + " · Highlight")
                await GamingClipLibrary.shared.refresh()
                guard let clip = clips.first else { throw GamingClipError.invalidVideo }
                if !stopRequested { completion(.success(clip)) }
            } catch {
                if !stopRequested { completion(.failure(error)) }
            }
        }
    }

    func stop() {
        stopRequested = true
        guard state == .buffering else { return }
        state = .stopping
        recorder.stopClipBuffering { [self] _ in
            Task { @MainActor in state = .off }
        }
    }
}

/// Keep the game paused while an exported highlight is edited.
struct ArcadePlaySession: View {
    let game: ArcadeGame
    let onClose: () -> Void
    @State private var editing: GamingClip?
    @State private var resume: (() -> Void)?
    var body: some View {
        ArcadePlayer(game: game, onClose: onClose) { clip, resumeGame in
            resume = resumeGame; editing = clip
        }
        .ignoresSafeArea(edges: .bottom)
        .safeAreaInset(edge: .top, spacing: 0) {
            if editing == nil {
                FadedStatusBubble(status: "Arkade", tone: .arcade)
                    .frame(maxWidth: .infinity).padding(.vertical, 2)
                    .allowsHitTesting(false)
            }
        }
        .fullScreenCover(item: $editing, onDismiss: {
            resume?(); resume = nil
        }) { clip in GamingClipEditor(clip: clip) }
    }
}
