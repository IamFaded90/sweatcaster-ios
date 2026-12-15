// Starter FadedAI, registrerer genveje og anvender appens tekststørrelse.

import AppIntents
import SwiftUI

struct OpenSweatCasterChat: AppIntent {
    static let title: LocalizedStringResource = "Åbn FadedAI-chat"
    static let openAppWhenRun = true

    @Parameter(title: "Opgave til kladden") var instruction: String?

    @MainActor func perform() async throws -> some IntentResult {
        if let instruction, !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try AssistantDraftEntry.request(instruction)
        } else {
            UserDefaults.standard.set("chat", forKey: AppStorageKeys.spacesShortcut)
        }
        return .result()
    }
}

struct OpenSweatCasterVideo: AppIntent {
    static let title: LocalizedStringResource = "Vælg klip i FadedAI"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("video", forKey: AppStorageKeys.spacesShortcut)
        return .result()
    }
}

struct OpenFadedAIPrivateChat: AppIntent {
    static let title: LocalizedStringResource = "Start privat chat"
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("private-chat", forKey: AppStorageKeys.spacesShortcut)
        return .result()
    }
}

struct OpenFadedAIImages: AppIntent {
    static let title: LocalizedStringResource = "Lav billede i FadedAI"
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("images", forKey: AppStorageKeys.spacesShortcut)
        return .result()
    }
}

struct OpenFadedAIConnection: AppIntent {
    static let title: LocalizedStringResource = "Tjek PC-forbindelsen i FadedAI"
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("connection", forKey: AppStorageKeys.spacesShortcut)
        return .result()
    }
}

struct OpenFadedAIHarperChat: AppIntent {
    static let title: LocalizedStringResource = "Tal med Harper"
    static let openAppWhenRun = true
    static let destination = "harper-chat"

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Self.destination, forKey: AppStorageKeys.spacesShortcut)
        return .result()
    }

    static func matchingProfiles(in bots: [VillageBot]) -> [VillageBot] {
        bots.filter { bot in
            bot.id != VillageBot.lumiID &&
                bot.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Harper") == .orderedSame
        }
    }
}

struct OpenFadedAIMorningOverview: AppIntent {
    static let title: LocalizedStringResource = "Vis mit morgenoverblik"
    static let openAppWhenRun = true
    static let destination = "morning-overview"

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Self.destination, forKey: AppStorageKeys.spacesShortcut)
        return .result()
    }
}

struct SweatCasterShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenSweatCasterChat(), phrases: ["Åbn chat i \(.applicationName)"],
                    shortTitle: "Åbn chat", systemImageName: "bubble.left")
        AppShortcut(intent: OpenSweatCasterVideo(), phrases: ["Vælg klip i \(.applicationName)"],
                    shortTitle: "Vælg klip", systemImageName: "film")
        AppShortcut(intent: OpenFadedAIPrivateChat(), phrases: ["Start privat chat i \(.applicationName)"],
                    shortTitle: "Privat chat", systemImageName: "lock.shield")
        AppShortcut(intent: OpenFadedAIImages(), phrases: ["Lav billede med \(.applicationName)"],
                    shortTitle: "Lav billede", systemImageName: "photo")
        AppShortcut(intent: OpenFadedAIConnection(), phrases: ["Tjek PC i \(.applicationName)"],
                    shortTitle: "Tjek PC", systemImageName: "network")
        AppShortcut(intent: OpenFadedAIHarperChat(), phrases: ["Tal med Harper i \(.applicationName)"],
                    shortTitle: "Tal med Harper", systemImageName: "bubble.left")
        AppShortcut(intent: OpenFadedAIVillage(), phrases: ["Åbn Landsbyen i \(.applicationName)"],
                    shortTitle: "Åbn Landsbyen", systemImageName: "house.fill")
        AppShortcut(intent: OpenFadedAIVideoBrief(), phrases: ["Lav videokladde i \(.applicationName)"],
                    shortTitle: "Lav videokladde", systemImageName: "film")
        AppShortcut(intent: OpenFadedAICamera(), phrases: ["Åbn kamera i \(.applicationName)"],
                    shortTitle: "Åbn kamera", systemImageName: "video")
        AppShortcut(intent: OpenFadedAIMorningOverview(), phrases: ["Vis mit morgenoverblik i \(.applicationName)"],
                    shortTitle: "Morgenoverblik", systemImageName: "sunrise")
    }
}

