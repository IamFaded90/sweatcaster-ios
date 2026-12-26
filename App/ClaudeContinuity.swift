import Foundation
import SwiftUI

// Fn 1: Samtale-komprimering, der bevarer beslutninger.
// Fn 8: Kontrolpunkterede opgaver.
//
// App-laget her ejer modeller, opbevaring og visninger. Selve udløsningen af
// en komprimering (hvornår motoren beder om et resume, og hvordan resumeet
// flettes ind i konteksten) er motorarbejde og er specificeret til Codex i
// FUNKTIONSBESKRIVELSE.md. De oprindelige beskeder slettes aldrig af laget.

// MARK: - Fn 1: Struktureret komprimeringsresume

/// Et resume af en ældre samtaledel. Beslutninger, aftaler og åbne opgaver
/// bevares som strukturerede felter — ikke som fri tekst, der kan fortolkes
/// væk. Erstatter aldrig de oprindelige beskeder eller kvitteringer.
struct ClaudeCompactedSummary: Codable, Equatable, Identifiable {
    struct Decision: Codable, Equatable, Identifiable {
        var id = UUID()
        var text: String
        var decidedAt: Date
    }
    struct Commitment: Codable, Equatable, Identifiable {
        var id = UUID()
        var text: String
        var owner: String
        var due: Date?
    }
    var id = UUID()
    let threadID: String
    let createdAt: Date
    /// Antal beskeder, resumeet dækker. Bruges kun til visning.
    let coveredMessages: Int
    var decisions: [Decision] = []
    var commitments: [Commitment] = []
    var openTaskKeys: [String] = []
    var corrections: [String] = []
    var factCandidates: [String] = []

    var isEmpty: Bool {
        decisions.isEmpty && commitments.isEmpty && openTaskKeys.isEmpty && corrections.isEmpty && factCandidates.isEmpty
    }

    /// Tekstblok, motoren kan sætte foran den nyeste samtaledel.
    var contextBlock: String {
        var lines: [String] = ["Resume af tidligere samtale (beslutninger og aftaler gælder stadig):"]
        if !decisions.isEmpty { lines.append("Beslutninger: " + decisions.map(\.text).joined(separator: " · ")) }
        if !commitments.isEmpty { lines.append("Aftaler: " + commitments.map { "\($0.text) (\($0.owner))" }.joined(separator: " · ")) }
        if !openTaskKeys.isEmpty { lines.append("Åbne opgaver: " + openTaskKeys.joined(separator: ", ")) }
        if !corrections.isEmpty { lines.append("Rettelser: " + corrections.joined(separator: " · ")) }
        return lines.joined(separator: "\n")
    }
}

struct ClaudeCompactionBook: Codable, Equatable {
    private(set) var summaries: [ClaudeCompactedSummary] = []

    func latest(for threadID: String) -> ClaudeCompactedSummary? {
        summaries.filter { $0.threadID == threadID }.sorted { $0.createdAt > $1.createdAt }.first
    }

    mutating func add(_ summary: ClaudeCompactedSummary) {
        summaries.append(summary)
        if summaries.count > 200 { summaries.removeFirst(summaries.count - 200) }
    }
}

enum ClaudeCompactionStore {
    private static let store = ClaudeFileStore<ClaudeCompactionBook>(fileName: "compactions.json")
    static func load() -> ClaudeCompactionBook { store.load(default: ClaudeCompactionBook()) }
    @discardableResult static func save(_ book: ClaudeCompactionBook) -> Bool { store.save(book) }
}

/// Oversigt over alle gemte resumeer — så brugeren kan kontrollere laget.
struct ClaudeCompactionListView: View {
    @State private var book = ClaudeCompactionStore.load()

