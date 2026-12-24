import Foundation
import SwiftUI

// Fn 4: Selvforbedrende playbooks — som forslag, aldrig som tavse ændringer.
// Fn 17: Baggrunds-selvvedligehold — log over gennemgange, alt kan ses.
//
// Den deterministiske analysator herunder arbejder kun på virkelige,
// registrerede hændelser (fejlede/stoppede job i AssistantJobRecord og
// afviste kontroller i ClaudeVerificationBook). Forslag, der kræver en
// models vurdering, er motorarbejde og specificeret til Codex.

// MARK: - Fn 4: Forbedringsforslag

struct ClaudeImprovementProposal: Codable, Equatable, Identifiable {
    /// Livscyklus med skarp adskillelse: Et forslag er først en UDFØRT
    /// ændring, når en udførelse er registreret med kvittering
    /// (`.executed`). `.accepted` betyder kun "accepteret til udførelse"
    /// — aldrig "udført".
    enum State: String, Codable {
        case waiting    // Afventer brugerens valg
        case accepted   // Accepteret til udførelse — endnu ikke udført
        case dismissed  // Afvist af brugeren
        case executed   // Udførelse registreret med kvittering

        var title: String {
            switch self {
            case .waiting: return "Afventer dit valg"
            case .accepted: return "Accepteret — afventer udførelse"
            case .dismissed: return "Afvist"
            case .executed: return "Udført ændring"
            }
        }
    }
    var id = UUID()
    var title: String
    var detail: String
    /// Konkrete hændelser, forslaget bygger på (job-/kvitterings-id'er).
    var evidenceRefs: [String]
    /// Hvad der konkret foreslås ændret (fx en playbook-tekst eller en regel).
    var suggestedChange: String
    let createdAt: Date
    var state: State = .waiting
    /// Hvornår brugeren accepterede forslaget (sættes ved accept).
    var acceptedAt: Date?
    /// Kvittering for den faktiske udførelse. Uden den findes der ingen
    /// udført ændring — kun et accepteret forslag.
    var executionReceipt: String?
    var executedAt: Date?

    var isExecuted: Bool { state == .executed && executionReceipt != nil && executedAt != nil }
}

struct ClaudeProposalBook: Codable, Equatable {
    private(set) var proposals: [ClaudeImprovementProposal] = []
    var waiting: [ClaudeImprovementProposal] { proposals.filter { $0.state == .waiting }.sorted { $0.createdAt > $1.createdAt } }
    /// Accepterede forslag, der stadig venter på en faktisk udførelse.
    /// De vises adskilt og må aldrig fremstå som udførte ændringer.
    var acceptedPendingExecution: [ClaudeImprovementProposal] { proposals.filter { $0.state == .accepted }.sorted { ($0.acceptedAt ?? $0.createdAt) > ($1.acceptedAt ?? $1.createdAt) } }
    /// Kun forslag med registreret udførelse (kvittering + tidspunkt).
    var executedChanges: [ClaudeImprovementProposal] { proposals.filter { $0.isExecuted }.sorted { ($0.executedAt ?? .distantPast) > ($1.executedAt ?? .distantPast) } }

    mutating func add(_ proposal: ClaudeImprovementProposal) {
        // Samme bevisgrundlag giver ikke det samme forslag to gange —
        // uanset hvad der blev besluttet om det første. F078 (Plan 8):
        // Spærringen gjaldt før kun ventende forslag, så et afvist (eller
        // accepteret/udført) forslag kom igen ved næste analyse med
        // præcis samme grundlag — i strid med løftet i visningen om, at
        // et afvist forslag ikke kommer igen med samme grundlag. Nye
        // hændelser giver nye bevis-id'er og rammes ikke af spærringen.
        guard !proposals.contains(where: { $0.evidenceRefs == proposal.evidenceRefs && $0.title == proposal.title }) else { return }
        proposals.append(proposal)
        if proposals.count > 300 { proposals.removeFirst(proposals.count - 300) }
    }

    /// Afgør et ventende forslag (accepter/afvis). Accepterede forslag får
    /// et accepttidspunkt, men skifter IKKE til "udført" — det kræver en
    /// registreret udførelse via markExecuted. Afgjorte forslag kan ikke
    /// afgøres igen.
    mutating func setState(id: UUID, state: ClaudeImprovementProposal.State) {
        guard let index = proposals.firstIndex(where: { $0.id == id }),
              proposals[index].state == .waiting,
              state == .accepted || state == .dismissed else { return }
        proposals[index].state = state
        if state == .accepted { proposals[index].acceptedAt = .now }
    }

