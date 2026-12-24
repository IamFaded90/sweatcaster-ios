import Foundation
import SwiftUI

// Fn 2: Hukommelse med stamtavle (provenance) — sidevogn til AgentMemory.
// Fn 3: Verifikationsled mod for tidlig "færdig".
//
// Begge dele er additive: AgentMemory.Item ændres ikke (ingen datamigrering),
// og verifikationsleddet er et nyt lag, som opgavevisninger kan koble på.

// MARK: - Fn 2: Stamtavle som sidevogn til hukommelsespunkter

/// Oprindelse og historik for ét hukommelsespunkt, nøglet på punktets id.
/// AgentMemory gemmer selve teksten og kildens besked-id; sidevognen gemmer
/// kæden: hvad punktet erstattede, hvad der erstattede det, og sikkerheden.
struct ClaudeMemoryProvenance: Codable, Equatable, Identifiable, Sendable {
    var id: UUID { itemID }
    let itemID: UUID
    var sourceQuote: String?
    var firstLearnedAt: Date
    var lastConfirmedAt: Date
    var certainty: ClaudeCertainty
    var supersedesID: UUID?
    var supersededByID: UUID?
    var history: [String] = []

    var isSuperseded: Bool { supersededByID != nil }
}

struct ClaudeProvenanceBook: Codable, Equatable {
    private(set) var records: [ClaudeMemoryProvenance] = []

    func record(for itemID: UUID) -> ClaudeMemoryProvenance? {
        records.first { $0.itemID == itemID }
    }

    /// Registrér et nyt punkt. Hvis `supersedes` angives, markeres det gamle
    /// punkt som afløst — det slettes aldrig tavst.
    mutating func register(itemID: UUID, sourceQuote: String?, supersedes: UUID?, certainty: ClaudeCertainty = .read, now: Date = .now) {
        if let old = supersedes, let index = records.firstIndex(where: { $0.itemID == old }) {
            records[index].supersededByID = itemID
            records[index].history.append("Afløst \(now.formatted(.iso8601))")
        }
        if let index = records.firstIndex(where: { $0.itemID == itemID }) {
            records[index].lastConfirmedAt = now
            return
        }
        records.append(ClaudeMemoryProvenance(
            itemID: itemID, sourceQuote: sourceQuote,
            firstLearnedAt: now, lastConfirmedAt: now,
            certainty: certainty, supersedesID: supersedes, supersededByID: nil,
            history: ["Lært \(now.formatted(.iso8601))"]))
        // Slutgennemgang punkt 5 (P5-6): loft som i søsterbøgerne (forslag
        // 300, verifikationer 1.000), så bogen ikke vokser uden grænse.
        // De ældste led i en afløsningskæde kan falde bort ved loftet —
        // samme afvejning som i de øvrige bøger.
        if records.count > 1_000 { records.removeFirst(records.count - 1_000) }
    }

    mutating func confirm(itemID: UUID, certainty: ClaudeCertainty, now: Date = .now) {
        guard let index = records.firstIndex(where: { $0.itemID == itemID }) else { return }
        records[index].lastConfirmedAt = now
        records[index].certainty = certainty
        records[index].history.append("Bekræftet \(now.formatted(.iso8601)): \(certainty.title)")
    }

    /// Hele kæden omkring et punkt, ældste led først.
    func chain(for itemID: UUID) -> [ClaudeMemoryProvenance] {
        var result: [ClaudeMemoryProvenance] = []
        var cursor = record(for: itemID)
        var back: [ClaudeMemoryProvenance] = []
        while let current = cursor, let previousID = current.supersedesID, let previous = record(for: previousID) {
            back.append(previous)
            cursor = previous
        }
        result.append(contentsOf: back.reversed())
        if let start = record(for: itemID) {
            result.append(start)
            var next = start
            while let nextID = next.supersededByID, let following = record(for: nextID) {
                result.append(following)
                next = following
            }
        }
        return result
    }
}

enum ClaudeProvenanceStore {
    private static let store = ClaudeFileStore<ClaudeProvenanceBook>(fileName: "memory-provenance.json")
    static func load() -> ClaudeProvenanceBook { store.load(default: ClaudeProvenanceBook()) }
    @discardableResult static func save(_ book: ClaudeProvenanceBook) -> Bool { store.save(book) }
}

/// Fold-ud, der viser et hukommelsespunkts stamtavle: kilde, datoer,
/// sikkerhed og hele afløsningskæden. Viser ærligt, når der ingen
/// stamtavle er registreret endnu.
struct ClaudeMemoryProvenanceView: View {
    let itemID: UUID
    let quote: String
    @State private var book = ClaudeProvenanceStore.load()