    var body: some View {
        List {
            Section("Sådan virker det") {
                Label("Automatiske resuméer er endnu ikke koblet til chatten.", systemImage: "info.circle")
                    .font(.callout)
                MusePanel("Hvad indeholder et resumé?", icon: "bubble.left.and.bubble.right") {
                    Text("Beslutninger, aftaler og åbne opgaver fra en længere samtale. De oprindelige beskeder og kvitteringer bevares.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.museRowSurface()
            Section("Gemte resumeer") {
                if book.summaries.isEmpty {
                    Text("Ingen gemte resuméer.")
                        .foregroundStyle(.secondary)
                }
                ForEach(book.summaries.sorted { $0.createdAt > $1.createdAt }) { summary in
                    MusePanel(summary.createdAt.formatted(date: .abbreviated, time: .shortened), icon: "doc.richtext") {
                        Label("\(summary.coveredMessages) beskeder", systemImage: "bubble.left")
                        Label("\(summary.decisions.count) beslutninger", systemImage: "checkmark.circle")
                        Label("\(summary.commitments.count) aftaler", systemImage: "calendar")
                        Label("\(summary.openTaskKeys.count) åbne opgaver", systemImage: "checklist")
                    }
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Samtaleresuméer")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { book = ClaudeCompactionStore.load() }
    }
}

// MARK: - Fn 8: Kontrolpunkterede opgaver

/// Et kontrolpunkt i en lang opgave. Et trin, der er gemt her, gentages
/// aldrig — opgaven fortsætter fra sidste kontrolpunkt, også efter genstart
/// eller enhedsskift.
struct ClaudeTaskCheckpoint: Codable, Equatable, Identifiable {
    var id: String { taskID }
    let taskID: String
    var title: String
    var stepIndex: Int
    var stepCount: Int?
    var partialReceiptIDs: [String] = []
    /// Fri tilstand fra opgaven selv (JSON-tekst). Laget fortolker den ikke.
    var stateBlob: String = ""
    var updatedAt: Date
    var deviceName: String
    /// Navnet på den bot, der ejer opgaven. Valgfri, så kontrolpunkter gemt
    /// før feltet fandtes stadig kan læses; vises, når den er sat.
    var ownerBot: String?

    var progressText: String {
        if let stepCount, stepCount > 0 { return "Trin \(min(stepIndex, stepCount)) af \(stepCount)" }
        return "Trin \(stepIndex)"
    }
}

struct ClaudeCheckpointBook: Codable, Equatable {
    private(set) var checkpoints: [ClaudeTaskCheckpoint] = []

    mutating func upsert(_ checkpoint: ClaudeTaskCheckpoint) {
        if let index = checkpoints.firstIndex(where: { $0.taskID == checkpoint.taskID }) {
            // Idempotens: et ældre eller gentaget kontrolpunkt overskriver
            // aldrig et nyere. Ved samme trin vinder det nyeste tidspunkt —
            // et genfremsendt, ældre kontrolpunkt må ikke rulle en nyere
            // tilstand (fx flere delresultater) tilbage.
            let existing = checkpoints[index]
            guard checkpoint.stepIndex > existing.stepIndex
                || (checkpoint.stepIndex == existing.stepIndex && checkpoint.updatedAt >= existing.updatedAt)
            else { return }
            checkpoints[index] = checkpoint
        } else {
            checkpoints.append(checkpoint)
        }
    }

    mutating func remove(taskID: String) {
        checkpoints.removeAll { $0.taskID == taskID }
    }
}

enum ClaudeCheckpointStore {
    private static let store = ClaudeFileStore<ClaudeCheckpointBook>(fileName: "checkpoints.json")
    static func load() -> ClaudeCheckpointBook { store.load(default: ClaudeCheckpointBook()) }
    @discardableResult static func save(_ book: ClaudeCheckpointBook) -> Bool { store.save(book) }
}

/// "Fortsæt hvor du slap": viser afbrudte opgaver med deres delresultater,
/// så intet udført arbejde går tabt eller gentages.
@MainActor struct ClaudeCheckpointListView: View {
    var api: LiveAPI? = nil
    @ObservedObject private var jobs = AssistantJobs.shared
    private var waiting: [AssistantJobRecord] {
        jobs.records.filter { !$0.phone && $0.state == .waiting }
    }
    @State private var book = ClaudeCheckpointStore.load()
    @State private var saveFailed = false

    var body: some View {
        List {
            Section("Sådan virker det") {
                Text("Du kan hente status på afbrudte sangopgaver fra samme PC. Det starter ikke en ny opgave.")
                    .font(.callout).foregroundStyle(.secondary)
                if saveFailed {
                    Text("Den sidste ændring kunne ikke gemmes på enheden. Listen kan derfor vise den igen, næste gang du åbner den.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }.museRowSurface()
            Section("Afbrudte opgaver") {
                ForEach(waiting) { job in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(job.title).font(.headline)
                        Text("Bot · " + String(job.owner.uuidString.prefix(8))).font(.caption)
                        Text(job.message).font(.callout)
                        if jobs.canResume(job, api: api) {
                            Button { jobs.resume(job, api: api) } label: {
                                MuseControlLabel(title: "Hent status på PC", icon: "desktopcomputer")
                            }.buttonStyle(MusePress())
                        } else {
                            Text("Forbind til den PC, hvor sangen blev startet.").font(.caption)
                        }
                    }
                }
                if book.checkpoints.isEmpty && waiting.isEmpty {
                    Text("Ingen afbrudte opgaver. Når en lang opgave stopper undervejs, dukker den op her.")
                        .foregroundStyle(.secondary)
                }
                ForEach(book.checkpoints.sorted { $0.updatedAt > $1.updatedAt }) { checkpoint in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(checkpoint.title).font(.headline)
                        Text("\(checkpoint.progressText) · sidst gemt \(checkpoint.updatedAt.formatted(date: .abbreviated, time: .shortened)) på \(checkpoint.deviceName)")
                            .font(.caption).foregroundStyle(.secondary)
                        if let owner = checkpoint.ownerBot, !owner.isEmpty {
                            Text("Bot: \(owner)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !checkpoint.partialReceiptIDs.isEmpty {
                            MusePanel("Delresultater · \(checkpoint.partialReceiptIDs.count)", icon: "doc.on.doc") {
                                Text(checkpoint.partialReceiptIDs.joined(separator: "\n"))
                                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                        Button("Ryd kontrolpunkt", role: .destructive) {
                            book.remove(taskID: checkpoint.taskID)
                            saveFailed = !ClaudeCheckpointStore.save(book)
                        }
                        .font(.caption)
                    }
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Fortsæt hvor du slap")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { book = ClaudeCheckpointStore.load() }
    }
}
