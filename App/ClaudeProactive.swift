import Foundation
import SwiftUI

// Fn 12: Proaktivitetsindstillinger — brugerens egen side.
// Fn 5: Forberedende proaktivitet — forberedte resultater, ikke kun meldinger.
//
// De eksisterende vagter (AssistantWatch) finder ændringer. Dette lag styrer,
// hvad der må meldes uopfordret, og rummer de færdige resultater, vagter og
// baggrundsarbejde forbereder, indtil brugeren siger ja eller nej. Selve
// forberedelsen (at lave udkastet) sker i motoren — se Codex-specen.

// MARK: - Fn 12: Indstillinger, alle vagter skal læse

/// Brugerens regler for uopfordret kontakt. Ingen vagt eller baggrundsopgave
/// må have skjulte undtagelser ud over disse værdier.
struct ClaudeProactivitySettings: Codable, Equatable {
    var unsolicitedEnabled = true
    var watchFindings = true
    var preparedDrafts = true
    var goalReminders = true
    var quietFromHour = 22
    var quietToHour = 7
    /// Handlinger, der altid kræver et eksplicit ja, uanset indstillinger.
    var alwaysAskBeforeSending = true
    var alwaysAskBeforeDeleting = true
    var alwaysAskBeforePaying = true

    func isQuiet(at date: Date = .now, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        if quietFromHour <= quietToHour { return hour >= quietFromHour && hour < quietToHour }
        return hour >= quietFromHour || hour < quietToHour
    }

    /// Må et uopfordret fund af denne slags leveres lige nu?
    func mayDeliver(kind: ClaudePreparedResult.Kind, at date: Date = .now) -> Bool {
        guard unsolicitedEnabled, !isQuiet(at: date) else { return false }
        switch kind {
        case .watchFinding: return watchFindings
        case .draft: return preparedDrafts
        case .goalReminder: return goalReminders
        case .maintenanceNote: return true
        }
    }
}

enum ClaudeProactivityStore {
    private static let store = ClaudeFileStore<ClaudeProactivitySettings>(fileName: "proactivity.json")
    static func load() -> ClaudeProactivitySettings { store.load(default: ClaudeProactivitySettings()) }
    @discardableResult static func save(_ settings: ClaudeProactivitySettings) -> Bool { store.save(settings) }
}

struct ClaudeProactivitySettingsView: View {
    @State private var settings = ClaudeProactivityStore.load()

