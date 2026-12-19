import AppIntents
import SwiftUI

@MainActor final class LabShortcutInbox: ObservableObject {
    struct Draft: Identifiable {
        let id = UUID()
        let text: String
    }

    static let shared = LabShortcutInbox()
    @Published var drafts: [Draft] = []
}

struct LabOpenDraft: AppIntent {
    static var title: LocalizedStringResource = "Åbn kladde i FadedAI Test"
    static var description = IntentDescription("Åbn chatten med valgfri tekst. Brug genvejsinput som tekst for at dele fra andre apps.")
    static var openAppWhenRun = true
    @Parameter(title: "Tekst") var text: String?

    @MainActor func perform() async throws -> some IntentResult {
        LabShortcutInbox.shared.drafts.append(.init(text: text ?? ""))
        return .result()
    }
}

struct LabChatShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LabOpenDraft(), phrases: ["Åbn chatten i \(.applicationName)"],
                    shortTitle: "Åbn chat", systemImageName: "bubble.left")
    }
}
