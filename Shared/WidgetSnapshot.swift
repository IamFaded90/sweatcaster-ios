import AppIntents
import Foundation

/// Lille status-snapshot, som hovedappen skriver, og hjemmeskærms-widgetten
/// læser, via App Group `group.dk.sweatcaster.ios.share` — samme gruppe som
/// appen og ShareExtension allerede bruger. Kun små statusdata: sang,
/// PC-status, antal ventende godkendelser og den øverste godkendelses
/// overskrift. Ingen opgavetekster, værktøjsinput eller modelnavne.
struct WidgetSnapshot: Codable, Equatable {
    var songTitle: String? = nil
    var songArtist: String? = nil
    /// Track-id, som den delte cover-fil hører til. Widgetten viser kun
    /// filen, når id'et passer til snapshotet, så et gammelt cover aldrig
    /// vises til en ny sang.
    var artworkID: String? = nil
    var progress: Double = 0
    var progressKnown: Bool = false
    var isPlaying: Bool = false
    var pcOnline: Bool = false
    var pcLastSeen: Date? = nil
    var awaitingCount: Int = 0
    var topAwaitingTitle: String? = nil
    var topAwaitingSource: String? = nil
    var topAwaitingAt: Date? = nil
    var latestActivityText: String? = nil
    var latestActivityAt: Date? = nil
    var latestActivitySongID: String? = nil
    var updatedAt: Date = .distantPast

    static let empty = WidgetSnapshot()
}

/// En musikkommando fra widgetten til appen. Kommandoer udføres kun, mens
/// de er friske — en kommando, der først ses ved næste app-åbning, må
/// aldrig fyre forsinket af.
struct WidgetMusicCommand: Codable, Equatable {
    enum Kind: String, Codable { case toggle, next, previous }
    var kind: Kind
    var issuedAt: Date
    var isFresh: Bool {
        (0...15).contains(Date.now.timeIntervalSince(issuedAt))
    }
}

enum WidgetSnapshotStore {
    static let groupID = "group.dk.sweatcaster.ios.share"
    static let snapshotKey = "fadedai.widget.snapshot.v1"
    static let commandKey = "fadedai.widget.command.v1"
    static let commandNotification = "dk.sweatcaster.ios.widget.music-command"

    static var defaults: UserDefaults? { UserDefaults(suiteName: groupID) }

    static func read() -> WidgetSnapshot {
        guard let data = defaults?.data(forKey: snapshotKey),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
        else { return .empty }
        return snapshot
    }

    static func write(_ snapshot: WidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults?.set(data, forKey: snapshotKey)
    }

    static func update(_ change: (inout WidgetSnapshot) -> Void) {
        var snapshot = read()
        change(&snapshot)
        snapshot.updatedAt = .now
        write(snapshot)
    }

    // MARK: - Delt cover (fil i gruppens container ved siden af snapshotet)

    static var artworkURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("fadedai-widget-artwork.jpg")
    }

    static func writeArtwork(_ data: Data?) {
        guard let url = artworkURL else { return }
        if let data {
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func artworkData() -> Data? {
        guard let url = artworkURL else { return nil }
        return try? Data(contentsOf: url)
    }

    // MARK: - Musikkommandoer

    static func postCommand(_ kind: WidgetMusicCommand.Kind) {
        let command = WidgetMusicCommand(kind: kind, issuedAt: .now)
        if let data = try? JSONEncoder().encode(command) {
            defaults?.set(data, forKey: commandKey)
        }
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(commandNotification as CFString), nil, nil, true)
    }

    static func takeCommand() -> WidgetMusicCommand? {
        guard let data = defaults?.data(forKey: commandKey) else { return nil }
        defaults?.removeObject(forKey: commandKey)
        return try? JSONDecoder().decode(WidgetMusicCommand.self, from: data)
    }
}

/// Play/pause og næste/forrige fra hjemmeskærms-widgetten.
/// Samme mønster som FadedCastControl: hovedappen installerer en handler,
/// der kalder MusicPlayer direkte, når intentet udføres i appens proces.
/// Udføres det i widget-udvidelsen, lægges i stedet en tidsstemplet kommando
/// i den delte gruppe; appen udfører den via Darwin-notifikationen, mens
/// den lever — under afspilning gør den det pga. audio-baggrundstilstanden.
/// Der findes ingen ny afspilningslogik her: begge veje ender i
/// MusicPlayer.toggle()/next()/previous().
struct FadedMusicControl: AppIntent {
    enum Command: String, AppEnum {
        case toggle, next, previous

        static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Musikhandling")
        static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
            .toggle: "Afspil eller pause",
            .next: "Næste sang",
            .previous: "Forrige sang"
        ]

        var storeKind: WidgetMusicCommand.Kind {
            switch self {
            case .toggle: return .toggle
            case .next: return .next
            case .previous: return .previous
            }
        }
    }

    static let title: LocalizedStringResource = "Styr musik i FadedAI"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Handling") var command: Command

    /// The main app installs the receiver handler, exactly like FadedCastControl.
    @MainActor static var handle: (@MainActor (Command) async -> Bool)?

    init() {}
    init(_ command: Command) { self.command = command }

    @MainActor func perform() async throws -> some IntentResult {
        if let handle = Self.handle, await handle(command) { return .result() }
        WidgetSnapshotStore.postCommand(command.storeKind)
        return .result()
    }
}

/// Hurtig start fra widgetten: åbner appen på destinationen via det
/// eksisterende spacesShortcut-mønster (samme nøgle som OpenFadedAICamera).
struct OpenFadedAISongStudio: OpenIntent {
    static let title: LocalizedStringResource = "Lav en ny sang i FadedAI"
    static let openAppWhenRun = true
    static let destination = "song-studio"

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Self.destination, forKey: OpenFadedAICamera.shortcutKey)
        return .result()
    }
}

struct OpenFadedAIChatHome: OpenIntent {
    static let title: LocalizedStringResource = "Spørg Young YN i FadedAI"
    static let openAppWhenRun = true
    static let destination = "chat"

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Self.destination, forKey: OpenFadedAICamera.shortcutKey)
        return .result()
    }
}

struct OpenFadedAIMorningHome: OpenIntent {
    static let title: LocalizedStringResource = "Vis morgenoverblikket i FadedAI"
    static let openAppWhenRun = true
    static let destination = "morning-overview"

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(Self.destination, forKey: OpenFadedAICamera.shortcutKey)
        return .result()
    }
}