    var body: some View {
        List {
            Section("Uopfordrede meldinger") {
                Toggle(isOn: $settings.unsolicitedEnabled) {
                    MuseControlLabel(title: "Tillad beskeder fra din AI", icon: "bell")
                }
                Toggle(isOn: $settings.watchFindings) {
                    MuseControlLabel(title: "Pris- og sideændringer", icon: "cart")
                }
                    .disabled(!settings.unsolicitedEnabled)
                Toggle(isOn: $settings.preparedDrafts) {
                    MuseControlLabel(title: "Udkast til godkendelse", icon: "tray.full")
                }
                    .disabled(!settings.unsolicitedEnabled)
                Toggle(isOn: $settings.goalReminders) {
                    MuseControlLabel(title: "Påmindelser om mål", icon: "pencil.line")
                }
                    .disabled(!settings.unsolicitedEnabled)
                Text("Ting, der ikke findes noget nyt om, meldes aldrig. Tavshed er standard.")
                    .font(.caption).foregroundStyle(.secondary)
            }.museRowSurface()
            Section("Stille timer") {
                Picker("Stille fra kl.", selection: $settings.quietFromHour) {
                    ForEach(0..<24, id: \.self) { hour in Text("\(hour):00").tag(hour) }
                }
                Picker("Stille til kl.", selection: $settings.quietToHour) {
                    ForEach(0..<24, id: \.self) { hour in Text("\(hour):00").tag(hour) }
                }
                Text("I de stille timer samles meldinger sammen og vises først bagefter.")
                    .font(.caption).foregroundStyle(.secondary)
            }.museRowSurface()
            Section("Kræv altid mit ja først") {
                Toggle("Før noget sendes på mine vegne", isOn: $settings.alwaysAskBeforeSending)
                Toggle("Før noget slettes", isOn: $settings.alwaysAskBeforeDeleting)
                Toggle("Før noget betales eller bestilles", isOn: $settings.alwaysAskBeforePaying)
                Text("Disse tre kan ikke omgås af vagter eller baggrundsarbejde.")
                    .font(.caption).foregroundStyle(.secondary)
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Proaktivitet")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings) { _, newValue in ClaudeProactivityStore.save(newValue) }
    }
}

// MARK: - Fn 5: Forberedte resultater

/// Den konkrete handling, et forberedt resultat handler om — som struktur,
/// ikke kun som tekst. Det er disse værdier, et "ja" binder sig til, og det
/// er dem, fingeraftrykket regnes over.
struct ClaudePreparedAction: Codable, Equatable {
    enum Kind: String, Codable {
        case sendMessage, deleteContent, placeOrder, openContent, other
        var title: String {
            switch self {
            case .sendMessage: return "Afsendelse"
            case .deleteContent: return "Sletning"
            case .placeOrder: return "Bestilling eller betaling"
            case .openContent: return "Åbning af indhold"
            case .other: return "Handling"
            }
        }
    }
    var kind: Kind
    /// Hvad der konkret sker ved et ja (fx "Send beskeden til Mette").
    var title: String
    /// Indholdet i korte træk (fx beskedens tekst eller varens navn).
    var contentSummary: String
    /// Modtagerens viste navn, hvis handlingen har en modtager.
    var recipientName: String?
    /// Stabil modtagerreference (fx kontakt- eller tråd-id), hvis den kendes.
    /// Fingeraftrykket bruger denne frem for navnet, når den findes.
    var recipientRef: String?
    var reviewDigest: String? = nil
}

/// En bot-identitet, som forslag og kontroller kan bindes til.
struct ClaudeBotIdentity: Equatable {
    let id: UUID
    let name: String
}

/// Hvem der er den aktive bot lige nu. Muse-laget kender den ikke selv:
/// Hubben åbnes uden bot-kontekst, så standardkilden svarer ærligt "ved
/// ikke". Chat/hub (Codex) skal levere en kilde, der kender den aktive bot,
/// før et ja kan gå igennem bottjekket.
protocol ClaudeCurrentBotProviding {
    var currentBot: ClaudeBotIdentity? { get }
}

struct ClaudeChatBotProvider: ClaudeCurrentBotProviding {
    let currentBot: ClaudeBotIdentity?
}

struct ClaudeUnknownCurrentBotProvider: ClaudeCurrentBotProviding {
    var currentBot: ClaudeBotIdentity? { nil }
}

/// Et færdigt stykke arbejde, der venter på brugerens ja/nej: et udkast,
/// en tjekket pris, en forberedt besked. Leveres gennem leveringsloggen
/// (Fn 22), så det samme resultat aldrig vises to gange.
///
/// Hvert resultat er bundet til: en bot (ejer), en tråd, en konkret
/// handling med værdier, en modtager, et udløbstidspunkt og sit unikke id.
/// Et fingeraftryk (SHA-256) over de bundne værdier gør det muligt at
/// opdage, hvis værdierne er ændret, efter resultatet blev oprettet.
struct ClaudePreparedResult: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case watchFinding, draft, goalReminder, maintenanceNote }
    /// accepted betyder her: Brugerens ja er registreret, og resultatet er
    /// afleveret til godkendelsesvejen. Det betyder IKKE, at handlingen er
    /// udført — det sker først i godkendelsesvejen.
    enum State: String, Codable { case waiting, accepted, dismissed }
    var id = UUID()
    let kind: Kind
    var title: String
    var body: String
    /// Vist titel på ja-knappen (spejler handlingens titel; feltet findes
    /// også i ældre gemte resultater uden struktureret handling).
    var actionTitle: String
    var sourceRef: String?
    let createdAt: Date
    var state: State = .waiting
    /// Ejerbotten. nil = ikke bundet (gælder alle resultater gemt før
    /// bindingen fandtes) — de kan ikke accepteres.
    var botID: UUID?
    var botName: String = "Ukendt bot"
    /// Tråden (samtale/session), resultatet hører til, hvis nogen.
    var threadRef: String?
    /// Den strukturerede handling. Kan være nil i ældre gemte resultater;
    /// ved indlæsning udledes den da af actionTitle/body, så visningen
    /// stadig kan vise præcist, hvad et ja ville gælde.
    var action: ClaudePreparedAction?
    /// Efter dette tidspunkt kan resultatet ikke længere accepteres.
    var expiresAt: Date
    /// Fingeraftryk over de bundne værdier ved oprettelsen.
    var fingerprint: String
    /// Kvittering fra godkendelsesvejen, når et ja er afleveret dertil.
    var handoffReceipt: String?
    var decidedAt: Date?

