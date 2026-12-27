import FadedAIPrivateWax
import SwiftUI

@MainActor enum OrdinaryAgentMemory {
    static let index = OrdinaryWaxLookup(root: URL.applicationSupportDirectory.appendingPathComponent("FadedAI/OrdinaryWax", isDirectory: true))
    /// Plan 5 (18F): threadID er valgfri, så eksisterende kald uden tråd
    /// opfører sig som før. Er tråden sat på pause via
    /// AgentMemory.ThreadPause, returneres tom kontekst — samme gren
    /// som når hukommelsen er slået helt fra for botten.
    static func context(botID: UUID, question: String, threadID: UUID? = nil) async -> AgentMemory.Context {
        if let threadID, AgentMemory.ThreadPause.isPaused(botID: botID, sessionID: threadID) {
            return .init(items: [])
        }
        let store = AgentMemory.Store(botID: botID)
        guard let snapshot = try? store.load(), snapshot.enabled else { return .init(items: []) }
        let candidates = AgentMemory.candidates(question, items: snapshot.items)
        guard !snapshot.items.isEmpty, !AgentMemory.words(question).isEmpty else { return .init(items: []) }
        do {
            let rows = snapshot.items.map { OrdinaryWaxLookup.Row(id: $0.id, text: $0.quote) }
            let query = AgentMemory.words(question).sorted().joined(separator: " ")
            let hits = try await index.search(query, botID: botID, rows: rows)
            try Task.checkCancellation()
            guard let current = try? store.load(), current.enabled else { return .init(items: []) }
            return AgentMemory.rankedContext(hits: hits, fallback: candidates, snapshot: snapshot, current: current)
        } catch {
            guard !Task.isCancelled, let current = try? store.load(), current.enabled else { return .init(items: []) }
            return AgentMemory.rankedContext(hits: [], fallback: candidates, snapshot: snapshot, current: current)
        }
    }
}

@MainActor struct AgentMemoryView: View {
    let bot: VillageBot
    var highlighted: [UUID] = []
    /// Plan 9 (F023): sessionsnøglen for den samtale, visningen er åbnet
    /// fra — kun chatkaldestedet (AgentPhoneChat) sætter den, med samme
    /// nøgle som afsendelsesvejen bruger til ThreadPause (bot.id). Uden
    /// den vises intet samtaleafsnit: fra botprofilen findes der ikke én
    /// bestemt tråd at vise tilstand for.
    var sessionID: UUID? = nil
    /// Plan 5 (18B): kaldes med punktets sourceTurnID, når brugeren vil
    /// åbne kilden i chatten. Kun kaldesteder, der faktisk sidder i en
    /// chat (AgentPhoneChat), sætter den; øvrige kaldesteder lader den
    /// være nil, og rækken viser da en tekst i stedet for en død knap.
    var onOpenSource: ((UUID) -> Void)? = nil
    @State private var snapshot = AgentMemory.Snapshot()
    @State private var preferences: [AgentChatPreferences.Entry] = []
    @State private var note = ""
    @State private var query = ""
    @Environment(\.dynamicTypeSize) private var memoryTypeSize
    @State private var addingNote = false
    @FocusState private var memoryInputFocused: Bool
    @State private var matches: [UUID]?
    @State private var busy = false
    @State private var notice: String?
    @State private var operation: Task<Void, Never>?
    @State private var pendingForgetItem: AgentMemory.Item?
    // Plan 9 (F034/F105): glem/eksportér sker fra valglister, hvor
    // brugeren først ser præcis hvilke egne punkter der rammes, kan
    // fravælge og kan annullere.
    @State private var showForgetSelection = false
    @State private var showExportSelection = false
    @State private var exportTempURL: URL?
    // Plan 5 (18C/18E): redigering af ét punkt ad gangen.
    @State private var editingItem: AgentMemory.Item?
    @State private var editedQuote = ""
    @State private var savingCorrection = false
    // Plan 9 (F024/F083): sidst gemte rettelse på et punkt, der stadig
    // findes. Fortryd gælder kun rettelser — aldrig glemte punkter:
    // slettede værdier bevares ikke i nogen fortrydelsescache (Plan 9 §5),
    // så den tidligere "Fortryd glem"-tilstand er fjernet.
    @State private var lastCorrection: Correction?
    @State private var threadPaused = false

    struct Correction {
        let itemID: UUID
        let previousQuote: String
        let correctedQuote: String
        let version: Int
    }
    @State private var sourceFilter: SourceFilter = .all
    // Plan 11 Chat (Hold D, H1/H8): den samlede flade viser alle tre
    // lagre for den valgte bot — private noter (lag 3) læses fra det
    // eksisterende AgentPrivateKnowledgeStore, og personlighed/
    // svarindstillinger (ét tonevalg) læses fra deres eksisterende lagre.
    @State private var knowledgeBook: AgentPrivateKnowledge.Book?
    @State private var knowledgeUnreadable = false
    @State private var personalitySettings = AgentPersonality.Settings()
    @State private var behaviorSettings = AgentBehaviorSettings()
    // Plan 11 Chat (Hold D, H8): ret/slet ét fast ønske ad gangen,
    // samme mønster som rettelse af et hukommelsespunkt ovenfor.
    @State private var editingWish: AgentChatPreferences.Entry?
    @State private var editedWishText = ""
    @State private var pendingForgetWish: AgentChatPreferences.Entry?
    @Environment(\.dismiss) private var dismiss

    /// Card 038 filtering is based only on the real `sourceTurnID` field:
    /// a saved note (permanent memory, `sourceTurnID == nil`) is kept apart
    /// from a message saved from a thread (`sourceTurnID != nil`). The model
    /// has no category field, so no other filter is offered.
    private enum SourceFilter: CaseIterable {
        case all, notes, messages
        var title: String {
            switch self {
            case .all: "Alle"
            case .notes: "Noter"
            case .messages: "Beskeder"
            }
        }
        func matches(_ item: AgentMemory.Item) -> Bool {
            switch self {
            case .all: true
            case .notes: item.sourceTurnID == nil
            case .messages: item.sourceTurnID != nil
            }
        }
    }

