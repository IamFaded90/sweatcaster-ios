import Foundation
import CryptoKit

// Delte byggesten til Muse-funktionerne (konverteret fra Muses eget system).
// Alt her er additivt: ingen eksisterende modeller eller visninger ændres.

// MARK: - Fn 16: Fælles status- og sikkerhedsvokabular

/// Sikkerhedsniveauer, der bruges på tværs af appen, så brugeren altid kan
/// skelne mellem noget, der er målt, og noget, der kun er en formodning.
enum ClaudeCertainty: String, Codable, CaseIterable, Sendable {
    case verified   // Kontrolleret mod en kilde/kvittering
    case tested     // Afprøvet i praksis på denne enhed
    case read       // Kun læst i kode/data, ikke afprøvet
    case assumed    // Formodet — ikke kontrolleret

    var title: String {
        switch self {
        case .verified: return "Kontrolleret"
        case .tested: return "Afprøvet"
        case .read: return "Kun læst"
        case .assumed: return "Formodet"
        }
    }

    var explanation: String {
        switch self {
        case .verified: return "Resultatet er tjekket mod en kvittering eller kilde."
        case .tested: return "Funktionen er afprøvet i praksis."
        case .read: return "Kun gennemlæst — endnu ikke afprøvet i praksis."
        case .assumed: return "Ikke kontrolleret endnu. Behandl det som et gæt."
        }
    }
}

/// Arbejdsstatus med faste danske ord, samme betydning overalt i appen.
enum ClaudeWorkStatus: String, Codable, CaseIterable, Sendable {
    case working, waiting, blocked, doneUnverified, doneVerified

    var title: String {
        switch self {
        case .working: return "Arbejder"
        case .waiting: return "Venter"
        case .blocked: return "Blokeret"
        case .doneUnverified: return "Udført — afventer kontrol"
        case .doneVerified: return "Kontrolleret ✓"
        }
    }

    var symbol: String {
        switch self {
        case .working: return "hammer"
        case .waiting: return "hourglass"
        case .blocked: return "octagon"
        case .doneUnverified: return "checkmark.circle"
        case .doneVerified: return "checkmark.seal.fill"
        }
    }
}

// MARK: - JSON-filopbevaring (samme mønster som AgentMemory.Store)

/// Lille generisk JSON-butik i Application Support/FadedAI med atomisk
/// skrivning og komplet filbeskyttelse, som resten af appen allerede bruger.
struct ClaudeFileStore<Value: Codable> {
    let fileName: String

    private var url: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FadedAI/ClaudeFunctions", isDirectory: true)
        return root.appendingPathComponent(fileName)
    }

    func read() throws -> Value? {
        do { return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url)) }
        catch let failure as CocoaError where failure.code == .fileReadNoSuchFile { return nil }
    }

    var unreadable: Bool {
        do { _ = try read(); return false } catch { return true }
    }

    func load(default fallback: Value) -> Value {
        (try? read()) ?? fallback
    }

    /// Returnerer sand, kun hvis værdien faktisk blev skrevet til disken.
    /// Kalderen må aldrig vise en succesbesked på et falsk grundlag.
    @discardableResult
    func save(_ value: Value) -> Bool {
        guard !unreadable, let data = try? JSONEncoder().encode(value) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return true
        } catch {
            return false
        }
    }
}

/// Stabil indholdshash (SHA-256, hex) til dublet-tjek.
enum ClaudeHash {
    static func of(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Fn 22: Leveringslog — dublet- og friskhedstjek før levering

/// Logger alt proaktivt indhold, før det vises, så det samme aldrig leveres
/// to gange, og gammelt indhold ikke præsenteres som nyt.
struct ClaudeDeliveryLog: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        var id: String { contentHash }
        let contentHash: String
        let kind: String
        let deliveredAt: Date
    }

    private(set) var entries: [Entry] = []
    static let maxAge: TimeInterval = 7 * 24 * 3600

    /// Sand, hvis indholdet må leveres: ikke set før og ikke for gammelt.
    func shouldDeliver(content: String, kind: String, createdAt: Date, now: Date = .now) -> Bool {
        guard now.timeIntervalSince(createdAt) <= Self.maxAge else { return false }
        return !entries.contains { $0.contentHash == ClaudeHash.of(kind + "|" + content) }
    }

    mutating func record(content: String, kind: String, now: Date = .now) {
        let hash = ClaudeHash.of(kind + "|" + content)
        guard !entries.contains(where: { $0.contentHash == hash }) else { return }
        entries.append(Entry(contentHash: hash, kind: kind, deliveredAt: now))
        if entries.count > 500 { entries.removeFirst(entries.count - 500) }
    }

    /// Fjerner poster ældre end maxAge. Returnerer antal fjernede.
    @discardableResult mutating func prune(now: Date = .now) -> Int {
        let before = entries.count
        entries.removeAll { now.timeIntervalSince($0.deliveredAt) > Self.maxAge }
        return before - entries.count
    }
}

enum ClaudeDeliveryStore {
    private static let store = ClaudeFileStore<ClaudeDeliveryLog>(fileName: "delivery-log.json")
    static func load() -> ClaudeDeliveryLog {
        var log = store.load(default: ClaudeDeliveryLog())
        // Slutgennemgang punkt 5 (P5-7): 7-dages-reglen håndhæves ved
        // indlæsning, ikke kun når vedligeholdelsen køres manuelt.
        // Den oprensede stand gemmes ved næste skrivning.
        log.prune()
        return log
    }
    @discardableResult static func save(_ log: ClaudeDeliveryLog) -> Bool { store.save(log) }
}

// MARK: - Kladder til hubbens formularer

/// Brugerens egne, uafsendte indtastninger i Muse-funktionernes formularer.
/// De gemmes på enheden, så hverken Tilbage, et lukket ark eller en genstart
/// æder en kladde. Kladderne er brugerens formularinput på brugerniveau —
/// de indeholder ingen bot-data, ingen historik og ingen delingsforslag og
/// følger derfor ikke nogen bot. En afgivet formular rydder sin egen kladde.
struct ClaudeDraftBook: Codable, Equatable {
    private(set) var drafts: [String: String] = [:]

    func value(for key: String) -> String { drafts[key] ?? "" }

    mutating func set(_ value: String, for key: String) {
        if value.isEmpty { drafts.removeValue(forKey: key) } else { drafts[key] = value }
    }

    mutating func remove(for key: String) { drafts.removeValue(forKey: key) }
}

enum ClaudeDraftStore {
    private static let store = ClaudeFileStore<ClaudeDraftBook>(fileName: "drafts.json")

    static func value(for key: String) -> String { load().value(for: key) }

    static func set(_ value: String, for key: String) {
        var book = load()
        book.set(value, for: key)
        store.save(book)
    }

    static func remove(for key: String) {
        var book = load()
        book.remove(for: key)
        store.save(book)
    }

    private static func load() -> ClaudeDraftBook { store.load(default: ClaudeDraftBook()) }
}