    static let defaultLifetime: TimeInterval = 24 * 3600

    init(kind: Kind, title: String, body: String, action: ClaudePreparedAction,
         botID: UUID?, botName: String, threadRef: String? = nil,
         sourceRef: String? = nil, createdAt: Date = .now,
         lifetime: TimeInterval = ClaudePreparedResult.defaultLifetime) {
        self.kind = kind
        self.title = title
        self.body = body
        self.actionTitle = action.title
        self.sourceRef = sourceRef
        self.createdAt = createdAt
        self.botID = botID
        self.botName = botName
        self.threadRef = threadRef
        self.action = action
        self.expiresAt = createdAt.addingTimeInterval(lifetime)
        self.fingerprint = Self.computeFingerprint(id: id, title: title, body: body,
            botID: botID, threadRef: threadRef, action: action, expiresAt: self.expiresAt)
    }

    /// Kanonisk fingeraftryk over præcis de værdier, et ja binder sig til:
    /// bot, tråd, handlingens type/titel/indhold, modtager og udløb.
    static func computeFingerprint(id: UUID, title: String, body: String, botID: UUID?, threadRef: String?,
                                   action: ClaudePreparedAction?, expiresAt: Date) -> String {
        let parts: [String?] = [id.uuidString, title, body, botID?.uuidString, threadRef, action?.kind.rawValue,
            action?.title, action?.contentSummary, action?.recipientRef, action?.recipientName, action?.reviewDigest,
            String(expiresAt.timeIntervalSinceReferenceDate.bitPattern)]
        return ClaudeHash.of(parts.map { value in
            guard let value else { return "-" }
            return String(value.utf8.count) + ":" + value
        }.joined())
    }

    /// Genberegner fingeraftrykket ud fra de værdier, der ligger i
    /// resultatet lige nu. Bruges til at opdage ændringer efter oprettelsen.
    var recomputedFingerprint: String {
        Self.computeFingerprint(id: id, title: title, body: body, botID: botID, threadRef: threadRef, action: action, expiresAt: expiresAt)
    }

    var isExpired: Bool { Date.now >= expiresAt }

    func isExpired(at now: Date) -> Bool { now >= expiresAt }

    var kindTitle: String {
        switch kind {
        case .watchFinding: return "Fund fra en vagt"
        case .draft: return "Forberedt udkast"
        case .goalReminder: return "Om dine mål"
        case .maintenanceNote: return "Fra nattens gennemgang"
        }
    }
}

extension ClaudePreparedResult {
    private enum CodingKeys: String, CodingKey {
        case id, kind, title, body, actionTitle, sourceRef, createdAt, state
        case botID, botName, threadRef, action, expiresAt, fingerprint, handoffReceipt, decidedAt
    }

    /// Bagudkompatibel indlæsning: Resultater gemt før bindingen fandtes,
    /// mangler de nye felter. De får ærlige standardværdier — ingen bot
    /// (kan derfor ikke accepteres), udløb 24 timer efter oprettelsen og
    /// et fingeraftryk regnet over de værdier, der faktisk findes.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(Kind.self, forKey: .kind)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        actionTitle = try container.decode(String.self, forKey: .actionTitle)
        sourceRef = try container.decodeIfPresent(String.self, forKey: .sourceRef)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        state = try container.decode(State.self, forKey: .state)
        botID = try container.decodeIfPresent(UUID.self, forKey: .botID)
        botName = try container.decodeIfPresent(String.self, forKey: .botName) ?? "Ukendt bot"
        threadRef = try container.decodeIfPresent(String.self, forKey: .threadRef)
        var decodedAction = try container.decodeIfPresent(ClaudePreparedAction.self, forKey: .action)
        if decodedAction == nil {
            decodedAction = ClaudePreparedAction(
                kind: .other, title: actionTitle, contentSummary: body,
                recipientName: nil, recipientRef: nil)
        }
        action = decodedAction
        expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
            ?? createdAt.addingTimeInterval(Self.defaultLifetime)
        fingerprint = try container.decodeIfPresent(String.self, forKey: .fingerprint)
            ?? ""
        handoffReceipt = try container.decodeIfPresent(String.self, forKey: .handoffReceipt)
        decidedAt = try container.decodeIfPresent(Date.self, forKey: .decidedAt)
    }
}