    /// Registrerer en faktisk udførelse af et accepteret forslag. Kræver
    /// en kvittering fra den udførende side; uden kvittering sker der
    /// intet. Lykkes kun fra tilstanden "accepteret" — et ventende,
    /// afvist eller allerede udført forslag kan ikke markeres udført.
    @discardableResult
    mutating func markExecuted(id: UUID, receipt: String, at date: Date = .now) -> Bool {
        let trimmed = receipt.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let index = proposals.firstIndex(where: { $0.id == id }),
              proposals[index].state == .accepted else { return false }
        proposals[index].state = .executed
        proposals[index].executionReceipt = trimmed
        proposals[index].executedAt = date
        return true
    }
}

enum ClaudeProposalStore {
    private static let store = ClaudeFileStore<ClaudeProposalBook>(fileName: "improvement-proposals.json")
    static func load() -> ClaudeProposalBook { store.load(default: ClaudeProposalBook()) }
    @discardableResult static func save(_ book: ClaudeProposalBook) -> Bool { store.save(book) }
}

/// Deterministiske forslag fra virkelige hændelser. Ingen model, intet gæt:
/// kun mønstre, der kan tælles i registrerede data.
enum ClaudeImprovementAnalyzer {
    /// Gentagne fejl på samme slags job → forslag om at se på fremgangsmåden.
    static func proposals(fromJobs jobs: [AssistantJobRecord], now: Date = .now) -> [ClaudeImprovementProposal] {
        let failed = jobs.filter { $0.state == .failed || $0.state == .stopped }
        let grouped = Dictionary(grouping: failed, by: \.title)
        return grouped.compactMap { title, group in
            guard group.count >= 2 else { return nil }
            return ClaudeImprovementProposal(
                title: "”\(title)” er gået galt \(group.count) gange",
                detail: "Flere job af samme slags er fejlet eller stoppet. Det kan tyde på, at fremgangsmåden — ikke tilfældigheder — er problemet.",
                evidenceRefs: group.map { "job:\($0.id.uuidString)" },
                suggestedChange: "Gennemgå playbooken for ”\(title)” og de fejlede jobs' beskeder, før næste forsøg.",
                createdAt: now)
        }
    }

    /// Afviste kontroller → forslaget er at stramme afleveringen, ikke kontrollen.
    static func proposals(fromVerifications book: ClaudeVerificationBook, now: Date = .now) -> [ClaudeImprovementProposal] {
        let rejected = book.verifications.filter { $0.outcome == .rejected }
        let grouped = Dictionary(grouping: rejected, by: \.taskTitle)
        return grouped.compactMap { title, group in
            guard !title.isEmpty else { return nil }
            return ClaudeImprovementProposal(
                title: "”\(title)” er sendt tilbage ved kontrol \(group.count) gang(e)",
                detail: "Kontrollen har afvist resultatet. Forslaget gælder afleveringen: hvad der skal tjekkes, før opgaven meldes færdig.",
                evidenceRefs: group.map { "kontrol:\($0.id.uuidString)" },
                suggestedChange: "Tilføj de afviste punkter som fast tjekliste, før ”\(title)” meldes færdig næste gang.",
                createdAt: now)
        }
    }
}

struct ClaudeImprovementInboxView: View {
    @State private var book = ClaudeProposalStore.load()
    @State private var ranAnalysis = false
    @State private var saveFailed = false
    @State private var decisionNote: String?
    /// Samme adgangsmønster som AssistantJobsView: den delte jobliste
    /// observeres, så analysen altid bruger jobbens virkelige tilstand.
    @ObservedObject private var jobCenter = AssistantJobs.shared

