import Foundation
import SwiftUI

// Fn 7: Evne-register med friskhed.
//
// AssistantCapabilities/AssistantCapabilityProbe måler et øjebliksbillede.
// Dette lag gør det til et register med historik: Hvornår lykkedes en evne
// sidst i virkeligheden, og hvornår fejlede den sidst? En evne må kun
// tilbydes som klar, hvis dens sidste verificerede succes er frisk.

// MARK: - Register

struct ClaudeCapabilityRecord: Codable, Equatable, Identifiable {
    var id: String { capabilityID }
    let capabilityID: String
    var name: String
    var location: String
    var lastVerifiedSuccess: Date?
    var lastFailure: Date?
    var lastFailureNote: String?
    var successCount = 0
    var failureCount = 0
}

/// En evnes synlige tilstand. Kun `.ready` må vises som klar — og den
/// kræver en registreret, vellykket kontrol, der stadig er frisk, og
/// ingen fejl efter den. En evne starter altid som `.unchecked`.
enum ClaudeCapabilityStatus: Equatable {
    case ready            // Vellykket kontrol, stadig frisk, ingen senere fejl
    case unchecked        // Aldrig kontrolleret
    case failedLastCheck  // Seneste kontrol fejlede
    case stale            // Sidste succes er ældre end friskhedsvinduet

    var title: String {
        switch self {
        case .ready: return "Klar — kontrolleret og lykkedes"
        case .unchecked: return "Ikke kontrolleret endnu"
        case .failedLastCheck: return "Fejl ved sidste kontrol"
        case .stale: return "Forældet — sidste succes er for gammel"
        }
    }
}

struct ClaudeCapabilityBook: Codable, Equatable {
    private(set) var records: [ClaudeCapabilityRecord] = []

    /// En succes er frisk i 7 dage. Fejl efter sidste succes gør evnen
    /// uverificeret, uanset alder.
    static let freshnessWindow: TimeInterval = 7 * 24 * 3600

    func record(for id: String) -> ClaudeCapabilityRecord? {
        records.first { $0.capabilityID == id }
    }

    func isFresh(_ record: ClaudeCapabilityRecord, now: Date = .now) -> Bool {
        status(of: record, now: now) == .ready
    }

    /// Evnens tilstand lige nu. Rækkefølgen er bevidst: En fejl, der er
    /// nyere end sidste succes (eller findes uden nogen succes), vejer
    /// tungest; derefter "aldrig kontrolleret"; derefter forældet succes.
    func status(of record: ClaudeCapabilityRecord, now: Date = .now) -> ClaudeCapabilityStatus {
        if let failure = record.lastFailure,
           record.lastVerifiedSuccess == nil || failure >= record.lastVerifiedSuccess! {
            return .failedLastCheck
        }
        guard let success = record.lastVerifiedSuccess else { return .unchecked }
        if success > now || now.timeIntervalSince(success) > Self.freshnessWindow { return .stale }
        return .ready
    }

    func status(for id: String, now: Date = .now) -> ClaudeCapabilityStatus? {
        record(for: id).map { status(of: $0, now: now) }
    }

    /// Må evnen tilbydes som klar lige nu? Kun ved `.ready`.
    func mayOffer(id: String, now: Date = .now) -> Bool {
        status(for: id, now: now) == .ready
    }

    mutating func noteSuccess(id: String, name: String, location: String, at date: Date = .now) {
        var record = self.record(for: id) ?? ClaudeCapabilityRecord(capabilityID: id, name: name, location: location)
        record.name = name; record.location = location
        guard record.lastVerifiedSuccess.map({ $0 < date }) ?? true else { return }
        record.lastVerifiedSuccess = date
        record.successCount += 1
        upsert(record)
    }

    mutating func noteFailure(id: String, name: String, location: String, note: String, at date: Date = .now) {
        var record = self.record(for: id) ?? ClaudeCapabilityRecord(capabilityID: id, name: name, location: location)
        record.name = name; record.location = location
        guard record.lastFailure.map({ $0 < date }) ?? true else { return }
        record.lastFailure = date
        record.lastFailureNote = note
        record.failureCount += 1
        upsert(record)
    }