/// Hvorfor et ja er blokeret. Hver grund har en præcis dansk forklaring,
/// der kan vises, som den er.
enum ClaudeAcceptanceBlock: Equatable {
    case alreadyDecided
    case expired
    case notBoundToBot
    case currentBotUnknown
    case botMismatch(boundName: String, currentName: String)
    case dataChanged

    func explanation(for result: ClaudePreparedResult) -> String {
        switch self {
        case .alreadyDecided:
            return "”\(result.title)” er allerede afgjort og kan ikke accepteres igen."
        case .expired:
            return "”\(result.title)” udløb \(result.expiresAt.formatted(date: .abbreviated, time: .shortened)) og kan ikke længere accepteres. Bed om et nyt forberedt resultat i stedet."
        case .notBoundToBot:
            return "”\(result.title)” er ikke bundet til en bestemt bot (det er oprettet, før bindingen fandtes) og kan derfor ikke accepteres. Bed om et nyt forberedt resultat."
        case .currentBotUnknown:
            return "Det kan ikke afgøres herfra, hvilken bot der er aktiv lige nu, så et ja kan ikke kontrolleres mod forslagets bot (\(result.botName)). Åbn forslaget fra den bot, det tilhører — tilkoblingen af den aktive bot her er Codex' del og er ikke aktiv endnu. Intet er sendt eller udført."
        case .botMismatch(let boundName, let currentName):
            return "”\(result.title)” tilhører \(boundName), men den aktive bot er \(currentName). Skift til \(boundName) for at sige ja — et ja gives altid til den bot, forslaget tilhører. Intet er sendt eller udført."
        case .dataChanged:
            return "Indholdet i ”\(result.title)” er ændret, efter forslaget blev lavet (kontrolmærket stemmer ikke længere). Et ja ville gælde noget andet end det, der blev forberedt, så det er blokeret. Bed om et nyt forberedt resultat."
        }
    }
}

// MARK: - Grænseflade til godkendelsesvejen

/// Det, et ja afleverer til godkendelsesvejen: præcis de bundne værdier
/// plus fingeraftrykket, så godkendelsesvejen kan kontrollere dem mod de
/// levende data, før den viser sit eget godkendelseskort.
struct ClaudeApprovalRequest: Equatable {
    let title: String
    let body: String
    let resultID: UUID
    let botID: UUID
    let botName: String
    let threadRef: String?
    let action: ClaudePreparedAction
    let fingerprint: String
    let expiresAt: Date
}

enum ClaudeApprovalHandoff: Equatable {
    /// Forslaget er afleveret til godkendelsesvejen (kvittering vedlagt).
    /// Handlingen er stadig IKKE udført — den udføres først, når
    /// godkendelsen er gennemført i godkendelsesvejen.
    case handedOff(receipt: String)
    /// Godkendelsesvejen er ikke koblet på endnu.
    case unavailable(reason: String)
    /// Godkendelsesvejen afviste afleveringen.
    case refused(reason: String)
}

/// Den separate grænseflade mellem denne visning og appens eksisterende
/// godkendelsesvej. Visningen sender eller udfører ALDRIG selv noget —
/// den kan kun aflevere et forslag gennem denne protokol.
///
/// Designet spejler appens eksisterende godkendelsesvej i
/// AgentRemoteDesktop.swift: `RemoteDesktopSession.Proposal` binder en
/// godkendelse til konkrete værdier (handling, modtager, bilag) med et
/// udløb og en sessionsgeneration, og `decide(_:allow:)` afviser ved
/// udløb, generationsskift og værdiskift. Her er generationen erstattet
/// af bot-bindingen, og fingeraftrykket dækker værdierne. Codex kobler
/// protokollen på den rigtige godkendelsesvej (godkendelseskortet);
/// indtil da bruges `ClaudeUnavailableApprovalGateway`.
protocol ClaudeApprovalGateway {
    func handOff(_ request: ClaudeApprovalRequest) -> ClaudeApprovalHandoff
}

