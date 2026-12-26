import Foundation
import SwiftUI

// Fn 10: Underagenter med formelle overdragelser (handoffs).
// Fn 11: Mål og forpligtelser som sporede objekter.
//
// AssistantSpecialistHandoff findes allerede som to-trins mønster internt i
// en samtale. Dette lag er den formelle bot-til-bot-overdragelse med
// opgave-id, beviser og åbne spørgsmål, som Landsbyens bots kan bruge.

// MARK: - Fn 10: Overdragelser

struct ClaudeHandoff: Codable, Equatable, Identifiable {
    enum State: String, Codable { case waiting, accepted, returned }
    var id = UUID()
    let taskKey: String
    var title: String
    var fromBot: String
    var toBot: String
    var resultSummary: String
    /// Beviser for resultatet (kvitterings-/kilde-id'er). Tom = ubevist.
    var evidenceRefs: [String] = []
    var openQuestions: [String] = []
    let createdAt: Date
    var state: State = .waiting

    var certainty: ClaudeCertainty { evidenceRefs.isEmpty ? .assumed : .read }
}

struct ClaudeHandoffBook: Codable, Equatable {
    private(set) var handoffs: [ClaudeHandoff] = []
    var waiting: [ClaudeHandoff] { handoffs.filter { $0.state == .waiting }.sorted { $0.createdAt > $1.createdAt } }

    mutating func add(_ handoff: ClaudeHandoff) {
        handoffs.append(handoff)
        if handoffs.count > 300 { handoffs.removeFirst(handoffs.count - 300) }
    }

    mutating func setState(id: UUID, state: ClaudeHandoff.State) {
        guard let index = handoffs.firstIndex(where: { $0.id == id }) else { return }
        handoffs[index].state = state
    }
}

enum ClaudeHandoffStore {
    private static let store = ClaudeFileStore<ClaudeHandoffBook>(fileName: "handoffs.json")
    static func load() -> ClaudeHandoffBook { store.load(default: ClaudeHandoffBook()) }
    @discardableResult static func save(_ book: ClaudeHandoffBook) -> Bool { store.save(book) }
}

struct ClaudeHandoffInboxView: View {
    @State private var book = ClaudeHandoffStore.load()
    @State private var saveFailed = false