    private var store: AgentMemory.Store { .init(botID: bot.id) }
    private var shown: [AgentMemory.Item] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return snapshot.items.reversed().filter { item in
            guard sourceFilter.matches(item) else { return false }
            if let matches { return matches.contains(item.id) }
            // Live local text search while typing. Pressing "Søg i hukommelsen"
            // replaces this substring filter with the Wax search result above
            // (`matches != nil`), so semantic hits are never hidden by it.
            // Ekstra friktion (Runde B, område 18): søgningen rammer også
            // kildetitlen, så man kan finde punkter via "note"/"besked"
            // uden at åbne en ekstra menu.
            return trimmedQuery.isEmpty || item.quote.localizedStandardContains(trimmedQuery)
                || item.sourceTitle.localizedStandardContains(trimmedQuery)
        }
    }
    /// 18A (Runde B): tidslinje for den AKTIVE bot — punkterne grupperes
    /// pr. dag ud fra deres reelle gemt-tidspunkt (Item.saved), nyeste
    /// først. Listen kommer kun fra denne bots eget Store (botID: bot.id),
    /// så to bots med identisk tekst aldrig blandes sammen.
    private var dayGroups: [(day: Date, items: [AgentMemory.Item])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: shown) { calendar.startOfDay(for: $0.saved) }
        return grouped.map { (day: $0.key, items: $0.value) }.sorted { $0.day > $1.day }
    }
    /// Tværgående prøve (18): en fremhævet kilde, der ikke længere findes
    /// hos denne bot (fx slettet hos bot A), vises som utilgængelig i
    /// stedet for at blive vist som indhold hos en anden bot.
    private var missingHighlights: [UUID] {
        highlighted.filter { id in !snapshot.items.contains(where: { $0.id == id }) }
    }
    /// 18B + selvgennemgang S17 + Plan 9 (F031): logikken bor nu i
    /// AgentMemory.whySaved, så forklaringsvisningen i chatten bruger
    /// præcis samme tekst. Se dokumentationen dér.
    private func whySaved(_ item: AgentMemory.Item) -> String {
        AgentMemory.whySaved(item)
    }
    /// Plan 9 (F026/F031): ældre punkter (over 90 dage) samles til
    /// gennemgang. De slettes aldrig automatisk — afsnittet gør dem kun
    /// synlige, så brugeren selv kan rette eller glemme dem i listen.
    private var oldItems: [AgentMemory.Item] {
        let threshold = Calendar.current.date(byAdding: .day, value: -90, to: .now) ?? .now
        return snapshot.items.filter { ($0.modified ?? $0.saved) < threshold }.sorted { $0.saved < $1.saved }
    }
    private var isFiltering: Bool {
        sourceFilter != .all || matches != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var memoryEditor: some View {
        let layout = memoryTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        return VStack(alignment: .leading, spacing: 10) {
            layout {
                Button {
                    addingNote = false
                    memoryInputFocused = true
                } label: {
                    LumiStudioTile(title: "Find i hukommelsen", symbol: "magnifyingglass", picture: MuseTool.lofi.artwork,
                                   selected: !addingNote)
                }.buttonStyle(MusePress())
                Button {
                    addingNote = true
                    memoryInputFocused = true
                } label: {
                    LumiStudioTile(title: "Gem en note", symbol: "note.text", picture: MuseTool.feather.artwork,
                                   selected: addingNote)
                }.buttonStyle(MusePress())
            }
            if addingNote {
                TextField("Det vil jeg have, at du husker…", text: $note, axis: .vertical)
                    .lineLimit(2...5).textFieldStyle(.fadedTask).focused($memoryInputFocused)
                Button("Gem min note", systemImage: "brain") {
                    do {
                        try store.remember(note.trimmingCharacters(in: .whitespacesAndNewlines), sourceTurnID: nil, origin: .note)
                        note = ""
                        memoryInputFocused = false
                        load()
                    } catch { notice = error.localizedDescription }
                }.buttonStyle(.borderless).frame(minHeight: 44)
                .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || note.count > 1_200)
                if !query.isEmpty {
                    Button("Ryd søgefilter", systemImage: "xmark.circle") { query = ""; matches = nil }
                        .buttonStyle(.borderless).frame(minHeight: 44)
                }
            } else {
                TextField("Find et gemt udsagn", text: $query).textFieldStyle(.fadedTask)
                    .focused($memoryInputFocused).onChange(of: query) { _, _ in matches = nil }
                    .submitLabel(.search).onSubmit { if !query.isEmpty && !busy { search() } }
                Button("Søg i hukommelsen", systemImage: "magnifyingglass") { search() }
                    .buttonStyle(.borderless).frame(minHeight: 44).disabled(query.isEmpty || busy)
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Brug mine gemte kilder i chatten", isOn: Binding(get: { snapshot.enabled }, set: { var next = snapshot; next.enabled = $0; save(next) }))
                    memoryEditor
                    DisclosureGroup("Hvad husker \(bot.name)?") {
                        Text("Gem noget, du vil slippe for at gentage. Du kan se og slette hvert punkt, og de følger agenten, når du skifter model. Faste ønsker, fx sprog, bevares i agentens profil.").font(.footnote).foregroundStyle(.secondary)
                    }
                    // Plan 11 Chat (Hold D, H1): denne flade er nu det
                    // ENE sted, hvor alt om botten er samlet.
                    Text("Her er alt samlet for \(bot.name): gemte punkter, faste ønsker, private noter og ét fælles tonevalg. Punkter og noter gælder kun denne bot; fælles ønsker er markeret nedenfor.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if busy { ProgressView("Søger lokalt…") }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                    // Plan 9 (F024/F083): fortryd en rettelse, mens
                    // visningen er åben — kun hvis punktet stadig findes
                    // og ikke er ændret siden rettelsen. Gælder aldrig
                    // glemte punkter (Plan 9 §5).
                    if let correction = lastCorrection {
                        Button("Fortryd rettelse", systemImage: "arrow.uturn.backward") {
                            undoCorrection(correction)
                        }.frame(minHeight: 44)
                    }
                    Button("Ryd kun søgehjælpen", systemImage: "arrow.clockwise") { Task { do { try await OrdinaryAgentMemory.index.clear(botID: bot.id); notice = "Søgehjælpen er ryddet. Dine gemte punkter er bevaret." } catch { notice = error.localizedDescription } } }.frame(minHeight: 44)
                }.museRowSurface()
                // Plan 9 (F023): trådlaget gjort synligt samme sted som
                // bottens punkter og profilens ønsker. Vises kun, når
                // visningen er åbnet fra chatten (sessionID sat) — og
                // bruger samme ThreadPause-tilstand som afsendelsesvejen.
                if let sessionID {
                    Section("Denne samtale") {
                        Toggle("Brug hukommelse i denne samtale", isOn: Binding(
                            get: { !threadPaused },
                            set: { enabled in
                                threadPaused = !enabled
                                AgentMemory.ThreadPause.setPaused(!enabled, botID: bot.id, sessionID: sessionID)
                            }))
                        Text(threadPaused
                            ? "Hukommelsen er på pause i denne samtale. Dine gemte punkter slettes ikke — de bruges bare ikke her, før du slår det til igen."
                            : "Punkter fra denne samtale er dem, der står som “Fra en tråd” i listen nedenfor. Sæt på pause, hvis \(bot.name) ikke må bruge hukommelsen netop her.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.museRowSurface()
                }
                // Plan 9 (F026/F031): ældre oplysninger til gennemgang.
                // Ingen automatisk sletning og ingen gættet
                // sikkerhedsprocent — kun dato og brugerens eget valg.
                if !oldItems.isEmpty {
                    Section("Ældre oplysninger · \(oldItems.count)") {
                        Text("Disse punkter er over 90 dage gamle. De slettes aldrig automatisk. Gennemgå dem, og glem dem, du ikke længere vil have — eller ret dem i listen nedenfor.")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(oldItems) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.quote).lineLimit(3)
                                Text("Gemt " + item.saved.formatted(date: .abbreviated, time: .omitted) + " · " + item.sourceTitle)
                                    .font(.caption).foregroundStyle(.secondary)
                                Button("Glem dette", systemImage: "trash", role: .destructive) { pendingForgetItem = item }.frame(minHeight: 44)
                            }
                        }
                    }.museRowSurface()
                }
                Section("Gemte kilder · \(snapshot.items.count)") {
                    Picker("Kilde", selection: $sourceFilter) {
                        ForEach(SourceFilter.allCases, id: \.self) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Filtrér gemte kilder efter kilde")
                    if shown.isEmpty { Text(isFiltering ? "Ingen matchende kilder." : "Tryk og hold på din besked i chatten og vælg Husk det, jeg skrev, eller gem en note her.") }
                    // Tværgående prøve (18): slettede fremhævede kilder
                    // meldes utilgængelige — de vises aldrig som indhold.
                    ForEach(missingHighlights, id: \.self) { _ in
                        Label("En kilde er slettet og ikke længere tilgængelig.", systemImage: "eye.slash")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    // 18A: tidslinje pr. dag for denne bot.
                    ForEach(dayGroups, id: \.day) { group in
                        Text(group.day.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption.bold()).foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.items) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                if highlighted.contains(item.id) { Label("Tilgængelig hukommelseskilde", systemImage: "quote.bubble").font(.caption).foregroundStyle(.mint) }
                                Text(item.quote).textSelection(.enabled)
                                Text((item.sourceTurnID == nil ? "Permanent hukommelse" : "Fra en tråd") + " · " + item.sourceTitle + " · " + item.saved.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                // 18B: forklaring + kilde.
                                DisclosureGroup("Hvorfor husker du det?") {
                                    Text(whySaved(item)).font(.caption).foregroundStyle(.secondary)
                                    if let trace = item.provenance, trace.itemID == item.id {
                                        ForEach(Array(trace.history.enumerated()), id: \.offset) { _, event in
                                            Text(event).font(.caption)
                                        }
                                    }
                                }
                                // Plan 5 (18B): kilden kan åbnes i chatten,
                                // når kaldestedet har sat onOpenSource (kun
                                // chatkonteksten). Ellers vises en tekst —
                                // aldrig en knap uden virkning.
                                if let sourceTurnID = item.sourceTurnID {
                                    if let onOpenSource {
                                        Button("Åbn i chatten", systemImage: "bubble.left") { onOpenSource(sourceTurnID) }.frame(minHeight: 44)
                                    } else {
                                        Text("Kilden kan åbnes fra chatten.").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                // Plan 5 (18C/18E): ret punktet på stedet.
                                // Store.update bevarer id, sourceTurnID og
                                // gemt-tidspunkt; kun teksten ændres.
                                if editingItem?.id == item.id {
                                    // Plan 9 (F024/F082): før og efter vises
                                    // side om side, før der gemmes. "Før" er
                                    // den version, brugeren åbnede.
                                    Text("Før: \(item.quote)").font(.caption).foregroundStyle(.secondary)
                                    TextField("Efter: ret det gemte punkt", text: $editedQuote, axis: .vertical).lineLimit(2...5)
                                        .accessibilityLabel("Efter: ret det gemte punkt")
                                    HStack {
                                        Button("Gem rettelse", systemImage: "checkmark") {
                                            saveCorrection()
                                        }.frame(minHeight: 44)
                                            .disabled(savingCorrection || editedQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || editedQuote.count > 1_200)
                                        Button("Annuller", role: .cancel) { editingItem = nil }.frame(minHeight: 44)
                                    }
                                } else {
                                    HStack {
                                        Button("Ret", systemImage: "pencil") { editingItem = item; editedQuote = item.quote }.frame(minHeight: 44)
                                        Button("Glem dette", systemImage: "trash", role: .destructive) { pendingForgetItem = item }.frame(minHeight: 44)
                                    }
                                }
                            }
                        }
                    }
                }.museRowSurface()
                // Plan 11 Chat (Hold D, H8): faste ønsker (lag 2) kan nu
                // rettes og slettes HER — før var de kun tekst.
                // Ret/slet går gennem de eksisterende
                // AgentChatPreferences.replace/remove, som rammer præcis
                // det lager, ønsket kom fra (denne bot eller fælles).
                Section("Faste ønsker · \(preferences.count)") {
                    if preferences.isEmpty {
                        Text("Ingen faste ønsker endnu. Skriv ‘husk at …’ i chatten, så gemmes ønsket her.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("Ønsker til \(bot.name) gælder kun her. Fælles ønsker gælder alle dine agenter — retter eller sletter du et fælles ønske, ændres det for dem alle.")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(preferences, id: \.self) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.value).textSelection(.enabled)
                            Text(entry.bot == nil ? "Fælles ønske" : "Ønske til \(bot.name)").font(.caption).foregroundStyle(.secondary)
                            if editingWish == entry {
                                TextField("Ret ønsket", text: $editedWishText, axis: .vertical).lineLimit(2...4)
                                    .accessibilityLabel("Ret ønsket")
                                HStack {
                                    Button("Gem rettelse", systemImage: "checkmark") { saveWishCorrection() }.frame(minHeight: 44)
                                        .disabled(editedWishText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || editedWishText.count > 240)
                                    Button("Annuller", role: .cancel) { editingWish = nil }.frame(minHeight: 44)
                                }
                            } else {
                                HStack {
                                    Button("Ret", systemImage: "pencil") { editingWish = entry; editedWishText = entry.value }.frame(minHeight: 44)
                                    Button("Slet ønsket", systemImage: "trash", role: .destructive) { pendingForgetWish = entry }.frame(minHeight: 44)
                                }
                            }
                        }
                    }
                }.museRowSurface()
                // Plan 11 Chat (Hold D, H4/H6): PERSONLIGHED SOM ÉT.
                // Denne tonevælger er det eneste tonevalg: det skrives
                // igennem til både personlighedsstilen og
                // svarindstillingernes tone (AgentPersonality.saveStyle),
                // så de ikke kan modsige hinanden i prompten.
                Section("Tone og stil for \(bot.name)") {
                    Picker("Tone", selection: toneBinding) {
                        ForEach(AgentPersonality.Style.allCases) { style in Text(style.rawValue).tag(style) }
                    }
                    if toneMismatch {
                        Text("Tone og svarindstillinger sagde ikke det samme. Vælg tonen her, så gælder det samme begge steder.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Text("Dette er det eneste tonevalg. Det gemmes både som \(bot.name)s personlighedsstil og som tone i svarindstillingerne, så de ikke kan sige hver sin ting i samme svar.")
                        .font(.footnote).foregroundStyle(.secondary)
                    TextField("Dine ønsker til måden at tale på", text: $personalitySettings.detail, axis: .vertical).lineLimit(3...7)
                        .onChange(of: personalitySettings.detail) { _, _ in savePersonalitySettings() }
                    Text("Fx ‘Svar kort og sig din mening.’").font(.caption).foregroundStyle(.secondary)
                    Toggle("Vis en genvej til sidste samtaleemne", isOn: followUpBinding)
                    // H6, ærligt: followUp har ingen effekt på prompten.
                    Text("Genvejen ændrer ikke, hvad \(bot.name) svarer. Den viser kun en knap over skrivefeltet i chatten, så du kan fortsætte sidste emne.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Svarlængde, initiativ og ‘kontrollér arbejdet’ styres stadig for sig under Tilpas agent. De handler om noget andet end tone og er ikke flyttet.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.museRowSurface()
                // Plan 11 Chat (Hold D, H1/H5): privat viden (lag 3) —
                // kun titler og nøgleord her; redigering sker i den
                // eksisterende AgentPrivateKnowledgeView (genbrug).
                Section("Privat viden til \(bot.name)") {
                    Text("Noter bruges i privat chat på iPhone og i almindelig chat på iPhone, når et nøgleord matcher. De sendes ikke til PC eller AI på nettet.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if knowledgeUnreadable {
                        Text("Noterne kunne ikke læses her. Åbn dem via knappen nedenfor for at se dem.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let knowledgeBook {
                        if knowledgeBook.entries.isEmpty {
                            Text("Ingen noter endnu.").font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(knowledgeBook.entries) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title)
                                Text(entry.enabled ? entry.keywords : "Slået fra")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    MuseRoute("Åbn og ret noterne", icon: "books.vertical") { AgentPrivateKnowledgeView(bot: bot) }
                }.museRowSurface()
                if !snapshot.items.isEmpty {
                    Section {
                        // Plan 9 (F105): eksportér kun egne valgte
                        // punkter via den eksisterende deling.
                        Button("Eksportér punkter …", systemImage: "square.and.arrow.up") { showExportSelection = true }.frame(minHeight: 44)
                        // Plan 9 (F034): glem fra en valgliste — først
                        // overblik over præcis hvilke punkter der rammes,
                        // med fravalg og annullering før bekræftelse.
                        Button("Glem valgte punkter …", systemImage: "trash", role: .destructive) { showForgetSelection = true }.frame(minHeight: 44)
                    }.museRowSurface()
                }
            }.musePageSurface().navigationTitle("Hvad ved min bot om mig?").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Luk") { operation?.cancel(); dismiss() } }.onAppear(perform: load).onDisappear { operation?.cancel() }
                .onChange(of: sourceFilter) { _, newValue in UserDefaults.standard.set(newValue.title, forKey: sourceFilterKey) }
                .onChange(of: query) { _, newValue in UserDefaults.standard.set(newValue, forKey: queryKey) }
                .confirmationDialog("Glem denne kilde?", isPresented: Binding(
                    get: { pendingForgetItem != nil }, set: { if !$0 { pendingForgetItem = nil } }
                ), presenting: pendingForgetItem) { item in
                    Button("Glem kilden", role: .destructive) {
                        forgetItems([item.id]); pendingForgetItem = nil
                        // Plan 9 §5: den slettede værdi bevares ingen
                        // steder — heller ikke i en fortrydelsescache.
                        // En åben rettelse eller fortryd-rettelse på
                        // samme punkt ryddes, så intet kan genopstå.
                        if editingItem?.id == item.id { editingItem = nil }
                        if lastCorrection?.itemID == item.id { lastCorrection = nil }
                        notice = "Punktet er glemt for \(bot.name). Din oprindelige besked i samtalen er ikke slettet."
                    }
                    Button("Behold", role: .cancel) { pendingForgetItem = nil }
                } message: { item in
                    Text("“\(String(item.quote.prefix(120)))” fjernes fra \(bot.name)s hukommelse. Handlingen kan ikke fortrydes.")
                }
                // Plan 11 Chat (Hold D, H8): slet ét fast ønske — kun
                // det lager, ønsket tilhører (denne bot eller fælles).
                .confirmationDialog("Slet dette ønske?", isPresented: Binding(
                    get: { pendingForgetWish != nil }, set: { if !$0 { pendingForgetWish = nil } }
                ), presenting: pendingForgetWish) { entry in
                    Button("Slet ønsket", role: .destructive) {
                        AgentChatPreferences.remove(entry)
                        if editingWish == entry { editingWish = nil }
                        pendingForgetWish = nil
                        load()
                        notice = entry.bot == nil ? "Det fælles ønske er slettet for alle dine agenter." : "Ønsket er slettet for \(bot.name)."
                    }
                    Button("Behold", role: .cancel) { pendingForgetWish = nil }
                } message: { entry in
                    Text(entry.bot == nil
                        ? "“\(entry.value)” er et fælles ønske og fjernes for alle dine agenter."
                        : "“\(entry.value)” fjernes fra \(bot.name)s faste ønsker.")
                }
                // Plan 9 (F034/F105): valgliste til glem — kun denne bots
                // egne punkter; sletningen sker i forgetItems nedenfor.
                .sheet(isPresented: $showForgetSelection) {
                    AgentMemoryForgetSheet(botName: bot.name, items: snapshot.items) { ids in
                        forgetItems(ids)
                    }
                }
                // Plan 9 (F105): valgliste til eksport. Den midlertidige
                // eksportfil slettes, når arket lukkes.
                .sheet(isPresented: $showExportSelection, onDismiss: {
                    if let exportTempURL {
                        try? FileManager.default.removeItem(at: exportTempURL)
                        self.exportTempURL = nil
                    }
                }) {
                    AgentMemoryExportSheet(botName: bot.name, items: snapshot.items) { url in
                        exportTempURL = url
                    }
                }
        }
    }
    // QoL 18.3 + 18.4: kilde-filter og søgetekst huskes pr. bot i
    // UserDefaults, så visningen åbner, som brugeren forlod den.
    private var sourceFilterKey: String { "agentMemory.sourceFilter." + bot.id.uuidString.lowercased() }
    private var queryKey: String { "agentMemory.query." + bot.id.uuidString.lowercased() }
    /// Plan 11 Chat (Hold D, H4): er de to systemers tonevalg uenige
    /// lige nu? Vises ærligt i toneafsnittet, til brugeren vælger her.
    private var toneMismatch: Bool {
        AgentPersonality.behaviorTone(for: personalitySettings.style) != behaviorSettings.tone
    }
    /// Det ENE tonevalg: sætter personlighedsstilen og skriver den
    /// igennem til svarindstillingernes tone i samme handling.
    private var toneBinding: Binding<AgentPersonality.Style> {
        Binding(get: { personalitySettings.style }, set: { style in
            do {
                try AgentPersonality.saveStyle(style, bot: bot.id)
                personalitySettings = AgentPersonality.load(bot.id)
                behaviorSettings = AgentBehaviorSettings.load(bot.id)
                notice = nil
            } catch { notice = "Tonevalget kunne ikke gemmes begge steder. Intet er ændret i listen her — prøv igen."; load() }
        })
    }
    private var followUpBinding: Binding<Bool> {
        Binding(get: { personalitySettings.followUp }, set: { enabled in
            personalitySettings.followUp = enabled
            savePersonalitySettings()
        })
    }
    /// Gemmer personlighedsindstillingerne (fritekst + followUp) i
    /// deres eksisterende lager, med den stil der allerede står i
    /// dem. Selve tonevalget ændres kun gennem toneBinding/saveStyle,
    /// som også skriver svarindstillingernes tone.
    private func savePersonalitySettings() {
        do { try AgentPersonality.save(personalitySettings, bot: bot.id); notice = nil }
        catch { notice = "Dine ønsker til stilen kunne ikke gemmes." }
    }
    /// Plan 11 Chat (Hold D, H8): ret ét fast ønske via den
    /// eksisterende AgentChatPreferences.replace. Den afviser selv
    /// tomme/for lange/følsomme tekster og ønsker, der ikke længere
    /// findes — så meldes der ærligt ud, og listen genindlæses.
    private func saveWishCorrection() {
        guard let entry = editingWish else { return }
        let text = editedWishText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 240 else { return }
        if AgentChatPreferences.replace(entry, with: text) {
            editingWish = nil
            load()
            notice = entry.bot == nil ? "Det fælles ønske er rettet for alle dine agenter." : "Ønsket er rettet for \(bot.name)."
        } else {
            load()
            notice = "Ønsket kunne ikke rettes — det findes måske ikke længere, eller teksten er for lang. Listen er genindlæst."
        }
    }
    private func load() {
        do {
            snapshot = try store.load(); preferences = AgentChatPreferences.entries(for: bot.id)
            // Plan 11 Chat (Hold D): de øvrige lagre i den samlede flade.
            personalitySettings = AgentPersonality.load(bot.id)
            behaviorSettings = AgentBehaviorSettings.load(bot.id)
            do {
                knowledgeBook = try AgentPrivateKnowledgeStore(owner: bot.id).read()
                knowledgeUnreadable = false
            } catch { knowledgeBook = nil; knowledgeUnreadable = true }
            if let sessionID { threadPaused = AgentMemory.ThreadPause.isPaused(botID: bot.id, sessionID: sessionID) }
            if let storedFilter = UserDefaults.standard.string(forKey: sourceFilterKey) {
                sourceFilter = SourceFilter.allCases.first(where: { $0.title == storedFilter }) ?? .all
            }
            if let storedQuery = UserDefaults.standard.string(forKey: queryKey) { query = storedQuery }
        } catch { notice = error.localizedDescription }
    }
    @discardableResult private func save(_ next: AgentMemory.Snapshot, clearIndex: Bool = false) -> Bool {
        do {
            guard try store.load() == snapshot else {
                load()
                notice = "Hukommelsen er ændret. Tjek listen igen, før du fortsætter."
                return false
            }
            try store.save(next); snapshot = next; matches = nil
            if clearIndex { Task { do { try await OrdinaryAgentMemory.index.clear(botID: bot.id) } catch { notice = "Punktet er glemt, men søgecachen kunne ikke ryddes endnu. Prøv igen." } } }
        return true
        } catch { notice = error.localizedDescription; load(); return false }
    }
    /// Plan 9 (F024/F082/F083): gem en rettelse med versionskontrol.
    /// Ændringen er bundet til denne bots eget lager og til præcis den
    /// version, brugeren åbnede (editingItem). Er punktet ændret siden
    /// åbningen, afvises gemningen, listen genindlæses, og brugeren skal
    /// vælge igen — intet overskrives tavst. Rettelsen sker på stedet
    /// via Store.update, så der aldrig opstår en ekstra aktiv dublet.
    /// Bemærk: AgentMemory.Item har intet versionsfelt; sammenligningen
    /// af tekst er den stærkeste kontrol, app-laget kan lave — reel
    /// versionsstøtte er beskrevet i KONTRAKTER.md.
    private func saveCorrection() {
        guard let opened = editingItem, !savingCorrection else { return }
        let newQuote = editedQuote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newQuote.isEmpty, newQuote.count <= 1_200 else { return }
        guard newQuote != opened.quote else {
            editingItem = nil
            notice = "Teksten er uændret — intet blev gemt."
            return
        }
        savingCorrection = true
        defer { savingCorrection = false }
        guard let fresh = try? store.load() else {
            notice = "Hukommelsen kunne ikke læses. Intet er ændret."
            return
        }
        guard let current = fresh.items.first(where: { $0.id == opened.id }) else {
            snapshot = fresh
            editingItem = nil
            notice = "Punktet findes ikke længere hos \(bot.name). Listen er genindlæst."
            return
        }
        guard current == opened else {
            snapshot = fresh
            editingItem = nil
            notice = "Punktet er ændret, siden du åbnede det. Det er genindlæst — gennemgå det og vælg igen."
            return
        }
        do {
            let updated = try store.update(opened.id, quote: newQuote, expectedVersion: opened.version)
            lastCorrection = Correction(itemID: opened.id, previousQuote: opened.quote, correctedQuote: newQuote, version: updated.version)
            editingItem = nil
            load()
            notice = "Punktet er rettet for \(bot.name)."
        } catch { notice = error.localizedDescription }
    }

    /// Plan 9 (F083): rul en rettelse tilbage. Kun muligt, mens punktet
    /// stadig har præcis den rettede værdi — er det ændret siden, eller
    /// findes det ikke længere, afvises fortrydelsen ærligt.
    private func undoCorrection(_ correction: Correction) {
        guard let fresh = try? store.load(),
              let current = fresh.items.first(where: { $0.id == correction.itemID }) else {
            lastCorrection = nil
            notice = "Kan ikke fortryde: punktet findes ikke længere hos \(bot.name)."
            return
        }
        guard current.quote == correction.correctedQuote, current.version == correction.version else {
            lastCorrection = nil
            load()
            notice = "Kan ikke fortryde: punktet er ændret siden rettelsen."
            return
        }
        do {
            try store.update(correction.itemID, quote: correction.previousQuote, expectedVersion: correction.version)
            lastCorrection = nil
            load()
            notice = "Rettelsen er fortrudt for \(bot.name)."
        } catch { notice = error.localizedDescription }
    }

    /// Plan 9 (F034): glem de valgte punkter fra valglisten. Kun denne
    /// bots egne punkter i dens eget lager rammes — aldrig en anden bot,
    /// fælles filer eller de oprindelige samtaler. Slettede værdier
    /// bevares hverken i log eller fortrydelsescache.
    private func forgetItems(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        var next = snapshot
        next.items.removeAll { ids.contains($0.id) }
        guard save(next, clearIndex: true) else { return }
        if let editingItem, ids.contains(editingItem.id) { self.editingItem = nil; editedQuote = "" }
        if let lastCorrection, ids.contains(lastCorrection.itemID) { self.lastCorrection = nil }
        notice = "De valgte punkter er glemt for \(bot.name). Dine oprindelige beskeder i samtalerne er ikke slettet."
    }

    private func search() {
        guard !busy else { return }; busy = true
        let requested = query
        operation = Task {
            defer { busy = false }
            do { matches = try await OrdinaryAgentMemory.index.search(AgentMemory.words(requested).sorted().joined(separator: " "), botID: bot.id, rows: snapshot.items.map { .init(id: $0.id, text: $0.quote) }); notice = matches!.isEmpty ? "Ingen kilder med de søgeord." : nil }
            catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
    }
}

// MARK: - Plan 9: valgliste til glem (F034)

/// Viser præcis hvilke af bottens EGNE punkter der rammes, før noget
/// slettes. Alle er valgt fra start; brugeren kan fravælge enkeltpunkter
/// eller annullere helt. Først ved det endelige tryk på "Glem" — efter
/// en ekstra bekræftelsesdialog — kaldes onForget. Efter sletningen
/// vises en ærlig oversigt over tilbageværende kopier. De slettede
/// tekster vises ikke igen og gemmes ingen steder.
@MainActor struct AgentMemoryForgetSheet: View {
    let botName: String
    let items: [AgentMemory.Item]
    var onForget: (Set<UUID>) -> Void
    @State private var selected: Set<UUID>
    @State private var confirmFinal = false
    @State private var forgottenCount: Int?
    @Environment(\.dismiss) private var dismiss

    init(botName: String, items: [AgentMemory.Item], onForget: @escaping (Set<UUID>) -> Void) {
        self.botName = botName
        self.items = items
        self.onForget = onForget
        _selected = State(initialValue: Set(items.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            List {
                if let forgottenCount {
                    Section("Glemt") {
                        Text("\(forgottenCount) \(forgottenCount == 1 ? "punkt" : "punkter") er glemt for \(botName).")
                        Text("Tilbageværende kopier: Dine oprindelige beskeder i samtalerne er ikke slettet — kun de gemte punkter her er væk. Søgehjælpen for \(botName) er ryddet. Der er ikke gemt nogen kopi af de slettede tekster i denne visning, i en historik eller i en fortrydelsesliste.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.museRowSurface()
                } else {
                    Section {
                        Text("Kun \(botName) glemmer de valgte punkter. Andre bots, fælles filer og samtaler bevares.")
                            .font(.footnote).foregroundStyle(.secondary)
                        HStack {
                            Button("Vælg alle") { selected = Set(items.map(\.id)) }.frame(minHeight: 44)
                            Spacer()
                            Button("Fravælg alle") { selected = [] }.frame(minHeight: 44)
                        }.buttonStyle(.borderless)
                    }.museRowSurface()
                    Section("Punkter hos \(botName) · \(selected.count) valgt") {
                        ForEach(items) { item in
                            Toggle(isOn: Binding(
                                get: { selected.contains(item.id) },
                                set: { on in if on { selected.insert(item.id) } else { selected.remove(item.id) } }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.quote).lineLimit(3)
                                    Text(item.sourceTitle + " · " + item.saved.formatted(date: .abbreviated, time: .omitted))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityLabel("Glem punkt: \(item.quote)")
                        }
                    }.museRowSurface()
                    Section {
                        Button("Glem \(selected.count) valgte punkter", role: .destructive) { confirmFinal = true }
                            .frame(minHeight: 44)
                            .disabled(selected.isEmpty)
                    }.museRowSurface()
                }
            }.musePageSurface()
            .navigationTitle("Glem punkter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(forgottenCount == nil ? "Annuller" : "Luk") { dismiss() }
            }
            .confirmationDialog("Glem de valgte punkter?", isPresented: $confirmFinal) {
                Button("Ja, glem dem", role: .destructive) {
                    let ids = selected
                    onForget(ids)
                    forgottenCount = ids.count
                }
                Button("Behold dem", role: .cancel) {}
            } message: {
                Text("De valgte punkter fjernes fra \(botName)s hukommelse. Handlingen kan ikke fortrydes.")
            }
        }
    }
}

// MARK: - Plan 9: valgliste til eksport (F105)

/// Eksportér kun brugerens egne, selvvalgte punkter for denne bot via
/// den eksisterende deling (ShareLink). Filen skrives til en
/// midlertidig mappe; kaldestedet sletter den, når arket lukkes.
@MainActor struct AgentMemoryExportSheet: View {
    let botName: String
    let items: [AgentMemory.Item]
    var onFileReady: (URL) -> Void
    @State private var selected: Set<UUID>
    @State private var exportURL: URL?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    init(botName: String, items: [AgentMemory.Item], onFileReady: @escaping (URL) -> Void) {
        self.botName = botName
        self.items = items
        self.onFileReady = onFileReady
        _selected = State(initialValue: Set(items.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Filen indeholder kun de punkter, du vælger fra \(botName).")
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Button("Vælg alle") { selected = Set(items.map(\.id)); exportURL = nil }.frame(minHeight: 44)
                        Spacer()
                        Button("Fravælg alle") { selected = []; exportURL = nil }.frame(minHeight: 44)
                    }.buttonStyle(.borderless)
                }.museRowSurface()
                Section("Punkter hos \(botName) · \(selected.count) valgt") {
                    ForEach(items) { item in
                        Toggle(isOn: Binding(
                            get: { selected.contains(item.id) },
                            set: { on in
                                if on { selected.insert(item.id) } else { selected.remove(item.id) }
                                exportURL = nil
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.quote).lineLimit(3)
                                Text(item.sourceTitle + " · " + item.saved.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityLabel("Eksportér punkt: \(item.quote)")
                    }
                }.museRowSurface()
                Section {
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            MuseControlLabel(title: "Del eksportfilen", icon: "doc.on.doc")
                        }.buttonStyle(MusePress())
                        Text("Filen er midlertidig og slettes, når du lukker her. Del den nu, hvis du vil gemme den.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button { makeExport() } label: {
                            MuseChoice(title: "Lav fil med \(selected.count) punkter", icon: "archivebox", height: 75)
                        }.buttonStyle(MusePress())
                            .disabled(selected.isEmpty)
                    }
                    if let failure { Text(failure).font(.caption).foregroundStyle(.orange) }
                }.museRowSurface()
            }.musePageSurface()
            .navigationTitle("Eksportér hukommelse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { dismiss() } }
        }
    }

    /// JSON med kun de valgte punkter: tekst, gemt-dato og kildetype.
    /// Ingen andre bots, ingen samtaler, ingen nøgler.
    private func makeExport() {
        let chosen = items.filter { selected.contains($0.id) }
        let rows: [[String: String]] = chosen.map { item in
            ["tekst": item.quote,
             "gemt": item.saved.formatted(.iso8601),
             "kilde": item.sourceTitle]
        }
        let payload: [String: Any] = ["bot": botName, "eksporteret": Date.now.formatted(.iso8601), "punkter": rows]
        do {
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FadedAI-MemoryExport", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("hukommelse-eksport.json")
            try data.write(to: url, options: [.atomic])
            exportURL = url
            failure = nil
            onFileReady(url)
        } catch {
            failure = "Eksportfilen kunne ikke laves. Intet er delt."
        }
    }
}

// MARK: - Plan 9: "Hvad bygger svaret på?" (F006/F009/F098)

/// Forklaring på ét svar, åbnet fra den eksisterende handling under
/// svarboblen i chatten. Viser KUN dokumenteret grundlag:
/// - hukommelsespunkter, der faktisk blev sendt med i prompten
///   (turn.memorySources sættes kun, når hukommelsesblokken blev pakket
///   ind — se AgentChatSending), slået op i denne bots eget lager;
/// - private noter til agenten, der faktisk blev sendt med i prompten
///   på iPhone (samme registrering i turn.memorySources — se
///   AgentChatSending, Hold D), slået op i denne bots egen notebog og
///   vist som deres egen gruppe, aldrig som hukommelsespunkter;
/// - web- og dokumentkilder, der er registreret på svaret, med samme
///   skelnen mellem læst indhold og søgeuddrag som i chatten;
/// - brugerens egen besked, svaret svarer på.
/// Et nærliggende søgeresultat er ikke bevis for brug og vises aldrig
/// her. Slettede punkter vises uden tekst. Antagelser registreres ikke
/// endnu (kontrakt til Codex i KONTRAKTER.md) — det står ærligt i
/// visningen. Er intet registreret, vises "Grundlaget er ikke
/// registreret". Ingen intern tankegang vises.
@MainActor struct AnswerBasisView: View {
    let bot: VillageBot
    let turn: PrivateChatTurn?
    var onOpenSource: ((UUID) -> Void)? = nil
    var onOpenMemory: (([UUID]) -> Void)? = nil
    @State private var snapshot = AgentMemory.Snapshot()
    @State private var knowledgeBook: AgentPrivateKnowledge.Book?
    @Environment(\.dismiss) private var dismiss

    private var usedItems: [AgentMemory.Item] {
        guard let ids = turn?.memorySources else { return [] }
        return ids.compactMap { id in snapshot.items.first(where: { $0.id == id }) }
    }
    /// Plan 11 Chat (Hold D, H5): brugte private noter slås op i
    /// bottens EGEN notebog — en note fra en anden bot kan aldrig
    /// vises her, fordi bogen er nøglet på denne bots id og verificeret
    /// af AgentPrivateKnowledgeStore.read().
    private var usedNotes: [AgentPrivateKnowledge.Entry] {
        guard let ids = turn?.memorySources, let knowledgeBook else { return [] }
        return ids.compactMap { id in knowledgeBook.entries.first(where: { $0.id == id }) }
    }
    private var deletedUsedCount: Int {
        guard let ids = turn?.memorySources else { return 0 }
        // Kilder, der hverken findes som punkt eller note længere:
        // de tælles kun som slettede, aldrig vist med indhold.
        return ids.filter { id in
            !snapshot.items.contains(where: { $0.id == id })
                && !(knowledgeBook?.entries.contains(where: { $0.id == id }) ?? false)
        }.count
    }
    private var webSources: [AgentWebSources.Source] {
        (turn?.webSources ?? []).filter(\.isWeb)
    }
    private var hasAnyBasis: Bool {
        guard let turn else { return false }
        return (turn.memorySources?.isEmpty == false) || !webSources.isEmpty || (turn.documentSources?.isEmpty == false)
    }

    var body: some View {
        NavigationStack {
            List {
                if let turn {
                    Section("Din besked") {
                        Text(String(turn.prompt.prefix(400)) + (turn.prompt.count > 400 ? " …" : ""))
                            .textSelection(.enabled)
                        Text("Det er den besked i samtalen, svaret svarer på.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.museRowSurface()
                    if !hasAnyBasis {
                        Section("Grundlag") {
                            Text("Grundlaget er ikke registreret")
                                .font(.headline)
                            Text("Der er ikke registreret brugt hukommelse eller kilder til dette svar. Derfor kan der ikke vises et grundlag — der gættes ikke på et.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }.museRowSurface()
                    }
                    if turn.memorySources != nil {
                        Section("Dine gemte oplysninger") {
                            if usedItems.isEmpty && deletedUsedCount == 0 {
                                Text("Ingen gemte punkter blev brugt til dette svar.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            ForEach(usedItems) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    if let excerpt = item.promptExcerpt(recordedVersion: turn.memorySourceVersions?[item.id.uuidString]) {
                                        Text(verbatim: excerpt).textSelection(.enabled)
                                        if item.quote.count > 250 { Text("Kun de første 250 tegn var med.").font(.caption) }
                                    } else {
                                        Text("Den oprindelige version kan ikke bekræftes. Teksten er skjult.").font(.footnote)
                                    }
                                    Text(item.sourceTitle + " · gemt " + item.saved.formatted(date: .abbreviated, time: .omitted))
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text(AgentMemory.whySaved(item)).font(.caption).foregroundStyle(.secondary)
                                    if let sourceTurnID = item.sourceTurnID, let onOpenSource {
                                        Button("Åbn i chatten", systemImage: "bubble.left") { onOpenSource(sourceTurnID) }.frame(minHeight: 44)
                                    }
                                }
                            }
                            if deletedUsedCount > 0 {
                                Label("\(deletedUsedCount) brugt\(deletedUsedCount == 1 ? " kilde er" : "e kilder er") slettet siden og kan ikke vises.", systemImage: "eye.slash")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if let onOpenMemory, let ids = turn.memorySources, !ids.isEmpty {
                                Button { onOpenMemory(ids) } label: {
                                    MuseControlLabel(title: "Åbn hukommelsen", icon: "books.vertical")
                                }.buttonStyle(MusePress())
                            }
                        }.museRowSurface()
                    }
                    // Plan 11 Chat (Hold D, H5): private noter, der var
                    // med i prompten, vises som deres egen gruppe — med
                    // den tekst, der faktisk blev sendt med (notens
                    // detalje afkortet til 240 tegn, som i prompten).
                    if !usedNotes.isEmpty {
                        Section("Private noter til agenten") {
                            ForEach(usedNotes) { entry in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.title)
                                    Text(String(entry.detail.prefix(240))).textSelection(.enabled)
                                    if entry.detail.count > 240 { Text("Kun de første 240 tegn var med.").font(.caption) }
                                    Text("Privat note · kun brugt på iPhone · nøgleord: \(entry.keywords)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Text("Noterne er baggrund, ikke ordrer. De blev kun brugt, fordi et nøgleord matchede din besked.")
                                .font(.caption).foregroundStyle(.secondary)
                        }.museRowSurface()
                    }
                    if !webSources.isEmpty {
                        Section("Kilder fra nettet") {
                            ForEach(webSources) { source in
                                Link(destination: source.url) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(source.title)
                                        Text(source.readPage ? "Side læst" : "Søgeuddrag — selve siden er ikke læst")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }.frame(minHeight: 44)
                            }
                        }.museRowSurface()
                    }
                    if let documents = turn.documentSources, !documents.isEmpty {
                        Section("Dokumentkilder") {
                            ForEach(documents) { source in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.citation)
                                    if let excerpt = source.excerpt {
                                        Text(verbatim: excerpt).font(.subheadline).textSelection(.enabled)
                                    }
                                }
                            }
                        }.museRowSurface()
                    }
                    Section("Antagelser") {
                        Text("Antagelser registreres ikke endnu. Hvis svaret byggede på en vurdering, kan den ikke vises her — kun det registrerede grundlag ovenfor kan efterprøves.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.museRowSurface()
                } else {
                    Section("Grundlag") {
                        Text("Grundlaget er ikke registreret")
                            .font(.headline)
                        Text("Svaret kunne ikke findes i samtalen længere, så der kan ikke vises et grundlag for det.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.museRowSurface()
                }
            }.musePageSurface()
            .navigationTitle("Hvad bygger svaret på?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { dismiss() } }
            .onAppear {
                snapshot = (try? AgentMemory.Store(botID: bot.id).load()) ?? AgentMemory.Snapshot()
                knowledgeBook = try? AgentPrivateKnowledgeStore(owner: bot.id).read()
            }
        }
    }
}