struct ClaudeChatReviewGateway: ClaudeApprovalGateway {
    let owner: UUID
    let session: UUID
    let open: (UUID, String) -> Bool

    func handOff(_ request: ClaudeApprovalRequest) -> ClaudeApprovalHandoff {
        guard request.botID == owner, request.threadRef == session.uuidString,
              request.expiresAt > Date.now, request.action.kind == .openContent,
              let raw = request.action.recipientRef, let turn = UUID(uuidString:raw),
              request.fingerprint == ClaudePreparedResult.computeFingerprint(id:request.resultID,title:request.title,body:request.body,
                botID:owner,threadRef:session.uuidString,action:request.action,expiresAt:request.expiresAt)
        else { return .refused(reason:"Forslaget er ændret, udløbet eller ikke en chatopgave.") }
        guard let digest = request.action.reviewDigest, !digest.isEmpty, open(turn,digest) else {
            return .refused(reason:"Opgaven er ændret, fjernet eller allerede afsluttet.")
        }
        return .handedOff(receipt:"chat/" + turn.uuidString)
    }
}

struct ClaudeUnavailableApprovalGateway: ClaudeApprovalGateway {
    func handOff(_ request: ClaudeApprovalRequest) -> ClaudeApprovalHandoff {
        .unavailable(reason:"Åbn forslaget i den samtale, hvor det blev gemt. Intet er udført.")
    }
}

struct ClaudePreparedBook: Codable, Equatable {
    private(set) var results: [ClaudePreparedResult] = []
    var waiting: [ClaudePreparedResult] { results.filter { $0.state == .waiting }.sorted { $0.createdAt > $1.createdAt } }

    mutating func add(_ result: ClaudePreparedResult) {
        guard !results.contains(where: { $0.id == result.id }) else { return }
        results.append(result)
        if results.count > 300 { results.removeFirst(results.count - 300) }
    }

    /// Kun ventende resultater kan afgøres. Et afgjort resultat kan ikke
    /// afgøres igen — det er låsen mod dobbelttryk på dataniveau.
    mutating func setState(id: UUID, state: ClaudePreparedResult.State) {
        guard let index = results.firstIndex(where: { $0.id == id }),
              results[index].state == .waiting else { return }
        results[index].state = state
        results[index].decidedAt = .now
    }

    /// Stemmer de lagrede værdier stadig med fingeraftrykket fra
    /// oprettelsen? Hvis ikke, er data ændret undervejs.
    func dataIntact(_ result: ClaudePreparedResult) -> Bool {
        result.recomputedFingerprint == result.fingerprint
    }

    /// Alle kontroller, et ja skal igennem, i fast rækkefølge. Returnerer
    /// den første blokering — eller nil, hvis ja'et må afleveres til
    /// godkendelsesvejen. currentBot er den aktive bot lige nu; nil
    /// betyder, at den ikke kendes herfra, og så blokeres der.
    func acceptanceBlock(for result: ClaudePreparedResult,
                         currentBot: ClaudeBotIdentity?,
                         now: Date = .now) -> ClaudeAcceptanceBlock? {
        let matches = results.filter { $0.id == result.id }
        guard matches.count == 1, let stored = matches.first, stored.state == .waiting else { return .alreadyDecided }
        guard result.state == .waiting else { return .alreadyDecided }
        if result.isExpired(at: now) { return .expired }
        guard let boundBotID = result.botID else { return .notBoundToBot }
        guard let currentBot else { return .currentBotUnknown }
        if boundBotID != currentBot.id {
            return .botMismatch(boundName: result.botName, currentName: currentBot.name)
        }
        if stored != result || !dataIntact(result) { return .dataChanged }
        return nil
    }

