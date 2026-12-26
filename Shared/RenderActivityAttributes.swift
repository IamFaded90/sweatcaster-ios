import ActivityKit
import AppIntents
import Foundation

struct MusicIslandAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let title: String
        let artist: String
        let playing: Bool
        let portrait: Data?
    }
}

struct RenderActivityAttributes: ActivityAttributes {
    enum Kind: String, Codable, Hashable { case video, code }

    enum Surface: String, Codable, Hashable {
        case cast, assistant, song, image, localVideo, download

        var label: String {
            switch self {
            case .cast: "Chromecast"
            case .assistant: "Opgaver"
            case .song: "Sangstudie"
            case .image: "Billeder"
            case .localVideo: "Video på iPhone"
            case .download: "Modelhentning"
            }
        }
        var symbol: String {
            switch self {
            case .cast: "tv"
            case .assistant: "checklist"
            case .song: "waveform"
            case .image: "photo"
            case .localVideo: "film"
            case .download: "arrow.down.circle"
            }
        }
        var destination: String {
            switch self {
            case .cast: "cast"
            case .assistant: "assistant-work"
            case .song: "song"
            case .image: "image"
            case .localVideo: "local-video"
            case .download: "download"
            }
        }
    }

    struct ContentState: Codable, Hashable {
        let progress: Double
        let phase: String
        var progressIsKnown: Bool? = nil
        var isRunning: Bool? = nil
        var lastUpdatedAt: Date? = nil
        var surface: Surface? = nil
        // The shared activity may switch songs without being recreated.
        var songJobID: UUID? = nil
        var approvalsPending: Int? = nil
        var castToken: String? = nil
        var playing: Bool? = nil
        var detail: String? = nil
        var filmTitle: String? = nil
        // Kun et lille stillbillede fra appens egne ressourcer.
        var portraitJPEG: Data? = nil
    }

    let jobKey: String
    var kind: Kind? = nil
    var pairingKey: String? = nil
}
enum FadedCameraTarget: String, AppEnum {
    case studio

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Kamera")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .studio: "FadedAI Kamera"
    ]
}

struct OpenFadedAICamera: OpenIntent {
    static let title: LocalizedStringResource = "Åbn FadedAI Kamera"
    static let openAppWhenRun = true
    static let destination = "capture-video"
    static let shortcutKey = "spaces.shortcut"

    @Parameter(title: "Kamera")
    var target: FadedCameraTarget

    init() { target = .studio }

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Self.destination, forKey: Self.shortcutKey)
        return .result()
    }
}

enum FadedAssistantDraftTarget: String, AppEnum {
    case assistant

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "FadedAI-opgave")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.assistant: "Ny opgavekladde"]
}

struct OpenFadedAIAssistantDraft: OpenIntent {
    static let title: LocalizedStringResource = "Giv FadedAI en opgave"
    static let openAppWhenRun = true
    static let destination = "assistant-draft"

    @Parameter(title: "Åbn") var target: FadedAssistantDraftTarget

    init() { target = .assistant }

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Self.destination, forKey: OpenFadedAICamera.shortcutKey)
        return .result()
    }
}

/// The main app installs the receiver handler. A stale widget never toggles the new film.
struct FadedCastControl: LiveActivityIntent {
    static let title: LocalizedStringResource = "Styr film på TV"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @MainActor static var handle: (@MainActor (String, Bool) async -> Bool)?

    @Parameter(title: "Afspilning") var token: String
    @Parameter(title: "Afspil") var play: Bool

    init() {}
    init(token: String, play: Bool) { self.token = token; self.play = play }

    struct NotConnected: LocalizedError {
        var errorDescription: String? { "Åbn Film → TV i FadedAI for at få ny status fra Chromecast." }
    }

    @MainActor func perform() async throws -> some IntentResult {
        guard let handle = Self.handle, await handle(token, play) else { throw NotConnected() }
        return .result()
    }
}
