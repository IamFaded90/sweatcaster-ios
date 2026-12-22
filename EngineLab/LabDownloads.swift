import Foundation
import Observation
import UIKit

// Only the key validation required by GGUFHubKey. The complete app's PairingStore
// also links the Windows and cloud-model clients, which the lab does not need.
enum CloudModelKey {
    static func isValid(_ key: String) -> Bool {
        (4...512).contains(key.utf8.count) && key.utf8.allSatisfy { (33...126).contains($0) }
    }
}

extension Notification.Name {
    static let labModelInstalled = Notification.Name("lab.local-models.changed")
}

@MainActor final class LabDownloadLifecycle: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        SwiftletTransfer.shared.restore()
        return true
    }
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if identifier == SwiftletTransfer.identifier {
            SwiftletTransfer.shared.restore(completionHandler)
            return
        }
        guard identifier == GGUFModelDownloads.backgroundIdentifier else { completionHandler(); return }
        LabDownloads.shared.handleBackgroundEvents(completion: completionHandler)
    }
}

@MainActor enum LabDownloads {
    static let shared: GGUFModelDownloads = {
        let downloads = GGUFModelDownloads.shared
        observeChanges(downloads)
        downloads.activate()
        return downloads
    }()

    // Keep chat in sync if an install finishes while the sheet is closed.
    private static func observeChanges(_ downloads: GGUFModelDownloads) {
        withObservationTracking {
            _ = downloads.revision
        } onChange: {
            Task { @MainActor in
                observeChanges(downloads)
                NotificationCenter.default.post(name: .labModelInstalled, object: nil)
            }
        }
    }

    static let xxs = GGUFHub.File(
        repository: "unsloth/Qwen3.5-9B-GGUF", revision: "3885219b6810b007914f3a7950a8d1b469d598a5",
        name: "Qwen3.5-9B-UD-IQ3_XXS.gguf", bytes: 4_016_235_744,
        sha256: "40d0f32cd3030b04f0784139a589fb63e876cfbf8667d56311b79783c74fd149")
}