    /// Registrerer, at et ja er afleveret til godkendelsesvejen. Lykkes
    /// kun fra tilstanden "venter": Et andet kald (dobbelttryk, gentaget
    /// ja) returnerer false og ændrer intet — accept er idempotent.
    @discardableResult
    mutating func markHandedOff(id: UUID, receipt: String, at date: Date = .now) -> Bool {
        guard !receipt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let original = results.first(where: { $0.id == id }), dataIntact(original), !original.isExpired(at: date) else { return false }
        guard let index = results.firstIndex(where: { $0.id == id }),
              results[index].state == .waiting else { return false }
        results[index].state = .accepted
        results[index].handoffReceipt = receipt
        results[index].decidedAt = date
        return true
    }
}

enum ClaudePreparedStore {
    private static let store = ClaudeFileStore<ClaudePreparedBook>(fileName: "prepared-results.json")
    static func load() -> ClaudePreparedBook { store.load(default: ClaudePreparedBook()) }
    @discardableResult static func save(_ book: ClaudePreparedBook) -> Bool { store.save(book) }
}

/// Indbakken med forberedt arbejde. Visningen viser præcis, hvad et ja
/// gælder (bot, handling, indhold, modtager, udløb), kontrollerer ja'et
/// mod botskift, ændrede data, udløb og dobbelttryk — og udfører aldrig
/// selv noget: Et ja afleverer kun forslaget til godkendelsesvejen
/// gennem `ClaudeApprovalGateway`.
struct ClaudePreparedResultsView: View {
    @State private var book = ClaudePreparedStore.load()
    @State private var settings = ClaudeProactivityStore.load()
    @State private var decisionNote: String?
    @State private var handingOffID: UUID?
    /// Hvilken bot der er aktiv lige nu. Standard: ukendt (hubben kender
    /// ingen aktiv bot) — så blokeres et ja med forklaring i stedet for
    /// at gå igennem ukontrolleret. Codex leverer den rigtige kilde.
    var chatSession: UUID? = nil
    private var visibleResults: [ClaudePreparedResult] {
        guard let bot = currentBotProvider.currentBot else { return book.waiting.filter { $0.botID == nil } }
        return book.waiting.filter { $0.botID == bot.id && ($0.threadRef == nil || $0.threadRef.flatMap(UUID.init(uuidString:)) == chatSession && chatSession != nil) }
    }
    var currentBotProvider: ClaudeCurrentBotProviding = ClaudeUnknownCurrentBotProvider()
    /// Grænsefladen til godkendelsesvejen. Standard: den ærlige
    /// ikke-koblede grænseflade, indtil Codex kobler den rigtige på.
    var approvalGateway: ClaudeApprovalGateway = ClaudeUnavailableApprovalGateway()