    var body: some View {
        List {
            Section("Sådan virker det") {
                MusePanel("Hvad er en overdragelse?", icon: "person.2") {
                    Text("En bot giver en anden bot en opgave med resultat, beviser og åbne spørgsmål. Tjek, at det stadig passer med dine seneste valg.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if saveFailed {
                    Text("Den sidste beslutning kunne ikke gemmes på enheden. Overdragelsen kan derfor stå som ventende igen, næste gang du åbner listen.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }.museRowSurface()
            Section("Overdragelser, der venter") {
                if book.waiting.isEmpty {
                    Text("Ingen ventende overdragelser.").foregroundStyle(.secondary)
                }
                ForEach(book.waiting) { handoff in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(handoff.title).font(.headline)
                        Text("\(handoff.fromBot) → \(handoff.toBot)")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(handoff.resultSummary).font(.callout)
                        if handoff.evidenceRefs.isEmpty {
                            Label("Ingen beviser vedlagt — behandl resultatet som formodet.", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        } else {
                            Text("Beviser: \(handoff.evidenceRefs.joined(separator: ", "))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !handoff.openQuestions.isEmpty {
                            Text("Åbne spørgsmål: \(handoff.openQuestions.joined(separator: " · "))")
                                .font(.caption)
                        }
                        HStack {
                            Button("Tag imod", systemImage: "checkmark") { decide(handoff, .accepted) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                            Button("Send tilbage", systemImage: "arrow.uturn.backward") { decide(handoff, .returned) }
                                .buttonStyle(.bordered)
                                .controlSize(.large)
                        }
                        .font(.callout)
                    }
                    .padding(.vertical, 2)
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Overdragelser")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { book = ClaudeHandoffStore.load() }
    }

    private func decide(_ handoff: ClaudeHandoff, _ state: ClaudeHandoff.State) {
        book.setState(id: handoff.id, state: state)
        saveFailed = !ClaudeHandoffStore.save(book)
    }
}

// MARK: - Fn 11: Mål og forpligtelser

/// Et mål med livscyklus og fremdriftslog — adskilt fra chattekst og fra
/// dagens opgaver. Et mål lukkes kun ved bevis (leveret/afholdt/udløbet),
/// aldrig tavst.
struct ClaudeTrackedGoal: Codable, Equatable, Identifiable {
    enum State: String, Codable { case active, completed, abandoned }
    struct ProgressEntry: Codable, Equatable, Identifiable {
        var id = UUID()
        let date: Date
        var text: String
        var evidenceRef: String?
    }
    var id = UUID()
    var title: String
    var owner: String
    var createdAt: Date
    var due: Date?
    var state: State = .active
    var progress: [ProgressEntry] = []
    /// Bevis for lukningen (fx kvitterings-id). Kræves for at lukke som nået.
    var closingEvidence: String?

    var stateTitle: String {
        switch state {
        case .active: return "Aktivt"
        case .completed: return "Nået"
        case .abandoned: return "Opgivet"
        }
    }
}

struct ClaudeGoalBook: Codable, Equatable {
    private(set) var goals: [ClaudeTrackedGoal] = []
    var active: [ClaudeTrackedGoal] { goals.filter { $0.state == .active }.sorted { $0.createdAt > $1.createdAt } }

    mutating func add(_ goal: ClaudeTrackedGoal) {
        goals.append(goal)
        // Slutgennemgang punkt 5 (P5-6): loft som i søsterbøgerne.
        if goals.count > 300 { goals.removeFirst(goals.count - 300) }
    }

    mutating func addProgress(goalID: UUID, text: String, evidenceRef: String?, now: Date = .now) {
        guard let index = goals.firstIndex(where: { $0.id == goalID }) else { return }
        goals[index].progress.append(.init(date: now, text: text, evidenceRef: evidenceRef))
        if goals[index].progress.count > 200 { goals[index].progress.removeFirst(goals[index].progress.count - 200) }
    }

    /// Luk som nået kræver bevis. Uden bevis kan målet kun opgives —
    /// det er bevidst: systemet må ikke lade som om, noget er opnået.
    /// Kun et aktivt mål kan lukkes: Et afsluttet mål kan ikke markeres
    /// nået to gange, og et nået mål kan ikke bagefter vendes til opgivet.
    @discardableResult mutating func complete(goalID: UUID, evidence: String) -> Bool {
        guard !evidence.trimmingCharacters(in: .whitespaces).isEmpty,
              let index = goals.firstIndex(where: { $0.id == goalID }),
              goals[index].state == .active else { return false }
        goals[index].state = .completed
        goals[index].closingEvidence = evidence
        return true
    }

    mutating func abandon(goalID: UUID) {
        guard let index = goals.firstIndex(where: { $0.id == goalID }),
              goals[index].state == .active else { return }
        goals[index].state = .abandoned
    }
}

enum ClaudeGoalStore {
    private static let store = ClaudeFileStore<ClaudeGoalBook>(fileName: "tracked-goals.json")
    static func load() -> ClaudeGoalBook { store.load(default: ClaudeGoalBook()) }
    @discardableResult static func save(_ book: ClaudeGoalBook) -> Bool { store.save(book) }
}

struct ClaudeGoalListView: View {
    @State private var book = ClaudeGoalStore.load()
    @State private var newTitle = ""
    @State private var newOwner = ""
    @State private var progressText: [UUID: String] = [:]
    @State private var evidenceText: [UUID: String] = [:]
    @State private var saveFailed = false

    var body: some View {
        List {
            Section("Nyt mål") {
                TextField("Hvad vil du nå?", text: $newTitle)
                TextField("Hvem ejer det? (dig eller en bot)", text: $newOwner)
                Button { create() } label: {
                    MuseChoice(title: "Opret mål", icon: "pencil.line", height: 75)
                }.buttonStyle(MusePress())
                    .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                if saveFailed {
                    Text("Den sidste ændring kunne ikke gemmes på enheden. Den gælder kun, til appen lukkes.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }.museRowSurface()
            Section("Aktive mål") {
                if book.active.isEmpty {
                    Text("Ingen aktive mål endnu.")
                        .foregroundStyle(.secondary)
                }
                ForEach(book.active) { goal in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(goal.title).font(.headline)
                        Text("Ejer: \(goal.owner.isEmpty ? "Dig" : goal.owner) · oprettet \(goal.createdAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary)
                        if let due = goal.due {
                            Text("Frist: \(due.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(goal.progress.sorted { $0.date > $1.date }.prefix(3)) { entry in
                            Text("• \(entry.text)").font(.caption)
                        }
                        HStack {
                            TextField("Ny fremdrift…", text: binding(for: goal.id, kind: "progress", in: $progressText))
                            Button("Gem trin") {
                                let text = (progressText[goal.id] ?? "").trimmingCharacters(in: .whitespaces)
                                guard !text.isEmpty else { return }
                                // Ryd feltet (og kladden) først: Et dobbelttryk
                                // kan ikke logge den samme fremdrift to gange.
                                progressText[goal.id] = ""
                                ClaudeDraftStore.remove(for: "goal.progress.\(goal.id.uuidString)")
                                book.addProgress(goalID: goal.id, text: text, evidenceRef: nil)
                                saveFailed = !ClaudeGoalStore.save(book)
                            }
                            .buttonStyle(.borderless).frame(minHeight: 44)
                            .disabled((progressText[goal.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .font(.callout)
                        HStack {
                            TextField("Bevis for at målet er nået (kvittering/id)", text: binding(for: goal.id, kind: "evidence", in: $evidenceText))
                            Button("Markér nået") {
                                let evidence = (evidenceText[goal.id] ?? "").trimmingCharacters(in: .whitespaces)
                                guard !evidence.isEmpty else { return }
                                evidenceText[goal.id] = ""
                                ClaudeDraftStore.remove(for: "goal.evidence.\(goal.id.uuidString)")
                                if book.complete(goalID: goal.id, evidence: evidence) {
                                    saveFailed = !ClaudeGoalStore.save(book)
                                }
                            }
                            .buttonStyle(.borderless).frame(minHeight: 44)
                            .disabled((evidenceText[goal.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .font(.callout)
                        Button("Opgiv mål", role: .destructive) {
                            book.abandon(goalID: goal.id)
                            saveFailed = !ClaudeGoalStore.save(book)
                        }
                        .buttonStyle(.borderless).font(.callout).frame(minHeight: 44)
                    }
                    .padding(.vertical, 2)
                }
            }.museRowSurface()
            let finished = book.goals.filter { $0.state != .active }
            if !finished.isEmpty {
                Section("Afsluttede") {
                    ForEach(finished) { goal in
                        HStack {
                            Text(goal.title)
                            Spacer()
                            Text(goal.stateTitle).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }.musePageSurface()
        .navigationTitle("Mål og forpligtelser")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            book = ClaudeGoalStore.load()
            // Kladder genoprettes, så Tilbage aldrig æder en indtastning.
            if newTitle.isEmpty { newTitle = ClaudeDraftStore.value(for: "goal.newTitle") }
            if newOwner.isEmpty { newOwner = ClaudeDraftStore.value(for: "goal.newOwner") }
            for goal in book.goals {
                if progressText[goal.id] == nil {
                    let draft = ClaudeDraftStore.value(for: "goal.progress.\(goal.id.uuidString)")
                    if !draft.isEmpty { progressText[goal.id] = draft }
                }
                if evidenceText[goal.id] == nil {
                    let draft = ClaudeDraftStore.value(for: "goal.evidence.\(goal.id.uuidString)")
                    if !draft.isEmpty { evidenceText[goal.id] = draft }
                }
            }
        }
        .onChange(of: newTitle) { _, value in ClaudeDraftStore.set(value, for: "goal.newTitle") }
        .onChange(of: newOwner) { _, value in ClaudeDraftStore.set(value, for: "goal.newOwner") }
    }

    /// Binding, der også skriver kladden igennem til kladdelageret ved hver
    /// ændring, så feltet overlever navigation væk og tilbage.
    private func binding(for id: UUID, kind: String, in storage: Binding<[UUID: String]>) -> Binding<String> {
        Binding(
            get: { storage.wrappedValue[id] ?? "" },
            set: { newValue in
                storage.wrappedValue[id] = newValue
                ClaudeDraftStore.set(newValue, for: "goal.\(kind).\(id.uuidString)")
            })
    }

    private func create() {
        let title = newTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        let owner = newOwner.trimmingCharacters(in: .whitespaces)
        // Ryd felterne (og kladderne) først: Et dobbelttryk på "Opret mål"
        // kan ikke oprette målet to gange, fordi titlen allerede er væk.
        newTitle = ""; newOwner = ""
        ClaudeDraftStore.remove(for: "goal.newTitle")
        ClaudeDraftStore.remove(for: "goal.newOwner")
        book.add(ClaudeTrackedGoal(title: title, owner: owner, createdAt: .now))
        saveFailed = !ClaudeGoalStore.save(book)
    }
}
