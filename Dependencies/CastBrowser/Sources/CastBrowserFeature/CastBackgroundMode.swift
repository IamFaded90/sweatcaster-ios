import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Adapted from Kilde/BackgroundMode.swift. One short task for a receiver checkpoint.
/// It never renews itself, keeps a proxy running or requests location.
@MainActor
final class CastBackgroundMode {
    typealias End = @MainActor () -> Void
    typealias Begin = @MainActor (@escaping @MainActor () -> Void) -> End?

    private let begin: Begin
    private var end: End?
    private var request: Task<Void, Never>?
    private var current: UUID?

    init(begin: @escaping Begin) { self.begin = begin }

    #if canImport(UIKit)
    convenience init() {
        self.init { expire in
            let app = UIApplication.shared
            let taskID = app.beginBackgroundTask(withName: "FadedAI.Cast.Checkpoint") { expire() }
            guard taskID != .invalid else { return nil }
            return { app.endBackgroundTask(taskID) }
        }
    }
    #endif

    func start(_ operation: @escaping @MainActor () async -> Void) {
        guard current == nil else { return }
        let id = UUID()
        current = id
        guard let finish = begin({ [weak self] in self?.endTemporaryTask(id) }) else {
            if current == id { current = nil }
            return
        }
        guard current == id else { finish(); return }
        end = finish
        request = Task { @MainActor in
            defer { self.endTemporaryTask(id) }
            guard !Task.isCancelled else { return }
            await operation()
        }
    }

    private func endTemporaryTask(_ id: UUID) {
        guard current == id else { return }
        current = nil
        request?.cancel()
        request = nil
        let finish = end
        end = nil
        finish?()
    }

    func stop() {
        if let current { endTemporaryTask(current) }
    }
}