    var body: some View {
        List {
            Section("Sådan virker det") {
                Label("Et ja sender forslaget til godkendelse. Intet sendes, slettes eller bestilles direkte her.", systemImage: "lock.shield")
                    .font(.callout)
                MusePanel("Hvad skal jeg tjekke?", icon: "list.bullet.clipboard") {
                    Text("Tjek bot, handling, indhold, modtager og udløbstid, før du svarer.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if !settings.unsolicitedEnabled {
                    Label("Uopfordrede meldinger er slået fra under Proaktivitet.", systemImage: "bell.slash")
                        .font(.caption).foregroundStyle(.orange)
                }
                if let decisionNote {
                    Text(decisionNote)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.museRowSurface()
            Section("Venter på dig") {
                if visibleResults.isEmpty {
                    Text(chatSession == nil ? "Find dine opgaver under Forberedt til dig i den enkelte chat." : "Der er ingen gemte opgaver i denne samtale.")
                        .foregroundStyle(.secondary)
                }
                ForEach(visibleResults) { result in
                    resultRow(result)
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Forberedt til dig")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            book = ClaudePreparedStore.load()
            settings = ClaudeProactivityStore.load()
        }
    }

    @ViewBuilder
    private func resultRow(_ result: ClaudePreparedResult) -> some View {
        let expired = result.isExpired
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(result.title).font(.headline)
                Spacer()
                Text(result.kindTitle).font(.caption).foregroundStyle(.secondary)
            }
            Text(result.body).font(.callout)
            if let source = result.sourceRef, !source.isEmpty {
                Text("Kilde: \(source)").font(.caption).foregroundStyle(.secondary)
            }
            // Præcis hvad et ja gælder — ingen generisk bekræftelse.
            VStack(alignment: .leading, spacing: 2) {
                Text("Et ja gælder præcis dette:").font(.caption).bold()
                Text("Bot: \(result.botName)").font(.caption)
                if let thread = result.threadRef, !thread.isEmpty {
                    Text("Tråd: \(thread)").font(.caption)
                }
                if let action = result.action {
                    Text("Handling: \(action.kind.title) — \(action.title)").font(.caption)
                    Text("Indhold: \(action.contentSummary)").font(.caption)
                    if let recipient = action.recipientName, !recipient.isEmpty {
                        Text("Modtager: \(recipient)").font(.caption)
                    }
                }
                Text("Kan accepteres til: \(result.expiresAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                Text("Kontrolmærke: \(String(result.fingerprint.prefix(8)))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .foregroundStyle(.secondary)
            .padding(.top, 2)
            Text(result.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption2).foregroundStyle(.secondary)
            if expired {
                Label("Udløbet — dette forslag kan ikke længere accepteres. Bed om et nyt forberedt resultat.", systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button(result.actionTitle, systemImage: "checkmark") { accept(result) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(expired || handingOffID != nil)
                Button("Nej tak", systemImage: "xmark") { dismiss(result) }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(handingOffID != nil)
            }
            .font(.callout)
        }
        .padding(.vertical, 2)
    }

    /// Et ja: Først alle blokeringstjek, så aflevering til
    /// godkendelsesvejen. Visningen udfører aldrig handlingen selv.
    private func accept(_ result: ClaudePreparedResult) {
        // Dobbelttryk-vagt på visningsniveau: Mens en aflevering er i
        // gang, kan intet andet ja starte. Datalaget har sin egen lås
        // (markHandedOff lykkes kun fra "venter").
        guard handingOffID == nil else { return }
        book = ClaudePreparedStore.load()
        guard visibleResults.contains(result) else {
            decisionNote = "Forslaget er ændret eller tilhører en anden samtale. Intet er sendt."
            return
        }
        if let block = book.acceptanceBlock(for: result, currentBot: currentBotProvider.currentBot) {
            decisionNote = block.explanation(for: result)
            return
        }
        guard let botID = result.botID, let action = result.action else {
            // Kan ikke ske: acceptanceBlock har allerede blokeret ved
            // manglende bot, og handlingen udledes ved indlæsning.
            decisionNote = "”\(result.title)” mangler de bundne værdier og kan ikke accepteres. Intet er sendt eller udført."
            return
        }
        handingOffID = result.id
        defer { handingOffID = nil }
        let request = ClaudeApprovalRequest(title: result.title, body: result.body,
            resultID: result.id, botID: botID, botName: result.botName,
            threadRef: result.threadRef, action: action,
            fingerprint: result.fingerprint, expiresAt: result.expiresAt)
        switch approvalGateway.handOff(request) {
        case .handedOff(let receipt):
            if book.markHandedOff(id: result.id, receipt: receipt) {
                let saved = ClaudePreparedStore.save(book)
                decisionNote = "”\(result.title)” er afleveret til godkendelsesvejen\(saved ? " og gemt" : ", men kunne ikke gemmes på enheden") (kvittering: \(receipt)). Handlingen er IKKE udført endnu — den udføres først, når godkendelsen er gennemført i godkendelsesvejen."
            } else {
                decisionNote = "”\(result.title)” var allerede afgjort, så det blev ikke afleveret igen. Intet er udført to gange."
            }
        case .unavailable(let reason):
            decisionNote = reason
        case .refused(let reason):
            decisionNote = "Godkendelsesvejen afviste ”\(result.title)”: \(reason) Intet er sendt eller udført, og forslaget venter stadig på dig."
        }
    }

    private func dismiss(_ result: ClaudePreparedResult) {
        book = ClaudePreparedStore.load()
        guard visibleResults.contains(result) else { decisionNote = "Forslaget er ikke længere aktuelt."; return }
        book.setState(id: result.id, state: .dismissed)
        let saved = ClaudePreparedStore.save(book)
        guard saved else { book = ClaudePreparedStore.load(); decisionNote = "Afvisningen kunne ikke gemmes."; return }
        decisionNote = "”\(result.title)” er afvist\(saved ? " og gemt" : ", men kunne ikke gemmes på enheden"). Det vises ikke igen."
    }
}
