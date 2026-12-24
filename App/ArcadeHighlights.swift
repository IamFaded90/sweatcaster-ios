import ReplayKit
import SwiftUI

/// The recorder belongs to one game session. No microphone or background recording.
@MainActor final class ArcadeHighlights {
    enum State { case off, starting, buffering, saving, stopping }
    private(set) var state: State = .off { didSet { changed?() } }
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
