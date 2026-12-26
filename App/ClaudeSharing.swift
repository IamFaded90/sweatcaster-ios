import Foundation
import SwiftUI

// Fn 13: Delingsregler pr. kontakt — SKAL håndhæves ved afsendelsen, ikke
// som note. Status (slutgennemgang punkt 6, P6-2): beslutningsfunktionen
// herunder er færdig, men ingen afsendelsesvej kalder den endnu — koblingen
// er en Codex-kontrakt, og visningsteksten siger det ærligt.
// Fn 20: Relationer som data — brugerens egne noter og fakta pr. person.
//
// AgentContactsView læser iPhone-kontakter. Dette lag tilføjer det, der
// mangler: regler for deling og brugerens egne noter, nøglet på kontaktens
// navn (kontakt-id'er fra iPhone er ikke stabile på tværs af kilder).

// MARK: - Fn 13: Delingsregler

struct ClaudeSharingRule: Codable, Equatable, Identifiable {
    enum Level: String, Codable, CaseIterable { case automatic, askFirst, never }
    var id: String { contactKey }
    /// Normaliseret kontaktnavn (små bogstaver, trimmet).
    let contactKey: String
    var displayName: String
    var level: Level = .askFirst
    var note: String = ""

    var levelTitle: String {
        switch level {
        case .automatic: return "Må deles automatisk"
        case .askFirst: return "Spørg mig først"
        case .never: return "Del aldrig"
        }
    }