    var body: some View {
        List {
            Section("Punktet") {
                Text(quote).textSelection(.enabled)
            }.museRowSurface()
            if let record = book.record(for: itemID) {
                Section("Hvor ved jeg det fra?") {
                    if let source = record.sourceQuote, !source.isEmpty {
                        Text("Kilde: “\(source)”").textSelection(.enabled)
                    } else {
                        Text("Ingen kildecitat registreret for dette punkt.")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Først lært", value: record.firstLearnedAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Sidst bekræftet", value: record.lastConfirmedAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Sikkerhed", value: record.certainty.title)
                    Text(record.certainty.explanation).font(.caption).foregroundStyle(.secondary)
                    if record.isSuperseded {
                        Label("Dette punkt er afløst af et nyere punkt.", systemImage: "arrow.triangle.swap")
                            .foregroundStyle(.orange)
                    }
                }
                let chain = book.chain(for: itemID)
                if chain.count > 1 {
                    Section("Historik (\(chain.count) led)") {
                        ForEach(chain) { link in
                            HStack {
                                Image(systemName: link.itemID == itemID ? "largecircle.fill.circle" : "circle")
                                    .accessibilityHidden(true)
                                Text(link.firstLearnedAt.formatted(date: .abbreviated, time: .omitted))
                                Spacer()
                                Text(link.isSuperseded ? "Afløst" : "Gældende")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Ændringer") {
                    ForEach(record.history, id: \.self) { line in
                        Text(line).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Section("Hvor ved jeg det fra?") {
                    Text("Der er endnu ikke gemt oplysninger om, hvor dette punkt kommer fra. Det gemmes automatisk, når hukommelsen udvides — den tilkobling er ikke aktiv endnu. Punktet mangler ikke data; det er bare ikke registreret her endnu.")
                        .foregroundStyle(.secondary)
                }
            }
        }.musePageSurface()
        .navigationTitle("Stamtavle")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { book = ClaudeProvenanceStore.load() }
    }
}

// MARK: - Fn 3: Verifikationsled

/// Ét verifikationsstempel. En opgave må først vises som endeligt færdig
/// for brugeren, når der findes et stempel med udfaldet "godkendt".
struct ClaudeVerification: Codable, Equatable, Identifiable {
    enum Outcome: String, Codable { case approved, rejected }
    var id = UUID()
    let taskKey: String
    let taskTitle: String
    let checkedAgainst: [String]   // Kvitterings- eller kilde-ID'er, der er tjekket mod
    let checkedAt: Date
    let checkerName: String        // En anden bot end udføreren — eller brugeren selv
    let outcome: Outcome
    var note: String = ""
}

struct ClaudeVerificationBook: Codable, Equatable {
    private(set) var verifications: [ClaudeVerification] = []

    func latest(for taskKey: String) -> ClaudeVerification? {
        verifications.filter { $0.taskKey == taskKey }.sorted { $0.checkedAt > $1.checkedAt }.first
    }

    /// De tre synlige niveauer fra kataloget: arbejder / udført, afventer
    /// kontrol / kontrolleret. Afvist kontrol sender opgaven tilbage til
    /// "afventer kontrol", aldrig til "kontrolleret".
    func status(for taskKey: String, workFinished: Bool) -> ClaudeWorkStatus {
        guard workFinished else { return .working }
        guard let latest = latest(for: taskKey) else { return .doneUnverified }
        return latest.outcome == .approved ? .doneVerified : .doneUnverified
    }

    mutating func add(_ verification: ClaudeVerification) {
        verifications.append(verification)
        if verifications.count > 1_000 { verifications.removeFirst(verifications.count - 1_000) }
    }
}

enum ClaudeVerificationStore {
    private static let store = ClaudeFileStore<ClaudeVerificationBook>(fileName: "verifications.json")
    static func load() -> ClaudeVerificationBook { store.load(default: ClaudeVerificationBook()) }
    @discardableResult static func save(_ book: ClaudeVerificationBook) -> Bool { store.save(book) }
}

/// Tjekliste-visning: brugeren (eller en anden bot via samme lag) kan stemple
/// en færdigmeldt opgave som kontrolleret eller sende den tilbage.
/// Kræver mindst én kvittering/kilde at tjekke mod — ellers kan der ikke stemples.
struct ClaudeVerificationView: View {
    @State private var book = ClaudeVerificationStore.load()
    @State private var taskKey = ""
    @State private var taskTitle = ""
    @State private var receiptText = ""
    @State private var checkerName = ""
    @State private var note = ""
    @State private var message: String?

    var body: some View {
        List {
            Section("Sådan virker kontrollen") {
                Text("En opgave vises først som endeligt færdig, når den er kontrolleret mod sine kvitteringer eller kilder — af en anden bot end den, der udførte den, eller af dig. Uden kontrol står den som ”Udført — afventer kontrol”.")
                    .font(.callout).foregroundStyle(.secondary)
            }.museRowSurface()
            Section("Registrér kontrol") {
                TextField("Opgavens nøgle (fx job- eller kvitterings-id)", text: $taskKey)
                TextField("Opgavens titel", text: $taskTitle)
                TextField("Dit navn eller bottens navn", text: $checkerName)
                TextField("Kvitterings-id at tjekke mod", text: $receiptText)
                TextField("Note (valgfri)", text: $note)
                HStack {
                    Button { stamp(.approved) } label: {
                        Label("Godkend kontrol", systemImage: "checkmark.seal").frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canStamp)
                    Spacer()
                    Button { stamp(.rejected) } label: {
                        Label("Send tilbage", systemImage: "arrow.uturn.backward").frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canStamp)
                }
                if !canStamp {
                    Text("Udfyld opgavens navn eller nummer, titel, hvem der kontrollerer, og mindst ét bevis (fx et kvitteringsnummer). Uden noget at tjekke mod kan der ikke stemples.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            }.museRowSurface()
            Section("Seneste kontroller") {
                if book.verifications.isEmpty {
                    Text("Ingen kontroller registreret endnu.").foregroundStyle(.secondary)
                }
                ForEach(book.verifications.sorted { $0.checkedAt > $1.checkedAt }.prefix(20)) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(entry.taskTitle.isEmpty ? entry.taskKey : entry.taskTitle).font(.headline)
                            Spacer()
                            Text(entry.outcome == .approved ? "Kontrolleret ✓" : "Sendt tilbage")
                                .font(.caption)
                                .foregroundStyle(entry.outcome == .approved ? .green : .orange)
                        }
                        Text("Tjekket mod: \(entry.checkedAgainst.joined(separator: ", ")) · af \(entry.checkerName) · \(entry.checkedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                        if !entry.note.isEmpty { Text(entry.note).font(.caption) }
                    }
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Kontrol af færdigt arbejde")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            book = ClaudeVerificationStore.load()
            // Kladder genoprettes, så Tilbage aldrig æder en halv formular.
            // Kontrollørens navn bevares som kladde på tværs af stempler.
            if taskKey.isEmpty { taskKey = ClaudeDraftStore.value(for: "verification.taskKey") }
            if taskTitle.isEmpty { taskTitle = ClaudeDraftStore.value(for: "verification.taskTitle") }
            if checkerName.isEmpty { checkerName = ClaudeDraftStore.value(for: "verification.checkerName") }
            if receiptText.isEmpty { receiptText = ClaudeDraftStore.value(for: "verification.receiptText") }
            if note.isEmpty { note = ClaudeDraftStore.value(for: "verification.note") }
        }
        .onChange(of: taskKey) { _, value in ClaudeDraftStore.set(value, for: "verification.taskKey") }
        .onChange(of: taskTitle) { _, value in ClaudeDraftStore.set(value, for: "verification.taskTitle") }
        .onChange(of: checkerName) { _, value in ClaudeDraftStore.set(value, for: "verification.checkerName") }
        .onChange(of: receiptText) { _, value in ClaudeDraftStore.set(value, for: "verification.receiptText") }
        .onChange(of: note) { _, value in ClaudeDraftStore.set(value, for: "verification.note") }
    }

    private var canStamp: Bool {
        !taskKey.trimmingCharacters(in: .whitespaces).isEmpty
            && !taskTitle.trimmingCharacters(in: .whitespaces).isEmpty
            && !checkerName.trimmingCharacters(in: .whitespaces).isEmpty
            && !receiptText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func stamp(_ outcome: ClaudeVerification.Outcome) {
        let receipts = receiptText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !receipts.isEmpty else { return }
        let entry = ClaudeVerification(
            taskKey: taskKey.trimmingCharacters(in: .whitespaces),
            taskTitle: taskTitle.trimmingCharacters(in: .whitespaces),
            checkedAgainst: receipts, checkedAt: .now,
            checkerName: checkerName.trimmingCharacters(in: .whitespaces),
            outcome: outcome, note: note.trimmingCharacters(in: .whitespaces))
        // Ryd opgavefelterne med det samme (kladderne følger med via
        // onChange): Et dobbelttryk kan ikke stemple den samme kontrol to
        // gange, fordi formularen allerede er tom og knapperne deaktiveret.
        taskKey = ""; taskTitle = ""; receiptText = ""; note = ""
        book.add(entry)
        let saved = ClaudeVerificationStore.save(book)
        guard saved else {
            message = "Stemplet vises her nu, men kunne ikke gemmes på enheden. Det forsvinder, når appen lukkes — prøv igen, eller tjek enhedens plads."
            return
        }
        message = outcome == .approved
            ? "Stemplet som kontrolleret og gemt. Opgaven kan nu vises som endeligt færdig."
            : "Sendt tilbage og gemt. Opgaven står igen som ”Udført — afventer kontrol”."
    }
}