    /// Fodrer registeret med et målt øjebliksbillede fra den eksisterende
    /// probe: "ready" tæller som verificeret succes, "missing" som fejl.
    /// "busy"/"unknown"/"lowMemory" ændrer ikke historikken — ukendt er
    /// ikke det samme som i stykker.
    mutating func absorb(_ snapshot: AssistantCapabilities) {
        for item in snapshot.items {
            switch item.state {
            case .ready:
                noteSuccess(id: item.id, name: item.name, location: item.location, at: snapshot.measuredAt)
            case .missing:
                noteFailure(id: item.id, name: item.name, location: item.location, note: item.detail, at: snapshot.measuredAt)
            case .busy, .unknown, .lowMemory:
                break
            }
        }
    }

    private mutating func upsert(_ record: ClaudeCapabilityRecord) {
        if let index = records.firstIndex(where: { $0.capabilityID == record.capabilityID }) {
            records[index] = record
        } else {
            records.append(record)
        }
    }
}

enum ClaudeCapabilityStore {
    private static let store = ClaudeFileStore<ClaudeCapabilityBook>(fileName: "capability-registry.json")
    static func load() -> ClaudeCapabilityBook { store.load(default: ClaudeCapabilityBook()) }
    @discardableResult static func save(_ book: ClaudeCapabilityBook) -> Bool { store.save(book) }
}

// MARK: - Visning

struct ClaudeCapabilityRegistryView: View {
    @State private var book = ClaudeCapabilityStore.load()

    var body: some View {
        List {
            Section("Sådan virker det") {
                Text("Registeret husker, hvornår hver evne sidst lykkedes i virkeligheden. Er sidste succes ældre end 7 dage — eller er der fejlet siden — må botten ikke tilbyde evnen som klar, men skal sige, at den skal testes først.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Hver evne har én af fire tilstande: Klar (en kontrol er lykkedes og er stadig frisk), Ikke kontrolleret endnu, Fejl ved sidste kontrol eller Forældet. Ingen evne starter som klar.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Et nyt evnetjek kan ikke startes herfra: Tjekket skal bruge den aktive chats PC-forbindelse og samtalens værktøjer, som denne side ikke har. En telefon-kun-kørsel herfra ville fejlagtigt melde PC'en som ”manglende” i registeret, så knappen findes bevidst ikke. Kør tjekket fra en chat i stedet — resultaterne lander her af sig selv.")
                    .font(.callout).foregroundStyle(.secondary)
            }.museRowSurface()
            Section("Evner") {
                if book.records.isEmpty {
                    Text("Ingen evner registreret endnu. Registeret fyldes, når evnetjekket køres fra en chat, og når handlinger lykkes eller fejler. En evne vises først som klar, når en kontrol faktisk er lykkedes.")
                        .foregroundStyle(.secondary)
                }
                ForEach(book.records.sorted { $0.name < $1.name }) { record in
                    let status = book.status(of: record)
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: symbol(for: status))
                            .foregroundStyle(color(for: status))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.name).font(.headline)
                            Text(record.location)
                                .font(.caption).foregroundStyle(.secondary)
                            Text(status.title)
                                .font(.caption).bold()
                                .foregroundStyle(color(for: status))
                            if let success = record.lastVerifiedSuccess {
                                Text("Sidst lykkedes: \(success.formatted(date: .abbreviated, time: .shortened)) (\(record.successCount) gange)")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Aldrig verificeret i brug.").font(.caption).foregroundStyle(.secondary)
                            }
                            if let failure = record.lastFailure {
                                Text("Sidst fejlet: \(failure.formatted(date: .abbreviated, time: .shortened))\(record.lastFailureNote.map { " — \($0)" } ?? "")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(record.name). Tilstand: \(status.title).")
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Evne-register")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { book = ClaudeCapabilityStore.load() }
    }

    private func symbol(for status: ClaudeCapabilityStatus) -> String {
        switch status {
        case .ready: return "checkmark.circle.fill"
        case .unchecked: return "questionmark.circle"
        case .failedLastCheck: return "xmark.octagon.fill"
        case .stale: return "clock.badge.exclamationmark"
        }
    }

    private func color(for status: ClaudeCapabilityStatus) -> Color {
        switch status {
        case .ready: return .green
        case .unchecked: return .gray
        case .failedLastCheck: return .red
        case .stale: return .orange
        }
    }
}