struct OpenFadedAIVillage: AppIntent {
    static let title: LocalizedStringResource = "Åbn Landsbyen"
    static let openAppWhenRun = true
    static let destination = "village"

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Self.destination, forKey: AppStorageKeys.spacesShortcut)
        return .result()
    }
}

struct OpenFadedAIVideoBrief: AppIntent {
    static let title: LocalizedStringResource = "Lav videokladde"
    static let openAppWhenRun = true
    static let destination = "video-brief"

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Self.destination, forKey: AppStorageKeys.spacesShortcut)
        return .result()
    }
}

struct PromptExample: Identifiable {
    let text: String
    var id: String { text }
    static let examples = [
        Self(text: "Lav et hype-klip af den nyeste fil."),
        Self(text: "Analyser denne tekst:"),
        Self(text: "Foreslå en kort titel til mit næste klip."),
        Self(text: "Lav en tjekliste til min næste optagelse."),
        Self(text: "Giv mig tre idéer til et sjovt gamingklip.")
    ]
}

// Keep the expensive Keychain lookup, pairing restoration and video-state read
// tied to the reset identity. SwiftUI can reconstruct the view on every phase
// transition, but StateObject's autoclosure runs only once for this window.
@MainActor private struct FadedWindowRoot: View {
    @MainActor private final class Session: ObservableObject {
        let model = Model()
    }
    @StateObject private var session = Session()
    var body: some View { Home(model: session.model) }
}

@main struct SweatCasterApp: App {
    @UIApplicationDelegateAdaptor(FadedAIModelDownloadDelegate.self) private var modelDownloadDelegate
    @AppStorage(AppStorageKeys.appTextScale) private var textScale = 0.0
    @AppStorage(AppStorageKeys.qolKeepAwake) private var keepScreenAwake = false
    @AppStorage(AppStorageKeys.appResetGeneration) private var resetGeneration = ""
    @Environment(\.dynamicTypeSize) private var systemTextSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var villageNotice: String?
    var body: some Scene {
        WindowGroup {
            FadedWindowRoot().id(resetGeneration).dynamicTypeSize(FadedTextSize(stored: textScale).resolve(system: systemTextSize))
                .onChange(of: keepScreenAwake, initial: true) { _, enabled in
                    ChatScreenWake.setUserPreference(enabled && scenePhase == .active)
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    ChatScreenWake.setUserPreference(keepScreenAwake && phase == .active)
                    PhoneSongStudio.changePhase(phase)
                    SongStudioSession.shared.handlePhase(phase)
                    if phase == .background {
                        MusicWorkbench.shared.background()
                        AgentWorkspaceRunner.pauseForBackground()
                    }
                    StudioImageDownloads.shared.setForeground(phase == .active)
                    if phase == .active {
                        PrivateConversationSearch.cleanAbandoned()
                        _ = try? LumiSceneLibrary.load()
                        GGUFModelDownloads.shared.activate()
                        Task { await PhoneModelDownloads.shared.resumeInterruptedVisionDownload() }
                    }
                    let village = SimulationEngine.shared
                    village.handle(phase)
                    villageNotice = village.readError
                }
                .alert("Landsbyen", isPresented: Binding(
                    get: { villageNotice != nil },
                    set: { if !$0 { villageNotice = nil; SimulationEngine.shared.readError = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(villageNotice ?? "")
                }
        }
    }
}