    static func key(for name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

enum ClaudeSharingDecision: Equatable {
    case allowed, needsApproval, blocked

    var title: String {
        switch self {
        case .allowed: return "Må deles"
        case .needsApproval: return "Kræver dit ja"
        case .blocked: return "Må ikke deles"
        }
    }
}

struct ClaudeSharingBook: Codable, Equatable {
    private(set) var rules: [ClaudeSharingRule] = []

    func rule(forContact name: String) -> ClaudeSharingRule? {
        rules.first { $0.contactKey == ClaudeSharingRule.key(for: name) }
    }

    /// Håndhævelsen: ingen regel = spørg altid. "Aldrig" kan ikke omgås.
    func decision(forContact name: String) -> ClaudeSharingDecision {
        guard let rule = rule(forContact: name) else { return .needsApproval }
        switch rule.level {
        case .automatic: return .allowed
        case .askFirst: return .needsApproval
        case .never: return .blocked
        }
    }

    mutating func set(_ rule: ClaudeSharingRule) {
        if let index = rules.firstIndex(where: { $0.contactKey == rule.contactKey }) {
            rules[index] = rule
        } else {
            rules.append(rule)
        }
    }

    mutating func remove(contactKey: String) {
        rules.removeAll { $0.contactKey == contactKey }
    }
}

enum ClaudeSharingStore {
    private static let store = ClaudeFileStore<ClaudeSharingBook>(fileName: "sharing-rules.json")
    static func load() -> ClaudeSharingBook { store.load(default: ClaudeSharingBook()) }
    @discardableResult static func save(_ book: ClaudeSharingBook) -> Bool { store.save(book) }
}

struct ClaudeSharingRulesView: View {
    @State private var book = ClaudeSharingStore.load()
    @State private var newName = ""
    @State private var newLevel: ClaudeSharingRule.Level = .askFirst
    @State private var saveFailed = false

    var body: some View {
        List {
            Section("Sådan virker det") {
                Label("Reglerne gemmes kun som ønsker. De kan endnu hverken godkende eller blokere en deling.", systemImage: "exclamationmark.triangle")
                    .font(.callout.weight(.medium))
                if saveFailed {
                    Text("Den sidste ændring kunne ikke gemmes på enheden. Den gælder kun, til appen lukkes.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }.museRowSurface()
            Section("Ny regel") {
                TextField("Kontaktens navn", text: $newName).textInputAutocapitalization(.words)
                Picker("Regel", selection: $newLevel) {
                    Text("Må deles automatisk").tag(ClaudeSharingRule.Level.automatic)
                    Text("Spørg mig først").tag(ClaudeSharingRule.Level.askFirst)
                    Text("Del aldrig").tag(ClaudeSharingRule.Level.never)
                }
                Button { add() } label: {
                    MuseChoice(title: "Gem regel", icon: "lock.shield", height: 75)
                }.buttonStyle(MusePress())
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }.museRowSurface()
            Section("Dine regler") {
                if book.rules.isEmpty {
                    Text("Ingen gemte regler.")
                        .foregroundStyle(.secondary)
                }
                ForEach(book.rules.sorted { $0.displayName < $1.displayName }) { rule in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.displayName).font(.headline)
                            Text(rule.levelTitle).font(.caption).foregroundStyle(.secondary)
                            if !rule.note.isEmpty { Text(rule.note).font(.caption) }
                        }
                        Spacer()
                        Button("Slet", role: .destructive) {
                            book.remove(contactKey: rule.contactKey)
                            saveFailed = !ClaudeSharingStore.save(book)
                        }
                        .font(.callout).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44)
                    }
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Delingsregler")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            book = ClaudeSharingStore.load()
            if newName.isEmpty { newName = ClaudeDraftStore.value(for: "sharing.newName") }
        }
        .onChange(of: newName) { _, value in ClaudeDraftStore.set(value, for: "sharing.newName") }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let level = newLevel
        // Ryd feltet (og kladden) først: Et dobbelttryk kan ikke gemme
        // reglen to gange — og upsert på kontaktnøglen er i sig selv
        // idempotent, så en gentagelse ville give samme ene regel.
        newName = ""
        ClaudeDraftStore.remove(for: "sharing.newName")
        book.set(ClaudeSharingRule(contactKey: ClaudeSharingRule.key(for: name), displayName: name, level: level))
        saveFailed = !ClaudeSharingStore.save(book)
    }
}

// MARK: - Fn 20: Relationer som data

/// Brugerens egne noter og fakta om en person, med kilde og dato.
/// Bruges af mail/kalender/landsby med kildehenvisning — assistenten skal
/// aldrig gætte en relation, den kan slå den op her.
struct ClaudeContactNote: Codable, Equatable, Identifiable {
    var id = UUID()
    let contactKey: String
    var displayName: String
    var text: String
    var source: String
    var savedAt: Date
}

struct ClaudeRelationsBook: Codable, Equatable {
    private(set) var notes: [ClaudeContactNote] = []

    func notes(forContact name: String) -> [ClaudeContactNote] {
        let key = ClaudeSharingRule.key(for: name)
        return notes.filter { $0.contactKey == key }.sorted { $0.savedAt > $1.savedAt }
    }

    var contacts: [String] {
        Array(Set(notes.map(\.displayName))).sorted()
    }

    mutating func add(_ note: ClaudeContactNote) {
        notes.append(note)
        if notes.count > 1_000 { notes.removeFirst(notes.count - 1_000) }
    }

    mutating func remove(id: UUID) { notes.removeAll { $0.id == id } }
}

enum ClaudeRelationsStore {
    private static let store = ClaudeFileStore<ClaudeRelationsBook>(fileName: "contact-notes.json")
    static func load() -> ClaudeRelationsBook { store.load(default: ClaudeRelationsBook()) }
    @discardableResult static func save(_ book: ClaudeRelationsBook) -> Bool { store.save(book) }
}

struct ClaudeRelationsView: View {
    @State private var book = ClaudeRelationsStore.load()
    @State private var name = ""
    @State private var text = ""
    @State private var source = ""
    @State private var saveFailed = false

    var body: some View {
        List {
            Section("Sådan virker det") {
                MusePanel("Om dine personnoter", icon: "person.3.fill") {
                    Text("Gem det, du vil huske om en person. Kilde og dato hjælper dig med at tjekke noten senere.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if saveFailed {
                    Text("Den sidste ændring kunne ikke gemmes på enheden. Den gælder kun, til appen lukkes.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }.museRowSurface()
            Section("Ny note") {
                TextField("Personens navn", text: $name).textInputAutocapitalization(.words)
                TextField("Note (fx ”min bror”, ”kunde siden 2023”)", text: $text)
                TextField("Kilde (fx ”sagt af dig i dag”)", text: $source)
                Button { add() } label: {
                    MuseChoice(title: "Gem note", icon: "pencil", height: 75)
                }.buttonStyle(MusePress())
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || text.trimmingCharacters(in: .whitespaces).isEmpty)
            }.museRowSurface()
            if book.notes.isEmpty {
                Section("Noter") {
                    Text("Ingen noter endnu.").foregroundStyle(.secondary)
                }
            }
            ForEach(book.contacts, id: \.self) { contact in
                Section(contact) {
                    ForEach(book.notes(forContact: contact)) { note in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.text)
                            Text("Kilde: \(note.source.isEmpty ? "ikke angivet" : note.source) · \(note.savedAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("Slet note", role: .destructive) {
                                book.remove(id: note.id)
                                saveFailed = !ClaudeRelationsStore.save(book)
                            }
                            .font(.caption)
                        }
                    }
                }
            }
        }.musePageSurface()
        .navigationTitle("Personer og relationer")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            book = ClaudeRelationsStore.load()
            // Kladder genoprettes, så Tilbage aldrig æder en halv note.
            if name.isEmpty { name = ClaudeDraftStore.value(for: "relation.name") }
            if text.isEmpty { text = ClaudeDraftStore.value(for: "relation.text") }
            if source.isEmpty { source = ClaudeDraftStore.value(for: "relation.source") }
        }
        .onChange(of: name) { _, value in ClaudeDraftStore.set(value, for: "relation.name") }
        .onChange(of: text) { _, value in ClaudeDraftStore.set(value, for: "relation.text") }
        .onChange(of: source) { _, value in ClaudeDraftStore.set(value, for: "relation.source") }
    }

    private func add() {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let trimmedText = text.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty, !trimmedText.isEmpty else { return }
        let trimmedSource = source.trimmingCharacters(in: .whitespaces)
        // Ryd note og kilde (og deres kladder) først: Et dobbelttryk kan
        // ikke gemme den samme note to gange, fordi knappen deaktiveres,
        // så snart teksten er væk. Navnet bevares bevidst, så flere noter
        // om samme person kan tilføjes i træk.
        text = ""; source = ""
        ClaudeDraftStore.remove(for: "relation.text")
        ClaudeDraftStore.remove(for: "relation.source")
        book.add(ClaudeContactNote(
            contactKey: ClaudeSharingRule.key(for: trimmedName),
            displayName: trimmedName, text: trimmedText,
            source: trimmedSource, savedAt: .now))
        saveFailed = !ClaudeRelationsStore.save(book)
    }
}