    var body: some View {
        List {
            Section("Sådan virker det") {
                Text("Systemet foreslår forbedringer ud fra virkelige hændelser — fx job, der fejler gentagne gange. Intet ændres, før du accepterer et forslag. Afviste forslag forsvinder og kommer ikke igen med samme grundlag.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Forslag og udførte ændringer holdes adskilt: Når du accepterer et forslag, er ændringen IKKE udført endnu. Den tæller først som en udført ændring, når den udførende side har registreret udførelsen med en kvittering — de to lister står hver for sig herunder.")
                    .font(.callout).foregroundStyle(.secondary)
                if let decisionNote {
                    Text(decisionNote)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Led efter forslag i registrerede hændelser", systemImage: "magnifyingglass") {
                    // Begge deterministiske analyser kører på virkelige,
                    // registrerede data: joblaget (AssistantJobs.shared —
                    // samme liste, som jobvisningen viser) og kontrollaget.
                    // Tilføjelse er dublet-spærret på bevisgrundlaget, så et
                    // dobbelttryk ikke kan oprette det samme forslag to gange.
                    var updated = book
                    for proposal in ClaudeImprovementAnalyzer.proposals(fromJobs: jobCenter.records) {
                        updated.add(proposal)
                    }
                    for proposal in ClaudeImprovementAnalyzer.proposals(fromVerifications: ClaudeVerificationStore.load()) {
                        updated.add(proposal)
                    }
                    book = updated
                    saveFailed = !ClaudeProposalStore.save(book)
                    ranAnalysis = true
                }
                if saveFailed {
                    Text("Forslagene kunne ikke gemmes på enheden. De gælder kun, til appen lukkes.")
                        .font(.caption).foregroundStyle(.orange)
                }
                if ranAnalysis {
                    Text("Gennemgangen er kørt. Nye forslag står herunder; var der ingen nye mønstre, er listen uændret.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.museRowSurface()
            Section("Forslag, der venter") {
                if book.waiting.isEmpty {
                    Text("Ingen forslag lige nu. Der foreslås kun noget, når registrerede hændelser viser et mønster.")
                        .foregroundStyle(.secondary)
                }
                ForEach(book.waiting) { proposal in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(proposal.title).font(.headline)
                        Text(proposal.detail).font(.callout)
                        Text("Forslag: \(proposal.suggestedChange)").font(.callout)
                        Text("Grundlag: \(proposal.evidenceRefs.joined(separator: ", "))")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Accepter forslag", systemImage: "checkmark") { decide(proposal, .accepted) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                            Button("Afvis", systemImage: "xmark") { decide(proposal, .dismissed) }
                                .buttonStyle(.bordered)
                                .controlSize(.large)
                        }
                        .font(.callout)
                    }
                    .padding(.vertical, 2)
                }
            }.museRowSurface()
            Section("Accepteret — afventer udførelse") {
                if book.acceptedPendingExecution.isEmpty {
                    Text("Ingen accepterede forslag venter på udførelse.")
                        .foregroundStyle(.secondary)
                }
                Text("Et accepteret forslag er ikke en udført ændring. Udførelsen sker på den udførende side (motoren) og registreres her med kvittering, når den faktisk er sket — den registrering er Codex' del og er ikke aktiv i denne visning endnu. Derfor kan et forslag blive stående her, selv om du har accepteret det.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(book.acceptedPendingExecution) { proposal in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(proposal.title).font(.headline)
                        Text(proposal.state.title)
                            .font(.caption).bold().foregroundStyle(.orange)
                        Text("Forslag: \(proposal.suggestedChange)").font(.callout)
                        if let acceptedAt = proposal.acceptedAt {
                            Text("Accepteret af dig: \(acceptedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Grundlag: \(proposal.evidenceRefs.joined(separator: ", "))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }.museRowSurface()
            Section("Udførte ændringer") {
                if book.executedChanges.isEmpty {
                    Text("Ingen udførte ændringer registreret endnu. En ændring står først her, når en udførelse er registreret med kvittering.")
                        .foregroundStyle(.secondary)
                }
                ForEach(book.executedChanges) { proposal in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(proposal.title).font(.headline)
                        Text(proposal.state.title)
                            .font(.caption).bold().foregroundStyle(.green)
                        Text("Ændring: \(proposal.suggestedChange)").font(.callout)
                        if let executedAt = proposal.executedAt {
                            Text("Udført: \(executedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let receipt = proposal.executionReceipt {
                            Text("Kvittering: \(receipt)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Forbedringsforslag")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { book = ClaudeProposalStore.load() }
    }

    private func decide(_ proposal: ClaudeImprovementProposal, _ state: ClaudeImprovementProposal.State) {
        book.setState(id: proposal.id, state: state)
        saveFailed = !ClaudeProposalStore.save(book)
        switch state {
        case .accepted:
            decisionNote = "”\(proposal.title)” er accepteret og gemt som ”accepteret — afventer udførelse”. Ændringen er IKKE udført endnu; den flytter først til ”Udførte ændringer”, når en udførelse er registreret med kvittering."
        case .dismissed:
            decisionNote = "”\(proposal.title)” er afvist. Det kommer ikke igen med samme grundlag."
        default:
            decisionNote = nil
        }
    }
}

// MARK: - Fn 17: Vedligeholdelseslog

/// Én gennemgang = én logpost: hvornår, hvad der blev set på, og hvad der
/// blev ændret eller foreslået. Intet sker i baggrunden uden en post her.
struct ClaudeMaintenanceRun: Codable, Equatable, Identifiable {
    var id = UUID()
    let ranAt: Date
    var inspected: [String]
    var changes: [String]
    var proposalsCreated: Int
}

struct ClaudeMaintenanceBook: Codable, Equatable {
    private(set) var runs: [ClaudeMaintenanceRun] = []
    mutating func add(_ run: ClaudeMaintenanceRun) {
        runs.append(run)
        if runs.count > 200 { runs.removeFirst(runs.count - 200) }
    }
}

enum ClaudeMaintenanceStore {
    private static let store = ClaudeFileStore<ClaudeMaintenanceBook>(fileName: "maintenance-log.json")
    static func load() -> ClaudeMaintenanceBook { store.load(default: ClaudeMaintenanceBook()) }
    @discardableResult static func save(_ book: ClaudeMaintenanceBook) -> Bool { store.save(book) }
}

/// Kører den deterministiske del af vedligeholdelsen med det samme og
/// logger den: rydder leveringsloggen for gamle poster og leder efter
/// forbedringsmønstre i kontrollaget og — via `jobProposals`, som kalderen
/// (en visning på hovedtråden) har beregnet fra joblagets virkelige liste —
/// i fejlede/stoppede job. Den planlagte baggrundskørsel
/// (BGProcessingTask) kræver projektopsætning og er specificeret til Codex.
enum ClaudeMaintenanceRunner {
    static func runNow(jobProposals: [ClaudeImprovementProposal] = []) -> ClaudeMaintenanceRun {
        var changes: [String] = []
        var deliveryLog = ClaudeDeliveryStore.load()
        let pruned = deliveryLog.prune()
        if pruned > 0 {
            ClaudeDeliveryStore.save(deliveryLog)
            changes.append("Fjernede \(pruned) gamle leveringsposter (ældre end 7 dage).")
        }
        var proposals = ClaudeProposalStore.load()
        let before = proposals.waiting.count
        for proposal in ClaudeImprovementAnalyzer.proposals(fromVerifications: ClaudeVerificationStore.load()) {
            proposals.add(proposal)
        }
        for proposal in jobProposals {
            proposals.add(proposal)
        }
        ClaudeProposalStore.save(proposals)
        let created = proposals.waiting.count - before
        if created > 0 { changes.append("Oprettede \(created) forbedringsforslag fra afviste kontroller og gentagne jobfejl.") }
        if changes.isEmpty { changes.append("Ingen ændringer — alt var allerede i orden.") }
        let run = ClaudeMaintenanceRun(
            ranAt: .now,
            inspected: ["Leveringslog (Fn 22)", "Kontrollaget (Fn 3)", "Joblaget (Fn 4)", "Forbedringsforslag (Fn 4)"],
            changes: changes, proposalsCreated: max(0, created))
        var book = ClaudeMaintenanceStore.load()
        book.add(run)
        ClaudeMaintenanceStore.save(book)
        return run
    }
}

struct ClaudeMaintenanceLogView: View {
    @State private var book = ClaudeMaintenanceStore.load()
    @State private var lastRun: ClaudeMaintenanceRun?
    @State private var lastManualRunAt: Date?
    @ObservedObject private var jobCenter = AssistantJobs.shared

    var body: some View {
        List {
            Section("Sådan virker det") {
                Text("Vedligeholdelsen holder øje med viste indlæg, kontroller, opgaver og forslag. Alt, den gør, skrives her — intet sker tavst. Den planlagte natlige kørsel kræver opsætning fra Codex; indtil da kan du køre den manuelt her.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Kør gennemgang nu", systemImage: "play.circle") {
                    // Dobbelttryk-vagt: En gennemgang, der lige er kørt,
                    // startes ikke igen med det samme — den ville kun
                    // skrive en dubletpost i loggen.
                    if let lastManualRunAt, Date.now.timeIntervalSince(lastManualRunAt) < 3 { return }
                    lastManualRunAt = .now
                    // Jobanalysen beregnes her i visningen (hovedtråden),
                    // hvor joblagets virkelige liste kan læses.
                    let jobProposals = ClaudeImprovementAnalyzer.proposals(fromJobs: jobCenter.records)
                    lastRun = ClaudeMaintenanceRunner.runNow(jobProposals: jobProposals)
                    book = ClaudeMaintenanceStore.load()
                }
                if let lastRun {
                    Text("Kørt \(lastRun.ranAt.formatted(date: .abbreviated, time: .shortened)): \(lastRun.changes.joined(separator: " "))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.museRowSurface()
            Section("Tidligere gennemgange") {
                if book.runs.isEmpty {
                    Text("Ingen gennemgange endnu.").foregroundStyle(.secondary)
                }
                ForEach(book.runs.sorted { $0.ranAt > $1.ranAt }) { run in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(run.ranAt.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                        Text("Set på: \(run.inspected.joined(separator: ", "))")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(run.changes, id: \.self) { change in
                            Text("• \(change)").font(.caption)
                        }
                        if run.proposalsCreated > 0 {
                            Text("\(run.proposalsCreated) nye forslag").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Vedligeholdelse")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { book = ClaudeMaintenanceStore.load() }
    }
}
