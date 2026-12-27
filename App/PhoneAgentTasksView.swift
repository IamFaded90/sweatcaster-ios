import SwiftUI
import PhoneAgentCore
import UIKit

@MainActor struct PinnedPhoneResult: View {
    let owner: UUID
    var compact = false
    @AppStorage(PhoneResultPin.key) private var data = "{}"
    @ObservedObject private var journal = PhoneAgentCoordinator.shared
    @State private var target: UUID?
    @Environment(\.scenePhase) private var phase
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        if owner != VillageBot.lumiID, let pin = PhoneResultPin.id(for: owner, in: data),
           let result = journal.records.first(where: { $0.owner == owner && $0.id == pin && $0.isSharedExcerpt != true }) {
            Button { target = pin } label: {
                HStack(spacing: compact ? 0 : 12) {
                    Image(systemName: "pin.fill").foregroundStyle(palette.iris).frame(width: 44, height: 44)
                    if !compact {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Fastgjort · " + result.message).lineLimit(1).font(.footnote.weight(.medium))
                                .foregroundStyle(palette.iris)
                            Text(result.goal).font(.headline).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                }.multilineTextAlignment(.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .padding(compact ? 0 : 12)
                .fadedGlassSurface(radius: 22)
                .accessibilityLabel("Åbn fastgjort opgave. " + result.goal)
                .privacySensitive()
                .opacity(phase == .active ? 1 : 0).accessibilityHidden(phase != .active)
                .contextMenu {
                    Button("Frigør", systemImage: "pin.slash") {
                        if PhoneResultPin.id(for: owner, in: data) == pin { data = PhoneResultPin.setting(nil, for: owner, in: data) }
                    }
                }
                .sheet(isPresented: Binding(get: { target == pin }, set: { if !$0 { target = nil } })) {
                    NavigationStack {
                        PhoneAgentTaskDetail(id: pin, owner: owner)
                            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { target = nil } } }
                    }
                }
        }
    }
}

@MainActor struct PhoneAgentTaskButton: View {
    let owner: UUID
    let api: LiveAPI?
    var taskID: UUID? = nil
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var show = false
    private var latest: AgentRecord? { agent.records.first { $0.id == taskID && $0.owner == owner } }
    var body: some View {
        Button { show = true } label: {
            HStack(spacing: 12) {
                Image(systemName: latest?.state == .running ? "gearshape.2" : "checklist")
                VStack(alignment: .leading, spacing: 3) {
                    Text(latest == nil ? "Opgaver og resultater" : "Denne samtales opgave").font(.subheadline.weight(.semibold))
                    Text(latest?.message ?? "Gemte opgaver, hukommelse og opfølgning").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(); Image(systemName: "chevron.right")
            }.padding(12).frame(minHeight: 44)
        }.buttonStyle(.plain).fadedGlassSurface(radius: 16)
            .sheet(isPresented: $show) { NavigationStack { PhoneAgentTasksView(owner: owner, api: api).toolbar { Button("Luk") { show = false } } } }
    }
}

@MainActor struct PhoneAgentTasksView: View {
    let owner: UUID
    let api: LiveAPI?
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var draft = ""
    @State private var deleting: AgentRecord?
    @State private var forgetting: AgentFact?
    @State private var editing: AgentFact?
    @State private var memoryText = ""
    @State private var tab = 0
    @State private var journalQuery = ""
    @State private var focus = 0
    @Environment(\.dynamicTypeSize) private var journalTypeSize
    private var taskPages: some View {
        let layout = journalTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        return layout {
            Button { tab = 0 } label: {
                LumiStudioTile(title: "Opgaver", symbol: "checklist", picture: MuseTool.office.artwork,
                               subtitle: "\(agent.records.filter { $0.owner == owner }.count) i alt", selected: tab == 0)
            }.buttonStyle(MusePress())
            Button { tab = 1 } label: {
                LumiStudioTile(title: "Hukommelse", symbol: "brain", picture: MuseTool.feather.artwork,
                               subtitle: "\(agent.memories(owner: owner).count) gemt", selected: tab == 1)
            }.buttonStyle(MusePress())
        }
    }
    private var visibleRecords: [AgentRecord] {
        agent.records.filter { task in
            guard task.matchesJournal(journalQuery, owner: owner) else { return false }
            switch focus {
            case 1: return task.state == .awaitingApproval || task.state == .needsHelp || task.state == .paused
            case 2: return task.state == .queued || task.state == .running || agent.queuedMessages[task.id] != nil
            default: return true
            }
        }
    }
    var body: some View {
        List {
            Section {
                taskPages.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                if let notice = agent.notice { Text(notice).foregroundStyle(.secondary) }
            }
            if tab == 0 {
                // Board 01, screen 04: measured progress and pending approvals
                // above the task list. Counts come only from this bot's actual
                // task states; a task counts as done only in .completed state,
                // never from a single receipt on an unfinished result.
                let mine = agent.records.filter { $0.owner == owner }
                if !mine.isEmpty {
                    let done = mine.filter { $0.state == .completed }.count
                    let active = mine.filter { $0.state == .running || $0.state == .queued }.count
                    let waiting = mine.filter { $0.state == .awaitingApproval || $0.state == .needsHelp || $0.state == .paused }.count
                    Section("Status") {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: Double(done), total: Double(mine.count))
                            Text("\(done) færdige · \(active) i gang eller i kø · \(waiting) venter")
                                .font(.caption).foregroundStyle(.secondary)
                            if waiting > 0 {
                                Button("Se dem, der venter på dig") { focus = 1 }
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                }
                Section("Giv FadedAI en opgave") {
                    TextField("Hvad skal jeg ordne?", text: $draft, axis: .vertical)
                    Button("Start på iPhone", systemImage: "play.fill") {
                        let text = draft; draft = ""
                        Task { do { _ = try await agent.respond(owner: owner, goal: text, prompt: text,
                            model: PhoneModels.readyTextModel(for: owner), history: []) } catch { agent.notice = error.localizedDescription } }
                    }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    DisclosureGroup("Hvis du lukker appen") {
                        Text("Skift frit side. Hvis iOS stopper appen, kan du fortsætte senere.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Opgaver hos denne AI") {
                    TextField("Søg i opgaver, svar og kilder", text: $journalQuery)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Picker("Opgavestatus", selection: $focus) {
                        Text("Alle").tag(0)
                        Text("Afventer dig").tag(1)
                        Text("I gang og i kø").tag(2)
                    }.pickerStyle(.segmented)
                    if visibleRecords.isEmpty {
                        Text(journalQuery.isEmpty ? "Ingen opgaver i denne visning." : "Intet fundet hos denne AI.").foregroundStyle(.secondary)
                    }
                }
                ForEach(visibleRecords) { task in
                    Section {
                        NavigationLink { PhoneAgentTaskDetail(id: task.id, owner: owner) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(task.goal).lineLimit(3)
                                Label(task.message, systemImage: task.resultsChecked ? "checkmark.seal" : task.state == .awaitingApproval ? "hand.raised" : "iphone")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                if let next = agent.queuedMessages[task.id] {
                                    Label(next.kind == .correction ? "Rettelse gemt" : "Næste opgave i kø", systemImage: "text.badge.plus").font(.caption)
                                }
                                if let date = task.followUp {
                                    Text("Opfølgning: " + date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                                }
                            }
                        }
                        if task.state == .running || task.state == .queued { Button("Stop og gem", systemImage: "pause") { agent.stop(task.id) } }
                        else { Button("Slet opgave", systemImage: "trash", role: .destructive) { deleting = task } }
                        // Ekstra friktion (09): et gemt dokument (Page)
                        // kan åbnes direkte fra listen i seneste version
                        // — samme genbrugte visning som fra chatten
                        // (PhoneTaskPageResult) — uden først at åbne
                        // opgavedetaljen.
                        PhoneTaskPageResult(task: task, owner: owner)
                    }
                }
                Section("Dine eksisterende opgaver") {
                    NavigationLink { UnifiedTasksView(api: api, owner: owner) } label: {
                        LumiStudioTile(title: "Alle opgaver, arbejdsrum og medier", symbol: "tray.full", picture: MusePlace.models.darkArtwork)
                    }
                    NavigationLink { PhoneToolPermissionsView(owner: owner) } label: {
                        Label("Værktøjer og adgang", systemImage: "slider.horizontal.3")
                    }
                    AssistantWatchButton(owner: owner, api: api)
                }
            } else {
                Section("Det FadedAI husker på telefonen") {
                    Text("Gælder nye opslag hos denne bot. Beskeder, resultater og afsendte spørgsmål bevares.").font(.caption).foregroundStyle(.secondary)
                    if agent.memories(owner: owner).isEmpty { Text("Ingen gemte oplysninger endnu. Sig fx: Husk at jeg foretrækker korte svar.") }
                    ForEach(agent.memories(owner: owner)) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.text)
                            Text(item.created.formatted()).font(.caption).foregroundStyle(.secondary)
                            Picker("Brug fremover", selection: Binding(get: { item.scope ?? .owner }, set: { scope in
                                agent.reviseMemory(item.id, owner: owner, text: item.text, scope: scope, expected: item)
                            })) {
                                ForEach(AgentFact.Scope.allCases, id: \.self) { scope in Text(scope.rawValue).tag(scope) }
                            }
                            if agent.records.contains(where: { $0.id == item.taskID && $0.owner == owner }) {
                                NavigationLink("Oprindelig opgave") { PhoneAgentTaskDetail(id: item.taskID, owner: owner) }
                            }
                            let linked = agent.records.filter { record in
                                record.owner == owner && record.memoryInputs?.contains(where: { $0.id == item.id && $0.version == item.version }) == true
                            }
                            if !linked.isEmpty {
                                DisclosureGroup("Med i modelkontekst · \(linked.count)") {
                                    ForEach(linked) { record in
                                        NavigationLink(record.goal) { PhoneAgentTaskDetail(id: record.id, owner: owner) }
                                    }
                                }
                            }
                            Button("Ret oplysning", systemImage: "pencil") { editing = item; memoryText = item.text }
                            Button("Glem dette", systemImage: "trash", role: .destructive) { forgetting = item }
                        }
                    }
                    let bot = VillageBot.list(from: MigratedAppData.shared.villageBots).first { $0.id == owner } ?? VillageBot(id: owner, name: "FadedAI")
                    NavigationLink { AgentMemoryView(bot: bot, highlighted: []) } label: {
                        MuseControlLabel(title: "Chatønsker og tidligere oplysninger", icon: "books.vertical")
                    }.buttonStyle(MusePress())
                }
            }
        }.scrollContentBackground(.hidden).background { FadedBackground() }.navigationTitle("FadedAI på iPhone")
            .confirmationDialog("Slet opgaven, dens kildetekst/foto, købesked, svarhistorik, log, opfølgning og tilknyttede hukommelse? Selvstændige opgaver og delte kopier bevares. Originalfiler, oprettede dokumenter, kalenderaftaler og kopier i chathistorikken bevares og slettes i deres egne biblioteker.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Slet opgave", role: .destructive) { if let deleting { agent.delete(deleting.id) }; deleting = nil }
            }
            .confirmationDialog("Fjern denne oplysning fra hukommelsen?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), titleVisibility: .visible) {
                Button("Glem", role: .destructive) { if let forgetting { agent.forget(forgetting.id) }; forgetting = nil }
            }
            .alert("Ret hukommelse", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                TextField("Oplysning", text: $memoryText)
                Button("Gem") { if let editing { agent.reviseMemory(editing.id, owner: owner, text: memoryText, expected: editing) }; editing = nil }
                Button("Annuller", role: .cancel) { editing = nil }
            }
    }
}

@MainActor struct PhoneAgentTaskDetail: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var decisionSize

    @ViewBuilder private func decisionButtons(accept: @escaping () -> Void, decline: @escaping () -> Void) -> some View {
        if palette.isDark {
            let layout = decisionSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button(role: .destructive, action: decline) {
                    Text("Afvis").foregroundStyle(palette.text)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.raised, in: RoundedRectangle(cornerRadius: 13))
                        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.border) }
                }
                .accessibilityLabel("Afvis handling")
                Button(action: accept) {
                    Label("Godkend", systemImage: "checkmark")
                        .foregroundStyle(palette.onIris)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(LinearGradient(colors: [palette.cyan, Color(red: 0.37, green: 0.71, blue: 1)],
                                                   startPoint: .leading, endPoint: .trailing),
                                    in: RoundedRectangle(cornerRadius: 13))
                }
                .accessibilityLabel("Godkend og fortsæt")
            }
            .font(.subheadline.bold()).buttonStyle(.plain)
        } else {
            Button("Godkend og fortsæt", systemImage: "checkmark", action: accept)
            Button("Afvis handling", role: .destructive, action: decline)
        }
    }

    private struct WorkflowSource: Identifiable {
        let id: UUID
        let revision: Int?
        let suggestion: AgentSkillLibrary.MethodSuggestion
        var steps: [AgentSkillLibrary.WorkflowStep] { suggestion.steps }
    }

    let id: UUID
    let owner: UUID
    var startsInCorrection = false
    @AppStorage(PhoneResultPin.key) private var pinnedResults = "{}"
    @FocusState private var correctionFocused: Bool
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var clarification = ""
    @State private var readingCorrection = false
    @State private var nextKind = AgentNextMessage.Kind.correction
    @State private var correctionError: String?
    @State private var chosenModel = ""
    @State private var usePrimaryForReview = false
    @State private var deletingResult: UUID?
    @State private var workflowSource: WorkflowSource?
    @State private var workflowSaved = false
    @State private var reviews: [AgentTaskStore.ReviewReceipt] = []
    private var task: AgentRecord? { agent.records.first { $0.id == id && $0.owner == owner } }
    var body: some View {
        List {
            if let task {
                Section {
                    Text(task.goal).font(.headline)
                    Text(task.message).foregroundStyle(.secondary)
                    if task.isSharedExcerpt != true && owner != VillageBot.lumiID {
                        let pinned = PhoneResultPin.id(for: owner, in: pinnedResults) == task.id
                        Button(pinned ? "Frigør opgave" : "Fastgør opgave", systemImage: pinned ? "pin.slash" : "pin") {
                            pinnedResults = PhoneResultPin.setting(pinned ? nil : task.id, for: owner, in: pinnedResults)
                        }.frame(minHeight: 44).buttonStyle(.borderless)
                        if pinned {
                            Text(owner == ChatView.mainPreferenceOwnerID ? "Åbn samme opgave fra Hjem, Chat eller Arbejde." : "Åbn samme opgave fra denne AIs arbejdsrum.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if !task.stages.isEmpty { PhoneRouteProgress(task: task) }
                    if task.cloudProvider == nil, task.localPartnerID != nil || task.recoveryAttemptID != nil {
                        DisclosureGroup("Lokalt samarbejde") {
                            LabeledContent("Valgt model", value: PhoneModels.textModelName(task.model))
                            if let reviewer = task.localReviewerID {
                                LabeledContent("Valgt til kontrol", value: PhoneModels.textModelName(reviewer))
                            }
                            if let attempt = task.recoveryAttemptID {
                                LabeledContent("Ekstra forsøg anmodet", value: PhoneModels.textModelName(attempt))
                            } else if let partner = task.localPartnerID {
                                LabeledContent("Reserve ved svarfejl", value: PhoneModels.textModelName(partner))
                            }
                        }
                    }
                    if agent.queuedMessages[id]?.kind != .correction {
                        PhoneStepActions(task: task)
                        PhoneServiceRepairLink(task: task)
                        AgentConnectPrompt(task: task)
                    }
                    if let method = AgentSkillLibrary.Recipe.selected(in: task.goal), task.readOnlyTurn != true {
                        PhoneMethodProgress(method: method, task: task)
                    }
                    if task.state == .running || task.state == .queued {
                        Button("Stop og gem", systemImage: "pause") { agent.stop(task.id) }
                    }
                }
                .onAppear { reviews = (try? agent.reviewReceipts(for: task)) ?? [] }
                .onChange(of: agent.records.map(\.id)) { _, _ in
                    reviews = (try? agent.reviewReceipts(for: task)) ?? []
                }
                // Plan 4 runde A (09A): resultatet og den næste handling
                // står før al teknisk log. Teksten kommer kun fra opgavens
                // egne felter (svar, delresultat, tilstand) — en enkelt
                // kvittering alene markerer aldrig opgaven som færdig.
                if !task.answer.isEmpty || task.state == .awaitingApproval || task.state == .paused || task.state == .needsHelp {
                    Section("Resultat og næste handling") {
                        if task.state == .awaitingApproval {
                            Label("Næste handling · Gennemgå den ventende handling nedenfor og godkend eller afvis den.", systemImage: "hand.raised")
                        } else if !task.answer.isEmpty {
                            Text(task.answer).textSelection(.enabled)
                            Text(task.state == .completed
                                 ? "Næste handling · Ingen — opgaven er færdig. Du kan arbejde videre nederst på siden."
                                 : "Næste handling · Opgaven er ikke færdig endnu. Fortsæt den nedenfor — færdige trin gentages ikke.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            if task.chatResult != task.message {
                                Text(task.chatResult).textSelection(.enabled)
                            }
                            Text("Prøv trinnet igen, eller fortsæt. Dit delresultat bevares.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let queued = agent.queuedMessages[id], queued.owner == owner {
                    PhoneNextMessageView(task: task, item: queued)
                }
                if task.state == .awaitingApproval, let call = task.pending, agent.queuedMessages[id]?.kind != .correction {
                    Section("Denne handling kræver dit ja") {
                        Label(PhoneAgentTools.specs.first { $0.name == call.tool }?.title ?? call.tool,
                              systemImage: "hand.raised.fill").font(.headline).foregroundStyle(palette.cyan)
                        Text(approvalEffect(call.tool)).font(.subheadline)
                        if ["create_page", "update_page"].contains(call.tool),
                           let proposal = try? AssistantPageTools.decode(AssistantPageTools.Update.self, call.input) {
                            PhonePageApproval(proposal: proposal, raw: call.input)
                        } else { approvalDetails(call.input) }
                        decisionButtons(accept: { agent.approve(id, call: call.id) },
                                        decline: { agent.reject(id, owner: owner) })
                        Text("Godkendelsen gælder kun de viste oplysninger.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if task.state == .running || task.state == .queued {
                    if agent.queuedMessages[id] == nil && task.isSharedExcerpt != true {
                        Section("Mens jeg arbejder") {
                            Picker("Brug beskeden", selection: $nextKind) {
                                Text("Ret nu").tag(AgentNextMessage.Kind.correction)
                                Text("Tag bagefter").tag(AgentNextMessage.Kind.after)
                            }.pickerStyle(.segmented)
                            TextField(nextKind == .correction ? "Hvad skal ændres?" : "Hvad skal jeg bruge svaret til?", text: $clarification, axis: .vertical)
                                .focused($correctionFocused)
                                .task { if startsInCorrection { correctionFocused = true } }
                            Text(nextKind == .correction
                                 ? "Jeg afslutter det aktuelle trin og bruger rettelsen i samme opgave. Et tidligere ja gælder ikke nye handlinger."
                                 : "Næste opgave får en kopi af det færdige svar hos samme AI og model. Du kan fjerne beskeden, mens den venter.")
                                .font(.caption).foregroundStyle(.secondary)
                            if let cloud = task.cloudProvider { Label("Samme cloudtjeneste · " + cloud, systemImage: "cloud") }
                            Button(nextKind == .correction ? "Ret næste trin" : "Sæt næste opgave i kø", systemImage: "text.badge.plus") {
                                do {
                                    try agent.queueMessage(task, kind: nextKind, text: clarification)
                                    clarification = ""
                                    correctionError = nil
                                } catch { correctionError = error.localizedDescription }
                            }.disabled(clarification.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            if let correctionError { Text(correctionError).font(.footnote) }
                        }
                    }
                }
                if task.state != .running && task.state != .queued && agent.queuedMessages[id]?.kind != .correction {
                    Section("Fortsæt opgaven") {
                        if let provider = task.cloudProvider { Text("Godkendt cloud: " + provider) }
                        else if agent.queuedMessages[id] != nil { Label(task.model, systemImage: "lock") }
                        else { Picker("Lokal model", selection: $chosenModel) {
                            ForEach(FadedModelRegistry.installedText) { option in Text(option.name).tag(option.id) }
                        } }
                        if let reviewer = task.localReviewerID, task.state == .paused || task.state == .needsHelp,
                           task.cloudProvider == nil, task.isSharedExcerpt != true {
                            LabeledContent("Kontrolmodel", value: PhoneModels.textModelName(reviewer))
                            Toggle("Brug opgavens egen model til kontrol", isOn: $usePrimaryForReview)
                                .disabled(readingCorrection)
                        }
                        TextField("Tilføj en præcisering (valgfrit)", text: $clarification, axis: .vertical)
                            .focused($correctionFocused)
                        Button(readingCorrection ? "Læser rettelsen…" : (task.state == .completed ? "Ret resultatet" : "Fortsæt"), systemImage: "play.fill") {
                            let submitted = clarification
                            correctionError = nil
                            readingCorrection = true
                            Task {
                                defer { readingCorrection = false }
                                do {
                                    try await agent.clarify(task, text: submitted, model: chosenModel.isEmpty ? task.model : chosenModel,
                                                            usePrimaryForReview: usePrimaryForReview)
                                    usePrimaryForReview = false
                                    if clarification == submitted { clarification = "" }
                                } catch { correctionError = error.localizedDescription }
                            }
                        }.disabled(readingCorrection || ((task.state == .awaitingApproval || task.state == .completed) && clarification.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                        if let correctionError { Text(correctionError).font(.footnote) }
                    }
                }
                if !task.answer.isEmpty { Section(task.resultsChecked ? "Udførte trin kontrolleret" : "Svar") { Text(task.answer).textSelection(.enabled) } }
                else if task.chatResult != task.message, task.state == .needsHelp || task.state == .paused {
                    Section("Delresultat") { Text(task.chatResult).textSelection(.enabled) }
                }
                if task.answer.isEmpty, let previous = task.previousAnswer { Section("Tidligere udgave · rettelsen er ikke færdig") { Text(previous).textSelection(.enabled) } }
                PhoneTaskProvenance(task: task, owner: owner, facts: agent.facts,
                                    ownedTaskIDs: Set(agent.records.lazy.filter { $0.owner == owner }.map(\.id)))
                PhoneCostInspector(task: task, canEdit: agent.queuedMessages[id]?.kind != .correction && clarification.isEmpty && !readingCorrection) { suggestion in
                    clarification = suggestion
                    correctionFocused = true
                }
                if !reviews.isEmpty { PhoneReviewHistory(source: task, reviews: $reviews) }
                PhoneTaskHistoryView(task: task)
                if task.isSharedExcerpt == true {
                    Section(task.isTeamSummary == true ? "Grundlag for holdets svar" : "Udvalgt uddrag · kopi på iPhone") {
                        Text(task.context).textSelection(.enabled)
                        Text("En vurdering af teksten alene. Uddraget slettes med denne opgave.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if task.state == .completed, !task.answer.isEmpty, task.deletedResults.isEmpty, !task.hasUncertainChange, owner != VillageBot.lumiID {
                    Section("Arbejd videre") {
                        PhoneCanvasButton(task: task)
                        NavigationLink {
                            PhoneReviewPanel(source: task)
                        } label: {
                            MuseControlLabel(title: "Alternativ eller ekstra vurdering", icon: "person.2")
                        }.buttonStyle(MusePress())
                    }
                }
                if owner != VillageBot.lumiID, AgentMemoryReview.canReview(task), PhoneAgentToolAccess.allowed("memory_search", owner: owner) {
                    Section("Hukommelse") {
                        PhoneTaskStyleLesson(task: task)
                        if AgentMemoryReview.hasPreferenceCandidate(task),
                           PhoneAgentToolAccess.allowed("memory_remember", owner: owner) {
                            PhoneTaskPreferenceSuggestion(task: task)
                                .id("\(task.owner):\(task.id):\(task.runID):\(task.revision ?? 0)")
                        }
                        NavigationLink {
                            PhoneMemoryReviewPanel(taskID: id, owner: owner)
                        } label: {
                            MuseControlLabel(title: "Forslag til hukommelsen", icon: "books.vertical")
                        }.buttonStyle(MusePress())
                    }
                }
                PhoneTaskPageResult(task: task, owner: owner)
                if owner != VillageBot.lumiID { PhoneTaskPCHandoff(task: task) }
                if let source = reusableSource(task) {
                    Section("Gør sådan fremover") {
                        if let lesson = source.suggestion.lesson {
                            Text(lesson)
                            Text("Bygger på \(source.suggestion.occurrences) kontrollerede opgaver hos denne AI. Du vælger, hvad der gemmes.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button {
                            workflowSaved = false
                            workflowSource = source
                        } label: {
                            MuseControlLabel(title: "Gennemgå og gem metoden", icon: "pencil.line")
                        }.buttonStyle(MusePress())
                        if workflowSaved { Label("Gemt i Færdigheder til denne AI", systemImage: "checkmark.circle") }
                    }
                }
                if let date = task.followUp {
                    Section("Opfølgning") {
                        Text(date.formatted()); Text(task.followUpText ?? "")
                        Button("Følg op nu") { agent.followUp(id) }.disabled(task.state == .running)
                        Button("Slet opfølgning", role: .destructive) { agent.cancelFollowUp(id) }.disabled(task.state == .running)
                    }
                }
                if task.monitorID != nil {
                    Section("Pakkeopfølgning") { AssistantWatchButton(owner: owner, api: nil) }
                }
                Section("Udførte trin") {
                    ForEach(task.receipts) { result in
                        VStack(alignment: .leading, spacing: 8) {
                            let title = PhoneAgentTools.specs.first { $0.name == result.tool }?.title ?? result.tool
                            if task.deletedResults.contains(result.id) {
                                Label("Slettet · " + title, systemImage: "trash").foregroundStyle(.secondary)
                            } else if let error = result.inlineToolError(title: title) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Label(error.heading, systemImage: "exclamationmark.circle")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.orange)
                                    if let detail = error.detail {
                                        Text(detail).font(.subheadline).textSelection(.enabled)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            } else if result.verified {
                                Label(title, systemImage: "checkmark.circle")
                                Text(result.output).font(.subheadline).textSelection(.enabled)
                            }
                            if !task.deletedResults.contains(result.id) && PhoneAgentTools.canDelete(result.tool) {
                                Button("Slet dette resultat", systemImage: "trash", role: .destructive) { deletingResult = result.id }
                                    .disabled(task.state == .running || task.state == .queued)
                            }
                        }
                    }
                }
                Section {
                    let profiles = VillageBot.list(from: MigratedAppData.shared.villageBots)
                    let knownBot = profiles.first { $0.id == task.owner }
                    let bot = knownBot ?? VillageBot(id: task.owner, name: task.owner == ChatView.mainPreferenceOwnerID ? "FadedAI" : "Arkiveret AI")
                    if knownBot != nil || task.owner == ChatView.mainPreferenceOwnerID {
                        NavigationLink { BotComputerView(bot: bot, roster: profiles, api: nil) } label: {
                            MuseControlLabel(title: "Arbejdsrum på iPhone", icon: "iphone")
                        }.buttonStyle(MusePress())
                    } else { Text("AI-profilen findes ikke længere. Filerne tilhører fortsat det oprindelige bot-ID.").font(.caption) }
                    NavigationLink { AgentWorkspaceView(bot: bot, api: nil, model: task.model, startsWithFiles: true) } label: {
                        MuseControlLabel(title: "Filer og sletning", icon: "archivebox")
                    }.buttonStyle(MusePress())
                    ShareLink("Eksportér opgavelog", item: agent.eventLog(id))
                    DisclosureGroup("Opgaveoplysninger") {
                        LabeledContent("Opgave-ID", value: task.id.uuidString).textSelection(.enabled)
                        LabeledContent("AI-ID", value: task.owner.uuidString).textSelection(.enabled)
                        LabeledContent("Revision", value: String(task.revision ?? 0))
                        Text("Senest registreret " + task.updated.formatted()).font(.caption)
                    }.font(.caption)
                    Text("Loggen indeholder denne opgaves tekst og værktøjsresultater.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }.scrollContentBackground(.hidden).background { FadedBackground() }.navigationTitle("Opgave").onAppear { if let task { chosenModel = task.model } }
            .sheet(item: $workflowSource) { source in
                AgentWorkflowReview(steps: source.steps, owner: owner, lesson: source.suggestion.lesson,
                                    recovery: source.suggestion.recovered) { name, steps, rule in
                    guard let task, let current = reusableSource(task), current.id == source.id,
                          current.revision == source.revision, current.suggestion == source.suggestion else {
                        throw PhoneAgentError.invalid("Opgaven er ændret. Luk kladden, og gennemgå trinnene igen.")
                    }
                    let method = try AgentSkillLibrary.workflow(name: name, steps: steps, owner: owner, rule: rule)
                    try AgentSkillLibrary.Store().add(method)
                    workflowSaved = true
                }
            }
            .confirmationDialog("Slet det valgte resultat? Andre filer og aftaler bevares.", isPresented: Binding(get: { deletingResult != nil }, set: { if !$0 { deletingResult = nil } }), titleVisibility: .visible) {
                Button("Slet resultat", role: .destructive) {
                    if let callID = deletingResult { Task { await agent.deleteResult(taskID: id, callID: callID) } }
                    deletingResult = nil
                }
            }
    }

    private func reusableSource(_ task: AgentRecord) -> WorkflowSource? {
        func eligible(_ item: AgentRecord) -> Bool {
            item.owner == owner && item.cloudProvider == nil && item.isSharedExcerpt != true &&
                item.isTeamSummary != true && item.parentTaskID == nil && item.contextOnlyTurn != true &&
                item.readOnlyTurn != true && item.rejectedCalls?.isEmpty != false &&
                item.deletedResults.isEmpty && item.resultsChecked
        }
        guard owner != VillageBot.lumiID, eligible(task) else { return nil }
        func trace(_ item: AgentRecord) -> AgentSkillLibrary.MethodTrace {
            .init(id: item.id, owner: item.owner, checked: item.resultsChecked,
                  current: item.currentReceipts.filter { $0.verified }.map(\.tool),
                  attempts: item.receipts.map { receipt in
                      (tool: receipt.tool, verified: receipt.verified)
                  })
        }
        let history = agent.records.filter { $0.id != id && eligible($0) }.map(trace)
        guard let suggestion = AgentSkillLibrary.suggestMethod(trace(task), owner: owner, history: history) else { return nil }
        return WorkflowSource(id: task.id, revision: task.revision, suggestion: suggestion)
    }

    private func approvalEffect(_ tool: String) -> String {
        switch tool {
        case "calendar_create": "Et ja opretter aftalen i kalenderen på den viste konto."
        case "reminder_create": "Et ja gemmer påmindelsen på den viste liste."
        case "parcel_follow": "Et ja starter overvågning af pakken under Hold øje."
        case "follow_up": "Et ja planlægger en opfølgning i appen på det viste tidspunkt."
        case "create_page": "Et ja gemmer en ny side i FadedAI."
        case "update_page": "Et ja ændrer indholdet på den valgte side."
        case "set_page_schedule": "Et ja ændrer sidens automatiske opdateringer."
        default: "Et ja giver agenten lov til at udføre den viste handling."
        }
    }

    @ViewBuilder private func approvalDetails(_ input: String) -> some View {
        if let fields = try? PhoneAgentTools.object(input) {
            let names = ["title": "Titel", "text": "Tekst", "start": "Start", "end": "Slut", "due": "Tidspunkt", "date": "Tidspunkt", "location": "Sted", "calendarName":"Kalender/liste", "sourceName":"Konto", "calendarID":"Destination-ID", "sourceID":"Konto-ID"]
            ForEach(fields.keys.sorted(), id: \.self) { key in
                VStack(alignment: .leading, spacing: 4) {
                    Text(names[key] ?? key).font(.caption).foregroundStyle(.secondary)
                    Text(ISO8601DateFormatter().date(from: fields[key] ?? "")?.formatted(date: .abbreviated, time: .shortened) ?? fields[key] ?? "").textSelection(.enabled)
                }
            }
        } else { Text(input).textSelection(.enabled) }
    }
}

@MainActor private struct PhoneTaskStyleLesson: View {
    let task: AgentRecord
    @ObservedObject private var agent = PhoneAgentCoordinator.shared

    var body: some View {
        if task.state == .completed, task.isSharedExcerpt != true, task.isTeamSummary != true,
           task.cloudProvider == nil, task.deletedResults.isEmpty, !task.hasUncertainChange,
           (task.revision ?? 0) > 0, let correction = task.clarifications.last,
           AssistantPreferenceSemantics.suggestedStyle(correction) != nil {
            let roster = VillageBot.list(from: MigratedAppData.shared.villageBots)
            let matches = roster.filter { $0.id == task.owner }
            if task.owner == ChatView.mainPreferenceOwnerID || matches.count == 1 {
                ChatStyleSuggestion(prompt: correction, owner: task.owner,
                    ownerLabel: task.owner == ChatView.mainPreferenceOwnerID ? "FadedAI" : matches.first?.name ?? "denne AI") {
                    guard let latest = agent.records.first(where: { $0.id == task.id && $0.owner == task.owner }),
                          latest.state == .completed, latest.revision == task.revision,
                          latest.clarifications.last == correction, latest.deletedResults.isEmpty,
                          !latest.hasUncertainChange, latest.isSharedExcerpt != true,
                          latest.cloudProvider == nil else { return false }
                    return latest.owner == ChatView.mainPreferenceOwnerID ||
                        VillageBot.list(from: MigratedAppData.shared.villageBots).filter { $0.id == latest.owner }.count == 1
                }.id("\(task.owner):\(task.id):\(task.revision ?? 0)")
            }
        }
    }
}

/// Local preview only. A task may acknowledge a preference without
/// authorizing the agent to write it into other conversations.
@MainActor private struct PhoneTaskPreferenceSuggestion: View {
    let task: AgentRecord
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var review: AgentMemoryReview.Context?
    @State private var suggestion: AgentMemoryReview.Proposal?
    @State private var notice: String?
    @State private var dismissed = false

    private var allowed: Bool {
        PhoneAgentToolAccess.allowed("memory_search", owner: task.owner) &&
            PhoneAgentToolAccess.allowed("memory_remember", owner: task.owner)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let suggestion, let review, allowed {
                Label("Kun hos denne AI", systemImage: "brain").font(.caption)
                if let before = suggestion.current {
                    LabeledContent("Gemt", value: before.text)
                }
                Text(suggestion.evidence)
                HStack {
                    Button(suggestion.current == nil ? "Husk mit valg" : "Erstat mit valg") {
                        do {
                            guard allowed, let store = agent.store else { throw PhoneAgentError.missing }
                            try store.approveMemoryReview(suggestion, in: review, owner: task.owner)
                            notice = "Gemt. Du kan rette eller slette valget i opgavernes hukommelse."
                            agent.reload()
                        } catch { notice = error.localizedDescription }
                        dismissSuggestion()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Spring over") { dismissSuggestion() }.buttonStyle(.borderless)
                }
            }
            if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
        }
        .onAppear {
            guard allowed, !dismissed, let store = agent.store,
                  let snapshot = try? store.memoryReviewContext(taskID: task.id, owner: task.owner),
                  snapshot.revision == (task.revision ?? 0), snapshot.runID == task.runID else { return }
            review = snapshot
            suggestion = AgentMemoryReview.automaticProposal(in: snapshot)
        }
    }

    private func dismissSuggestion() {
        dismissed = true
        suggestion = nil
        review = nil
    }
}

@MainActor private struct PhoneMemoryReviewPanel: View {
    let taskID: UUID
    let owner: UUID
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var runID: UUID?
    @State private var context: AgentMemoryReview.Context?
    @State private var proposals: [AgentMemoryReview.Proposal] = []
    @State private var pending: AgentMemoryReview.Proposal?
    @State private var notice: String?

    private var confirmation: Binding<Bool> {
        Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })
    }

    var body: some View {
        List {
            Section {
                Text("iPhone bruger denne opgave og relevante minder hos botten. Du godkender hvert forslag.")
                    .foregroundStyle(.secondary)
                Button("Find forslag på iPhone", systemImage: "sparkles") {
                    context = nil
                    proposals = []
                    notice = nil
                    runID = UUID()
                }
                .disabled(runID != nil)
                if runID != nil { ProgressView("Gennemgår hukommelsen…") }
                if let notice { Text(notice).foregroundStyle(.secondary) }
            }
            ForEach(proposals) { proposal in
                Section(title(proposal.operation)) {
                    if let current = proposal.current { LabeledContent("Gemt", value: current.text) }
                    if let text = proposal.text { LabeledContent("Forslag", value: text) }
                    LabeledContent("Din besked", value: proposal.evidence)
                        .font(.footnote)
                    Button(title(proposal.operation), role: proposal.operation == .forget ? .destructive : nil) {
                        pending = proposal
                    }
                    Button("Afvis forslag") { proposals.removeAll { $0.id == proposal.id } }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { FadedBackground() }
        .navigationTitle("Gennemgå hukommelse")
        .task(id: runID) { if let runID { await review(runID) } }
        .confirmationDialog("Godkend dette forslag?", isPresented: confirmation,
                            titleVisibility: .visible, presenting: pending) { proposal in
            Button(title(proposal.operation), role: proposal.operation == .forget ? .destructive : nil) {
                approve(proposal)
            }
            Button("Annuller", role: .cancel) {}
        } message: { proposal in
            Text(proposal.text ?? proposal.current?.text ?? "")
        }
    }

    private func title(_ operation: AgentMemoryReview.Operation) -> String {
        switch operation {
        case .add: "Husk oplysningen"
        case .update: "Ret oplysningen"
        case .forget: "Glem oplysningen"
        }
    }

    private func review(_ id: UUID) async {
        defer { if runID == id { runID = nil } }
        do {
            guard let store = agent.store else { throw PhoneAgentError.missing }
            let model = PhoneModels.readyTextModel(for: owner)
            guard !model.isEmpty else { throw PhoneAgentError.invalid("Vælg en lokal tekstmodel først.") }
            guard PhoneAgentToolAccess.allowed("memory_search", owner: owner) else { throw PhoneAgentError.missing }
            let snapshot = try store.memoryReviewContext(taskID: taskID, owner: owner)
            let raw = try await PhoneAgentCoordinator.infer(model: model, cloud: nil, prompt: snapshot.prompt(),
                                                            instructions: AgentMemoryReview.rules)
            try Task.checkCancellation()
            guard PhoneAgentToolAccess.allowed("memory_search", owner: owner) else { throw PhoneAgentError.missing }
            proposals = try AgentMemoryReview.proposals(from: raw, in: snapshot)
            context = snapshot
            if proposals.isEmpty { notice = "Modellen fandt ingen nye oplysninger at foreslå." }
        } catch is CancellationError {
            return
        } catch {
            notice = error.localizedDescription
        }
    }

    private func approve(_ proposal: AgentMemoryReview.Proposal) {
        do {
            guard let store = agent.store, let context else { throw PhoneAgentError.missing }
            guard PhoneAgentToolAccess.allowed("memory_search", owner: owner),
                  proposal.operation == .forget || PhoneAgentToolAccess.allowed("memory_remember", owner: owner) else {
                throw PhoneAgentError.invalid("Denne AI har ikke tilladelse til at gemme hukommelse.")
            }
            try store.approveMemoryReview(proposal, in: context, owner: owner)
            proposals.removeAll { $0.id == proposal.id }
            agent.reload()
            notice = "Hukommelsen er opdateret."
        } catch {
            proposals.removeAll { $0.id == proposal.id }
            notice = error.localizedDescription
        }
    }
}

@MainActor private struct PhoneTaskPCHandoff: View {
    private struct Approval: Identifiable {
        let id = UUID()
        let origin: PCChatOutbox.TaskOrigin
        let address: String
        let targetID: String
        let reviewedAnswer: String
    }

    let task: AgentRecord
    @AppStorage(Pairing.addressKey) private var pairingAddress = ""
    @Environment(\.fadedPalette) private var palette
    @State private var activePC: LiveAPI?
    @State private var entries: [PCChatOutbox.Entry] = []
    @State private var approval: Approval?
    @State private var removing: PCChatOutbox.Entry?
    @State private var problem: String?
    private let outbox = PCChatOutbox()

    private var origin: PCChatOutbox.TaskOrigin {
        .init(taskID: task.id, owner: task.owner, revision: task.revision ?? 0)
    }

    var body: some View {
        Group {
            if task.state == .completed && !task.answer.isEmpty || !entries.isEmpty {
                Section("Overdrag til PC") {
                    if task.state == .completed, !task.answer.isEmpty, !entries.contains(where: { $0.taskOrigin == origin }) {
                        if let activePC {
                            Button("Gennemgå et uddrag til PC", systemImage: "desktopcomputer") {
                                approval = Approval(origin: origin, address: activePC.server.address,
                                                    targetID: activePC.queueTargetID, reviewedAnswer: task.answer)
                            }
                        } else { Text("Forbind en PC for at vælge, hvor uddraget skal sendes.").foregroundStyle(.secondary) }
                    }
                    ForEach(entries.reversed()) { entry in row(entry) }
                    if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
        .task(id: pairingAddress) { activePC = PCChatOutbox.pairedPC(); reload() }
        .onReceive(NotificationCenter.default.publisher(for: PCChatOutbox.didChange)) { _ in reload() }
        .sheet(item: $approval) { review($0) }
        .confirmationDialog("Fjern overdragelse fra iPhone?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                Button("Fjern", role: .destructive) {
                    if let removing, let origin = removing.taskOrigin {
                        do { try outbox.removeHandoff(removing.id, origin: origin); reload() }
                        catch { problem = "Overdragelsen kunne ikke fjernes. Prøv igen." }
                    }
                    removing = nil
                }
                Button("Behold", role: .cancel) {}
            }
    }

    @ViewBuilder private func row(_ entry: PCChatOutbox.Entry) -> some View {
        let delivering = PCChatOutbox.isDelivering(entry.id)
        VStack(alignment: .leading, spacing: 8) {
            Label(status(entry, delivering: delivering), systemImage: entry.state == .completed ? "checkmark.circle" : "desktopcomputer")
                .font(.subheadline)
            if let revision = entry.taskOrigin?.revision {
                Text("Revision \(revision) · \(entry.address)").font(.caption).foregroundStyle(.secondary)
            }
            if entry.state == .completed {
                let turn = ChatTurn(id: entry.id, prompt: entry.prompt, reply: entry.reply ?? "",
                                    notice: (entry.reply ?? "").isEmpty ? "PC’en afsluttede uden svartekst." : nil,
                                    source: "PC", createdAt: entry.createdAt, replyModelID: entry.replyModelID)
                ChatMessageRow(turn: turn, userBubbleWidth: 420, accent: palette.cyan, attribution: "PC",
                               icon: "desktopcomputer", showsTime: false, showsWordCount: false, readAlong: nil,
                               isSpeaking: false, copyPrompt: { UIPasteboard.general.string = entry.prompt },
                               reviseImage: { _ in }, replyActions: { EmptyView() }, noticeActions: { EmptyView() })
            }
            if entry.state != .removed && !delivering {
                Button(entry.state == .waiting ? "Annullér overdragelsen" : "Fjern overdragelsen herfra",
                       systemImage: "trash", role: .destructive) { removing = entry }
            }
        }
    }

    private func status(_ entry: PCChatOutbox.Entry, delivering: Bool) -> String {
        if delivering { return "Forsøger at sende til den valgte PC" }
        switch entry.state {
        case .waiting:
            if entry.taskOrigin != origin || task.state != .completed { return "Opgaven er ændret. Uddraget sendes ikke." }
            if activePC?.queueTargetID != entry.targetID { return "Venter på den oprindeligt valgte PC-forbindelse" }
            return "I kø til den valgte PC"
        case .completed: return "Svar fra PC’en"
        case .attempted, .review: return "Uafklaret, om PC’en modtog uddraget"
        case .blocked: return "Opgaven eller forbindelsen er ændret. Uddraget blev stoppet."
        case .removed: return "Overdragelsen er fjernet fra iPhone"
        }
    }

    private func review(_ approval: Approval) -> some View {
        PhoneTaskPCHandoffReview(address: approval.address, reviewedAnswer: approval.reviewedAnswer) { text in
            guard PhoneAgentCoordinator.shared.canHandOff(approval.origin) else {
                return "Opgaven er ændret. Åbn en ny gennemgang fra det aktuelle resultat."
            }
            guard let pc = PCChatOutbox.pairedPC(), pc.server.address == approval.address, pc.queueTargetID == approval.targetID else {
                return "PC-forbindelsen er ændret. Åbn en ny gennemgang for den valgte PC."
            }
            do {
                _ = try outbox.enqueueHandoff(approval.origin, address: approval.address, targetID: approval.targetID, text: text)
                reload()
                return nil
            } catch PCChatOutbox.Failure.alreadyHandedOff {
                return "Denne opgaveversion er allerede overdraget."
            } catch PCChatOutbox.Failure.full {
                return "PC-udbakken er fuld. Fjern en gammel overdragelse eller besked, og prøv igen."
            } catch {
                return "Uddraget kunne ikke lægges i PC-udbakken."
            }
        }
    }

    private func reload() {
        do { entries = try outbox.handoffs(taskID: task.id, owner: task.owner) }
        catch { problem = "PC-udbakken kunne ikke læses." }
    }
}

@MainActor private struct PhoneTaskPCHandoffReview: View {
    let address: String
    let reviewedAnswer: String
    let approve: (String) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var problem: String?

    private var cleanText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                LabeledContent("Valgt PC", value: address)
                Section("Uddrag til PC’en") {
                    TextField("Indsæt eller skriv det uddrag, PC’en skal bruge", text: $text, axis: .vertical)
                        .lineLimit(5...12)
                    if text.isEmpty {
                        Button("Brug svaret som kladde", systemImage: "doc.on.clipboard") { text = reviewedAnswer }
                    }
                    Text("Kun teksten i feltet sendes. Svaret vises i denne iPhone-opgave.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if cleanText.unicodeScalars.count > 2_000 {
                        Text("Forkort uddraget til højst 2.000 tegn.").font(.footnote)
                    }
                    if let problem { Text(problem).font(.footnote) }
                }
            }
            .scrollContentBackground(.hidden).background { FadedBackground() }
            .navigationTitle("Gennemgå overdragelse").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Godkend til PC") {
                        problem = approve(cleanText)
                        if problem == nil { dismiss() }
                    }.disabled(!(1...2_000).contains(cleanText.unicodeScalars.count))
                }
            }
        }
        .privacySensitive()
    }
}


/// Shows only the on-device agent's actual catalog. The Windows session has its
/// own access checks and is never needed to manage a phone tool.
@MainActor struct PhoneToolPermissionsView: View {
    let owner: UUID
    @State private var access: AgentToolPolicy
    @State private var query = ""
    // Plan 4 runde A (02D): tidspunkt for seneste genforbindelse/tjek af
    // værktøjslisten, så det kan ses, at listen er frisk.
    @State private var lastChecked: Date?
    @Environment(\.scenePhase) private var phase

    init(owner: UUID) {
        self.owner = owner
        _access = State(initialValue: PhoneAgentToolAccess.policy(owner: owner))
    }

    private func title(_ name: String) -> String {
        PhoneAgentTools.specs.first(where: { $0.name == name })?.title ?? name
    }

    var body: some View {
        let catalog = access.catalog(PhoneAgentTools.specs, web: AgentInternetTools.phoneWebAvailable,
                                     mail: AgentInternetTools.phoneMailAvailable)
        let active = Set(catalog.map(\.name))
        List {
            Section {
                MuseControlLabel(title: "\(active.count) af \(PhoneAgentTools.specs.count) værktøjer på iPhone", icon: "iphone")
                // 02D: genforbindelse samme sted som listen — politik og
                // tilgængelighed læses igen med det samme, uden at udførte
                // trin eller fravalg ændres.
                Button {
                    reload()
                    lastChecked = .now
                } label: {
                    MuseControlLabel(title: "Tjek adgang igen", icon: "lock.shield")
                }.buttonStyle(MusePress())
                if let lastChecked {
                    Text("Sidst tjekket " + lastChecked.formatted(date: .omitted, time: .standard))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Slår du et værktøj fra, stopper bottens aktive iPhone-opgaver straks. Tidligere svar og trin bevares.")
                Text("iOS kan bede om adgang. Gmail kræver en konto. “Kræver dit ja” venter på dig.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(PhoneAgentToolAccess.groups, id: \.self) { group in
                groupSection(group, active: active)
            }
            Section("Grundfunktioner på iPhone") {
                ForEach(PhoneAgentTools.specs.filter { AgentToolPolicy.group($0.name) == nil }, id: \.name) { item in
                    Text(item.title)
                }
            }
            Section("Kræver en tilsluttet PC") {
                Label("Windows-skrivebord og PC-programmer", systemImage: "desktopcomputer")
                Text("Adgang til Windows styres separat ved forbindelse til din PC. Dine valg her ændrer ikke den forbindelse.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .searchable(text: $query, prompt: "Søg efter et værktøj")
        .scrollContentBackground(.hidden).background { FadedBackground() }
        .navigationTitle("Værktøjer og adgang").navigationBarTitleDisplayMode(.inline)
        .onAppear { reload() }
        .onChange(of: phase) { _, value in if value == .active { reload() } }
    }

    private func reload() { access = PhoneAgentToolAccess.policy(owner: owner) }

    @ViewBuilder private func groupSection(_ group: String, active: Set<String>) -> some View {
        let tools = PhoneAgentTools.specs.filter { AgentToolPolicy.group($0.name) == group }
        let visible = tools.filter { query.isEmpty || group.localizedStandardContains(query)
            || $0.name.localizedStandardContains(query) || $0.title.localizedStandardContains(query) }
        let count = tools.filter { active.contains($0.name) }.count
        let enabled = !access.deniedGroups.contains(group)
        if !visible.isEmpty {
            Section {
                Toggle("Tillad gruppen", isOn: Binding(get: { enabled }, set: {
                    PhoneAgentToolAccess.set(group, owner: owner, enabled: $0)
                    reload()
                }))
                if enabled {
                    ForEach(visible, id: \.name) { item in row(item, active: active.contains(item.name)) }
                } else {
                    Text("Gruppen er slået fra. Dine valg for de enkelte værktøjer er gemt.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: { Text("\(group) · \(count) af \(tools.count)") }
        }
    }

    private func row(_ item: AgentToolSpec, active: Bool) -> some View {
        let enabled = !access.deniedTools.contains(item.name)
        let missing = access.dependenciesOff(item.name).map { title($0) }
        let location = AgentToolPolicy.location(item.name)
        return Toggle(isOn: Binding(get: { enabled }, set: {
            PhoneAgentToolAccess.setTool(item.name, owner: owner, enabled: $0)
            reload()
        })) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                Label(location.rawValue + (item.approval ? " · Kræver dit ja" : (item.changesData ? " · Gemmer data" : "")),
                      systemImage: location == .local ? "iphone" : "globe")
                    .font(.caption).foregroundStyle(.secondary)
                if enabled && !active {
                    Text(missing.isEmpty ? "Forbindelsen mangler" : "Kræver også " + missing.joined(separator: " og "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

@MainActor struct PhoneAgentComputerPanel: View {
    let bot: VillageBot
    let api: LiveAPI?
    @Binding var request: String
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var accepted: UUID?
    @State private var starting = false
    @State private var problem: String?
    @State private var showPages = false
    @State private var instagramRequest: String?
    @AppStorage(PhoneResultPin.key) private var pinned = "{}"
    private var current: AgentRecord? {
        let owned = agent.records.filter { $0.owner == bot.id }
        return owned.first { $0.id == accepted } ?? AgentWorkProjection.ordered(owned).first
    }

    private func start() {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !starting else { return }
        if let kind = ChatInstagramPolicy.request(text) {
            guard bot.id != VillageBot.lumiID, bot.id != ChatView.mainPreferenceOwnerID else {
                problem = "Vælg en af dine gemte agenter til Instagram."
                return
            }
            problem = ChatInstagramPolicy.refusal(kind, prompt: text, demo: false, privateChat: false,
                                                 photo: false, otherAttachment: false)
            if problem == nil { instagramRequest = text }
            return
        }
        starting = true
        problem = nil
        let owner = bot.id
        Task {
            defer { starting = false }
            do {
                _ = try await agent.respond(owner: owner, goal: text, prompt: text,
                    model: PhoneModels.readyTextModel(for: owner), history: [], registered: { id in
                        accepted = id
                        if request.trimmingCharacters(in: .whitespacesAndNewlines) == text { request = "" }
                    })
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    private func activity(_ task: AgentRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink {
                PhoneAgentTaskDetail(id: task.id, owner: bot.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label(task.cloudProvider.map { "Cloud · " + $0 } ?? "iPhone",
                          systemImage: task.cloudProvider == nil ? "iphone" : "cloud").font(.caption)
                    Text(task.goal).font(.headline).lineLimit(2)
                    Text(task.message).font(.subheadline).lineLimit(3)
                    if task.state == .completed && task.chatResult != task.message {
                        Text(String(task.chatResult.prefix(380))).font(.subheadline).lineLimit(5)
                    }
                    Text("Senest registreret " + task.updated.formatted())
                        .font(.caption).foregroundStyle(.secondary)
                    Label(actionTitle(task.state), systemImage: "chevron.right.circle")
                        .font(.subheadline.weight(.semibold)).padding(.top, 4)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if task.state == .running || task.state == .queued {
                Button("Stop og gem", systemImage: "pause.circle") {
                    guard agent.records.contains(where: { $0.id == task.id && $0.owner == bot.id &&
                        ($0.state == .running || $0.state == .queued) }) else { return }
                    agent.stop(task.id)
                }.frame(minHeight: 44)
            } else if (task.state == .needsHelp || task.state == .paused) &&
                        agent.queuedMessages[task.id]?.kind != .correction {
                PhoneStepActions(task: task).id(task.id)
            }
        }.padding(12).fadedGlassSurface(radius: 16)
    }

    private func actionTitle(_ state: AgentRecord.State) -> String {
        switch state {
        case .running: "Følg arbejdet"
        case .queued: "Åbn opgave i kø"
        case .awaitingApproval: "Gennemgå og vælg"
        case .paused: "Åbn gemt trin"
        case .needsHelp: "Se hvad der mangler"
        case .completed: "Åbn resultat"
        }
    }

    var body: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("Arbejde på iPhone", systemImage: "iphone").font(.headline)
                if let task = current { activity(task) }
                if PhoneResultPin.id(for: bot.id, in: pinned) != current?.id {
                    PinnedPhoneResult(owner: bot.id)
                }
                if bot.id == VillageBot.lumiID {
                    Text("Arbejdsopgaver her gemmes separat. Lumis private samtale og valgte stemme fortsætter som før.").font(.caption).foregroundStyle(.secondary)
                }
                TextField("Ny opgave til \(bot.name)", text: $request, axis: .vertical)
                    .lineLimit(2...6)
                    .padding(12).fadedGlassSurface(radius: 12)
                FadedPrimaryButton(starting ? "Arbejder på iPhone…" : "Start på iPhone", icon: "play.fill") { start() }
                    .disabled(starting || request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let problem { FadedDetailText(problem) }
                PhoneAgentTaskButton(owner: bot.id, api: api)
                if bot.id != VillageBot.lumiID && PhoneAgentToolAccess.enabled("Pages", owner: bot.id) {
                    Button { showPages = true } label: {
                        MuseControlLabel(title: "Pages for " + bot.name, icon: "doc.richtext")
                    }.buttonStyle(MusePress())
                }
                NavigationLink { AgentPhoneChat(bot: bot, api: api, startsOnPhone: true) } label: {
                    MuseControlLabel(title: "Samtale med " + bot.name, icon: "pencil.line")
                }.buttonStyle(MusePress())
                NavigationLink { AgentWorkspaceView(bot: bot, api: nil, model: PhoneModels.readyTextModel(for: bot.id), startsWithFiles: true) } label: {
                    MuseControlLabel(title: "Mine filer på iPhone", icon: "archivebox")
                }.buttonStyle(MusePress())
                NavigationLink {
                    PhoneToolPermissionsView(owner: bot.id)
                } label: {
                    MuseControlLabel(title: "Værktøjer og adgang", icon: "slider.horizontal.3")
                }.buttonStyle(MusePress())
                FadedDetailText("Den lokale model arbejder uden PC. Opslag på nettet og i din mail kræver internet og adgang.")
            }
        }
        .sheet(isPresented: Binding(get: { instagramRequest != nil }, set: { if !$0 { instagramRequest = nil } })) {
            if let text = instagramRequest, bot.id != VillageBot.lumiID {
                AgentPhoneChat(bot: bot, api: api, startsOnPhone: true, instagramPrompt: text).id(bot.id)
            }
        }
        .sheet(isPresented: $showPages) {
            AssistantPagesView(owner: bot.id) { id in
                try await AssistantPageUpdates.refresh(id: id, owner: bot.id)
            }
        }
    }
}

@MainActor struct VillagePhoneWorkPanel: View {
    let bots: [VillageBot]
    let api: LiveAPI?
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    var body: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Virkelige opgaver").font(.headline)
                Text("Livet på kortet er simuleret. Arbejdet her kommer fra gemte iPhone-hændelser.").font(.caption).foregroundStyle(.secondary)
                activityOverview
                ForEach(Array(AgentWorkProjection.ordered(agent.records).prefix(12))) { task in
                    taskRow(task)
                }
                if agent.records.count > 12 {
                    NavigationLink("Alle gemte opgaver · \(agent.records.count)") {
                        List { ForEach(AgentWorkProjection.ordered(agent.records)) { task in taskRow(task) } }
                            .navigationTitle("Virkelige opgaver").scrollContentBackground(.hidden).background { FadedBackground() }
                    }
                }
                if agent.records.isEmpty { Text("Ingen rigtige opgaver endnu. Start i chat eller besøg en bots computer.") }
            }
        }
    }
    @ViewBuilder private var activityOverview: some View {
        let owners = Set(bots.map(\.id)).union([ChatView.mainPreferenceOwnerID])
        let activity = AgentWorkProjection.activity(owners: owners, tasks: agent.records)
        if !activity.isEmpty {
            DisclosureGroup("Status pr. AI") {
                ForEach(activity) { item in
                    NavigationLink { PhoneAgentTaskDetail(id: item.taskID, owner: item.owner) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bots.first { $0.id == item.owner }?.name ?? "FadedAI")
                                .font(.subheadline.weight(.semibold))
                            Text(activityText(item)).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                }
            }
        }
    }

    private func activityText(_ item: AgentWorkProjection.Activity) -> String {
        [(item.running, "i gang"), (item.waitingForInput, "afventer"), (item.queued, "i kø"), (item.paused, "pauset")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" }
            .joined(separator: " · ")
    }

    private func taskRow(_ task: AgentRecord) -> some View {
        NavigationLink { PhoneAgentTaskDetail(id: task.id, owner: task.owner) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text((bots.first { $0.id == task.owner }?.name ?? "FadedAI") + " · " + (task.cloudProvider.map { "Cloud · " + $0 } ?? "iPhone")).font(.subheadline.bold())
                Text(task.goal).font(.subheadline).lineLimit(2)
                Text(task.message).font(.caption)
                Text("Senest registreret " + task.updated.formatted()).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }
}


/// Both composers expose controls from the same owner-bound phone journal.
@MainActor struct ChatInlineTaskButton: View {
    let id: UUID
    let owner: UUID
    @Environment(\.fadedPalette) private var palette
    @ObservedObject private var coordinator = PhoneAgentCoordinator.shared
    @State private var showsTask = false

    var body: some View {
        if let task = coordinator.records.first(where: { $0.id == id && $0.owner == owner }) {
            Button {
                showsTask = true
            } label: {
                HStack(spacing: 8) {
                    Label(task.state == .awaitingApproval ? "Afventer dig" : "Se opgave",
                          systemImage: task.state == .awaitingApproval ? "hand.raised" : "list.bullet.rectangle")
                    Image(systemName: "arrow.right").font(.caption.bold()).accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .foregroundStyle(palette.onIris)
                .background(palette.iris, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityValue(task.message)
            .sheet(isPresented: $showsTask) {
                NavigationStack {
                    PhoneAgentTaskDetail(id: id, owner: owner)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Luk") { showsTask = false }
                            }
                        }
                }
            }
        }
    }
}

@MainActor struct PhoneAgentLiveControls: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var size

    private func reviewCard(_ task: AgentRecord) -> some View {
        Button {
            selected = Selected(id: task.id, owner: task.owner)
        } label: {
            HStack(spacing: 12) {
                if !size.isAccessibilitySize {
                    Image(systemName: "checkmark.shield")
                        .font(.title).foregroundStyle(palette.cyan)
                        .shadow(color: palette.cyan.opacity(0.45), radius: 6)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Se handling").font(.headline).foregroundStyle(palette.text)
                    Text(task.message).font(.caption).foregroundStyle(palette.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").foregroundStyle(palette.cyan)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .background { ChatGlassSurface(radius: 16, colors: [palette.cyan, palette.purple]) }
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(LinearGradient(colors: [palette.cyan, palette.purple],
                                                 startPoint: .leading, endPoint: .trailing), lineWidth: 1.3)
                    .shadow(color: palette.cyan.opacity(0.36), radius: 6)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Gennemgå oplysningerne, før du godkender eller afviser.")
        .padding(.horizontal, FadedSpacing.edge).padding(.top, FadedSpacing.xs)
    }

    private struct Selected: Identifiable {
        let id: UUID
        let owner: UUID
    }

    let id: UUID?
    let owner: UUID
    @ObservedObject private var coordinator = PhoneAgentCoordinator.shared
    @State private var selected: Selected?

    // Ekstra friktion (02): et fejlet opslag kan prøves igen direkte i
    // chatlinjen — samme genbrugte genoptagelse som PhoneStepActions
    // (kun det fejlede trin, kvitteringer bevares) — i stedet for først
    // at åbne opgavedetaljen.
    @State private var retryProblem: String?

    var body: some View {
        VStack(spacing: 0) {
            if let id, let task = coordinator.records.first(where: { $0.id == id && $0.owner == owner }),
               [.queued, .running, .awaitingApproval].contains(task.state)
                || ((task.state == .paused || task.state == .needsHelp)
                    && task.retryableRead(using: PhoneAgentToolAccess.catalog(owner: owner)) != nil) {
                if palette.isDark && task.state == .awaitingApproval {
                    reviewCard(task)
                } else {
                HStack(spacing: FadedSpacing.s) {
                    Image(systemName: task.state == .awaitingApproval ? "hand.raised" : "list.bullet.rectangle")
                        .accessibilityHidden(true)
                    Text(task.message)
                        .font(.caption)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.updatesFrequently)
                    if (task.state == .paused || task.state == .needsHelp),
                       let call = task.retryableRead(using: PhoneAgentToolAccess.catalog(owner: owner)) {
                        Button("Prøv det fejlede trin igen", systemImage: "arrow.clockwise") {
                            do { try coordinator.continueStep(task, action: .retry(call.id)); retryProblem = nil }
                            catch { retryProblem = error.localizedDescription }
                        }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                    }
                    Button(task.state == .awaitingApproval ? "Se handling" : "Ret opgaven",
                           systemImage: task.state == .awaitingApproval ? "arrow.right" : "pencil") {
                        selected = Selected(id: task.id, owner: task.owner)
                    }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    if task.state != .awaitingApproval && task.state != .paused && task.state != .needsHelp {
                        Button("Stop og gem", systemImage: "pause.circle") { coordinator.stop(id) }
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, FadedSpacing.m)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, FadedSpacing.edge)
                .padding(.top, FadedSpacing.xs)
                }
                if let retryProblem {
                    Text(retryProblem).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, FadedSpacing.edge)
                }
            }
        }
        .sheet(item: $selected) { target in
            NavigationStack {
                PhoneAgentTaskDetail(id: target.id, owner: target.owner, startsInCorrection: true)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { selected = nil } } }
            }
        }
    }
}

@MainActor private struct PhoneCanvasButton: View {
    let task: AgentRecord
    @State private var opened: AgentRecord?
    var body: some View {
        Button { opened = task } label: {
            MuseControlLabel(title: "Åbn i Canvas", icon: "pencil.line")
        }.buttonStyle(MusePress())
            .fullScreenCover(item: $opened) { snapshot in
                NavigationStack { PhoneAnswerCanvas(source: snapshot) }
            }
    }
}

@MainActor private struct PhoneAnswerCanvas: View {
    let source: AgentRecord
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var tab = 0
    @State private var saved: AgentWorkspace.File?
    @State private var title = ""
    @State private var draft = ""
    @State private var loaded = false
    @State private var message: String?
    @State private var exit = false
    @State private var deleting = false
    @State private var reloading = false
    @State private var selection = ""
    @State private var marked: TextSelection?
    @State private var focus: WorkspaceExcerpt?
    @State private var undoEdit: WorkspaceExcerpt.Undo?
    @State private var request = ""
    @State private var replacement = ""
    @State private var working = false
    @State private var suggestionTask: Task<Void, Never>?
    @State private var conflict: AgentWorkspace.File?
    private var workspace: AgentWorkspace { AgentWorkspace(botID: source.owner) }
    private var revision: Int { source.revision ?? 0 }
    private var defaultTitle: String { "Canvas · " + String(source.goal.prefix(75)) }
    private var dirty: Bool { draft != (saved?.text ?? source.answer) || title != (saved?.name ?? defaultTitle) }
    private var permitted: Bool {
        source.owner != VillageBot.lumiID && PhoneAgentToolAccess.allowed("document_create", owner: source.owner)
    }
    private var current: Bool {
        agent.records.contains { $0.id == source.id && $0.owner == source.owner && $0.revision == source.revision &&
            $0.state == .completed && $0.answer == source.answer && $0.deletedResults.isEmpty }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                Label("iPhone · svarversion \(revision + 1)", systemImage: "iphone")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(palette.cyan)
                if !current { Text("Opgaven er ændret eller fjernet. Kopiér evt. din kladde, og åbn den nyeste udgave.") }
                if !permitted { Text("Filadgang er slået fra for denne AI.") }
                if let message { Text(message).font(.footnote).accessibilityAddTraits(.updatesFrequently) }
                if loaded {
                    Picker("Værktøj", selection: $tab) {
                        Text("Skriv").tag(0)
                        Text("Sammenlign").tag(1)
                        Text("Grundlag").tag(2)
                    }.pickerStyle(.segmented)
                    switch tab {
                    case 1: comparison
                    case 2: evidence
                    default: editor
                    }
                    if current, source.isSharedExcerpt != true {
                        NavigationLink {
                            PhoneReviewPanel(source: source)
                        } label: { Label("Få en vurdering af det oprindelige svar", systemImage: "person.2") }
                    }
                    if saved != nil {
                        Button("Slet Canvas-kopien", systemImage: "trash", role: .destructive) { deleting = true }
                            .frame(minHeight: 44)
                    }
                }
            }.padding(FadedSpacing.edge).frame(maxWidth: 760, alignment: .leading)
        }
        .background { FadedBackground(variant: .pages) }
        .navigationTitle("Canvas").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Luk") { if dirty && loaded { exit = true } else { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Gem") { save() }.disabled(!loaded || !current || !permitted || working || (!dirty && saved != nil))
            }
        }
        .interactiveDismissDisabled(dirty || working)
        .onAppear { if !loaded { load() } }
        .onChange(of: draft) { _, value in
            if let focus, !focus.source.utf8.elementsEqual(value.utf8) { clearExcerpt() }
            if let undoEdit, undoEdit.restore(in: value) == nil { self.undoEdit = nil }
        }
        // Keep the selected range alive while its review destination is pushed.
        .onDisappear {
            suggestionTask?.cancel()
            suggestionTask = nil
            working = false
        }
        .confirmationDialog("Luk uden at gemme ændringerne?", isPresented: $exit, titleVisibility: .visible) {
            Button("Kassér kladde", role: .destructive) { dismiss() }
        }
        .confirmationDialog("Slet denne Canvas-fil, dens kladde og tidligere udgaver? Det oprindelige svar og andre filer bevares.", isPresented: $deleting, titleVisibility: .visible) {
            Button("Slet Canvas-kopi", role: .destructive) { remove() }
        }
        .confirmationDialog("Genindlæs den gemte tekst og kassér kladden?", isPresented: $reloading, titleVisibility: .visible) {
            Button("Genindlæs", role: .destructive) { load() }
        }
    }

    @ViewBuilder private var editor: some View {
        TextField("Dokumentnavn", text: $title).textFieldStyle(.fadedTask)
        TextEditor(text: $draft, selection: $marked).scrollContentBackground(.hidden).frame(minHeight: 280)
            .padding(12).fadedGlassSurface(radius: 18).accessibilityLabel("Redigér kopien")
        Text("\(draft.split(whereSeparator: \.isWhitespace).count) ord · " + (saved == nil ? "Ikke gemt" : dirty ? "Ugemte ændringer" : "Gemt i denne AIs filer"))
            .font(.caption).foregroundStyle(palette.secondary)
        if let undoEdit, undoEdit.restore(in: draft) != nil {
            Button("Fortryd seneste rettelse", systemImage: "arrow.uturn.backward") {
                guard let original = undoEdit.restore(in: draft) else { return }
                clearExcerpt()
                draft = original
                self.undoEdit = nil
                message = "Rettelsen i kladden er fortrudt."
            }
            .disabled(working || !current || !permitted)
            .frame(minHeight: 44)
        }
        excerptEditor
        if let conflict {
            DisclosureGroup("Filen er også rettet et andet sted · se den gemte version") {
                Text(conflict.text).textSelection(.enabled)
                Button("Gem min kladde i stedet · behold filens forrige version") { save(over: conflict) }
                    .disabled(!current || !permitted || working)
            }
        }
        Text("Gem opretter eller retter en separat fil i AI’ens arbejdsrum. Det oprindelige svar bevares.")
            .font(.footnote).foregroundStyle(palette.secondary)
        Button("Genindlæs", systemImage: "arrow.clockwise") { if dirty { reloading = true } else { load() } }
        DisclosureGroup("Indsæt fra et andet svar hos denne AI") {
            let options = agent.records.filter { $0.owner == source.owner && $0.state == .completed &&
                $0.id != source.id && !$0.answer.isEmpty && $0.deletedResults.isEmpty && !$0.hasUncertainChange }
            if options.isEmpty { Text("Ingen andre svar her endnu.").foregroundStyle(palette.secondary) }
            ForEach(options.prefix(12)) { item in
                DisclosureGroup(String(item.goal.prefix(70))) {
                    Text(item.answer).textSelection(.enabled)
                    Button("Indsæt nederst", systemImage: "plus") {
                        draft += "\n\n" + item.answer
                    }.disabled(draft.count + item.answer.count + 2 > 80_000)
                }.padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder private var excerptEditor: some View {
        if let focus {
            FadedCard {
                VStack(alignment: .leading, spacing: 10) {
                    FadedSectionLabel(location(focus))
                    Text(focus.text).textSelection(.enabled)
                    let mayReview = agent.reviewOptions(for: source)[source.owner] != nil
                    if mayReview {
                        selectionActions
                    }
                    TextField("Fx gør sætningen kortere", text: $request, axis: .vertical)
                        .textFieldStyle(.fadedTask).disabled(working)
                    if mayReview {
                        Button(working ? "Arbejder på iPhone…" : "Foreslå rettelse på iPhone", systemImage: "pencil") {
                            suggest(focus)
                        }.disabled(working || !current || !permitted || !(1...600).contains(request.trimmingCharacters(in: .whitespacesAndNewlines).count))
                        Text("Kun markeringen og dit ønske bruges. Kontrollér navne, tal og aftaler i forslaget.").font(.caption)
                    } else {
                        Text("Ingen lokal tekstmodel er klar. Du kan rette markeringen her.").font(.footnote)
                    }
                    TextField("Ny tekst eller celleværdi", text: $replacement, axis: .vertical)
                        .textFieldStyle(.fadedTask).disabled(working)
                    if let preview = focus.preview(replacement, in: draft) {
                        editSummary(WorkspaceExcerpt.Difference(from: focus.text, to: replacement))
                        if let total = preview.total {
                            Label("Ret også summen i tabellen · " + total, systemImage: "sum")
                        }
                        if preview.changedFigures {
                            Text("Andre tal og anbefalinger bliver stående. Brug en rettelse på selve opgaven, hvis de skal vurderes igen.")
                                .font(.footnote)
                        }
                        DisclosureGroup("Se hele kladden med ændringen") { Text(preview.document).textSelection(.enabled) }
                        Button(preview.total == nil ? "Ret kun markeringen" : "Ret celle og sum") {
                            guard let checked = focus.preview(replacement, in: draft) else { return }
                            undoEdit = WorkspaceExcerpt.Undo(focus, preview: checked)
                            draft = checked.document
                            clearExcerpt()
                            message = "Rettelsen er i kladden. Tryk Gem for at beholde den."
                        }.disabled(working || !current || !permitted)
                    }
                    if current, source.isSharedExcerpt != true, let quote = focus.reviewQuote(in: source.answer) {
                        NavigationLink {
                            PhoneReviewPanel(source: source, initialQuote: quote)
                        } label: { Label("Få markeringen vurderet", systemImage: "person.2") }
                            .disabled(working)
                        Text("Du vælger selv modtager og godkender uddraget, før noget deles.")
                            .font(.footnote).foregroundStyle(palette.secondary)
                    }
                    Button("Luk markering", role: .cancel) { clearExcerpt() }
                }
            }
        } else {
            Button {
                guard let marked, case .selection(let range) = marked.indices,
                      let excerpt = WorkspaceExcerpt(draft, range: range) else {
                    message = "Markér en sætning eller en celle i kladden, højst 2.200 tegn."
                    return
                }
                focus = excerpt
                replacement = excerpt.text
                message = nil
            } label: {
                MuseControlLabel(title: "Ret markeret tekst eller celle", icon: "pencil.line")
            }.buttonStyle(MusePress()).disabled(!current || !permitted)
        }
    }

    private func location(_ excerpt: WorkspaceExcerpt) -> String {
        guard let lines = excerpt.lines else { return "Markeret i kladden" }
        return lines.lowerBound == lines.upperBound ? "Linje \(lines.lowerBound)" : "Linje \(lines.lowerBound)–\(lines.upperBound)"
    }

    // Kilde/01 SelectionActions. Presets fill the editable request only.
    // No model, write or transfer starts merely by choosing an action.
    private var selectionActions: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
            Button { request = "Forkort teksten uden at ændre betydningen." } label: {
                MuseChoice(title: "Forkort", icon: "textformat", height: 58)
            }
            Button { request = "Skriv det mere klart og konkret." } label: {
                MuseChoice(title: "Gør tydeligere", icon: "sun.max", height: 58)
            }
            Button { request = "Ret kun stavefejl, tegnsætning og grammatik." } label: {
                MuseChoice(title: "Ret sprog", icon: "books.vertical", height: 58)
            }
            Button { request = "Brug en venligere tone uden nye løfter." } label: {
                MuseChoice(title: "Venligere", icon: "heart", height: 58)
            }
        }.buttonStyle(MusePress())
        .disabled(working || !current || !permitted)
    }

    private func editSummary(_ change: WorkspaceExcerpt.Difference) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !change.removed.isEmpty {
                Label("Før", systemImage: "minus.circle").font(.caption.bold()).foregroundStyle(palette.secondary)
                Text(verbatim: change.removed).textSelection(.enabled)
            }
            if !change.inserted.isEmpty {
                Label("Efter", systemImage: "plus.circle").font(.caption.bold()).foregroundStyle(palette.cyan)
                Text(verbatim: change.inserted).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).fadedGlassSurface(radius: 16)
    }

    private func clearExcerpt() {
        suggestionTask?.cancel()
        suggestionTask = nil
        marked = nil
        focus = nil
        replacement = ""
        request = ""
        working = false
    }

    private func suggest(_ excerpt: WorkspaceExcerpt) {
        let instruction = request
        working = true
        message = nil
        suggestionTask = Task { @MainActor in
            defer { if !Task.isCancelled { working = false } }
            do {
                let text = try await agent.suggestReplacement(for: source, text: excerpt.text, instruction: instruction)
                try Task.checkCancellation()
                guard excerpt.source.utf8.elementsEqual(draft.utf8) else { return }
                replacement = text
                if text == excerpt.text { message = "Modellen foreslog ingen ændringer." }
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    @ViewBuilder private var comparison: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Oprindeligt svar")
                Text(source.answer).textSelection(.enabled)
                Button("Brug som kladde") { draft = source.answer }
            }
        }
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Min kladde")
                Text(draft).textSelection(.enabled)
                if draft == source.answer { Label("Identisk med originalen", systemImage: "equal.circle") }
            }
        }
        if let saved {
            ForEach(Array(saved.previous.reversed().enumerated()), id: \.offset) { index, text in
                DisclosureGroup("Tidligere kopi · \(index + 1)") {
                    Text(text).textSelection(.enabled)
                    Button("Brug som kladde") { draft = text; tab = 0 }
                }
            }
        }
    }

    @ViewBuilder private var evidence: some View {
        FadedSectionLabel("Find en pris, et navn eller et citat")
        TextField("Søg i bekræftede trin", text: $selection).textFieldStyle(.fadedTask)
        let receipts = source.receipts.filter {
            $0.verified && !source.deletedResults.contains($0.id) &&
                !["document_create", "run_javascript", "tool_help"].contains($0.tool) &&
                (selection.isEmpty || $0.output.localizedStandardContains(selection))
        }
        Text("Et tekstmatch viser, hvor en oplysning forekommer. Det beviser ikke alene, at påstanden er korrekt.")
            .font(.footnote).foregroundStyle(palette.secondary)
        if receipts.isEmpty { Text("Ingen match i de udførte trin.") }
        ForEach(receipts) { receipt in
            FadedCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(PhoneAgentTools.specs.first { $0.name == receipt.tool }?.title ?? receipt.tool).font(.headline)
                    if !source.currentReceipts.contains(where: { $0.id == receipt.id }) { Text("Tidligere version").font(.caption) }
                    Text(receipt.output).textSelection(.enabled)
                    PhoneReceiptLinks(task: source, receipt: receipt)
                }
            }
        }
    }

    private func load() {
        do {
            guard permitted else { throw PhoneAgentError.missing }
            clearExcerpt()
            undoEdit = nil
            conflict = nil
            saved = try workspace.canvasFile(task: source.id, revision: revision)
            draft = saved?.text ?? source.answer
            title = saved?.name ?? defaultTitle
            message = nil
            loaded = true
        } catch { message = error.localizedDescription }
    }

    private func save(over latest: AgentWorkspace.File? = nil) {
        do {
            guard permitted, current else { throw PhoneAgentError.missing }
            saved = try workspace.saveCanvas(task: source.id, revision: revision, expected: latest ?? saved, name: title, text: draft)
            undoEdit = nil
            conflict = nil
            title = saved?.name ?? title
            message = "Kopien er gemt og genlæst på iPhone."
            NotificationCenter.default.post(name: AgentWorkspaceRunner.changed, object: source.owner)
        } catch AgentWorkspace.CanvasConflict.changed {
            conflict = try? workspace.canvasFile(task: source.id, revision: revision)
            tab = 0
            message = conflict == nil ? "Filen er fjernet. Kladden er stadig her." : "Filen er ændret. Du kan sammenligne og vælge, hvilken version du vil gemme."
        } catch { message = error.localizedDescription }
    }

    private func remove() {
        do {
            guard permitted, let saved else { throw PhoneAgentError.missing }
            try workspace.removeWorkspaceFile(saved)
            NotificationCenter.default.post(name: AgentWorkspaceRunner.changed, object: source.owner)
            self.saved = nil
            load()
            message = "Kopien er slettet. Du kan oprette en ny fra originalen."
        } catch { message = error.localizedDescription }
    }
}

@MainActor private struct PhoneReviewPanel: View {
    private struct Approval: Identifiable {
        let id = UUID()
        let source: AgentRecord
        let names: [UUID: String]
        let targets: [AgentTaskStore.ReviewTarget]
        let mode: AgentTaskStore.ReviewMode
        let summaryModel: String?
        let excerpt: String
    }
    let source: AgentRecord
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var excerpt = ""
    init(source: AgentRecord, initialQuote: String = "") {
        self.source = source
        _excerpt = State(initialValue: initialQuote)
    }
    @State private var individual: [UUID: String] = [:]
    @State private var selected = Set<UUID>()
    @State private var options: [UUID: String] = [:]
    @State private var mode = AgentTaskStore.ReviewMode.challenge
    @State private var finder = ""
    @State private var assignments: [UUID: AgentTaskStore.ReviewMode] = [:]
    @State private var proposed: [UUID: AgentTaskStore.ReviewMode] = [:]
    private var visibleReviewers: [UUID] {
        options.keys.filter { id in
            selected.contains(id) || AgentTaskStore.ReviewTarget.matches(finder, fields: [
                options[id] ?? "", id == source.owner ? "samme AI" : ""
            ])
        }.sorted { ($0.uuidString) < ($1.uuidString) }
    }
    private func selectReviewer(_ id: UUID) {
        if selected.remove(id) != nil { assignments[id] = nil; individual[id] = nil; return }
        guard selected.count < 3 else { return }
        let order = AgentTaskStore.ReviewMode.allCases.filter { $0 != .team }
        assignments[id] = order.first { !assignments.values.contains($0) }
        selected.insert(id)
    }
    private func rolePicker(_ id: UUID) -> some View {
        Picker("Rolle for " + (options[id] ?? "AI"), selection: Binding(
            get: { assignments[id] ?? .challenge },
            set: { role in
                if let other = assignments.first(where: { $0.key != id && $0.value == role })?.key {
                    assignments[other] = assignments[id]
                }
                assignments[id] = role
            })
        ) {
            ForEach(AgentTaskStore.ReviewMode.allCases.filter { $0 != .team }, id: \.self) { role in
                Text(role.rawValue).tag(role)
            }
        }.pickerStyle(.menu)
    }
    @State private var approval: Approval?
    @State private var errorText: String?
    @State private var children: [AgentTaskStore.ReviewTarget] = []
    @State private var links: [AgentTaskStore.ReviewReceipt] = []

    private func reloadLinks() {
        guard !children.isEmpty else { return }
        let tickets = Set(children.map(\.ticket))
        links = ((try? agent.reviewReceipts(for: source)) ?? []).filter {
            tickets.contains($0.id) && $0.revision == (source.revision ?? 0)
        }
    }

    private func passage(for id: UUID) -> String {
        let choice = mode == .team ? individual[id] ?? excerpt : excerpt
        return choice.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func valid(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.count <= 3200 && source.answer.range(of: text, options: .literal) != nil
    }

    private var total: Int {
        Set(selected.map { passage(for: $0) }).reduce(0) { $0 + $1.unicodeScalars.count }
    }

    private var paragraphs: [String] {
        Array(source.answer.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.unicodeScalars.count <= 3200 }.prefix(24))
    }

    @ViewBuilder private func assignedPassage(_ id: UUID) -> some View {
        let name = options[id] ?? "AI"
        VStack(alignment: .leading, spacing: 8) {
            rolePicker(id)
            let parts = paragraphs
            if !parts.isEmpty {
                Menu("Vælg afsnit til " + name, systemImage: "text.quote") {
                    ForEach(parts.indices, id: \.self) { i in
                        Button { individual[id] = parts[i] } label: {
                            Text(verbatim: "\(i + 1) · " + String(parts[i].prefix(76)))
                        }
                    }
                }
            }
            if individual[id] != nil {
                TextField("Eget uddrag til " + name, text: Binding(
                    get: { individual[id] ?? "" }, set: { individual[id] = $0 }
                ), axis: .vertical)
                .lineLimit(2...8).textFieldStyle(FadedTaskFieldStyle())
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                if !valid(passage(for: id)) {
                    Text("Vælg en sammenhængende del af svaret uden at ændre ordlyden.").font(.caption)
                }
                Button("Brug fælles uddrag") { individual[id] = nil }
            } else {
                Button("Indsæt eget uddrag til " + name) { individual[id] = "" }
                Text(valid(passage(for: id)) ? "Bruger det fælles uddrag" : "Vælg et afsnit, eller udfyld det fælles uddrag.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.buttonStyle(.borderless)
    }

    private func prepareApproval() {
        let targets = selected.sorted { $0.uuidString < $1.uuidString }.map { id in
            AgentTaskStore.ReviewTarget(owner: id, model: PhoneModels.readyTextModel(for: id),
                                        assignment: mode == .team ? assignments[id] : nil,
                                        excerpt: mode == .team ? passage(for: id) : nil)
        }
        guard let first = targets.first else { return }
        approval = Approval(source: source, names: options, targets: targets, mode: mode,
                            summaryModel: mode == .team ? PhoneModels.readyTextModel(for: source.owner) : nil,
                            excerpt: passage(for: first.owner))
    }

    var body: some View {
        List {
            if children.isEmpty {
                Section("Vælg en passage fra version \((source.revision ?? 0) + 1)") {
                    Text(verbatim: source.answer).textSelection(.enabled)
                    if source.answer.unicodeScalars.count <= 3200 {
                        Button("Brug hele svaret") { excerpt = source.answer }
                    }
                    if mode == .team {
                        Text("Alle får samme uddrag, medmindre du vælger et til hver.").font(.footnote)
                    }
                    TextField("Markér, kopiér og indsæt et uddrag", text: $excerpt, axis: .vertical)
                        .lineLimit(3...10).textFieldStyle(FadedTaskFieldStyle())
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    if !valid(excerpt.trimmingCharacters(in: .whitespacesAndNewlines)) && !excerpt.isEmpty {
                        Text("Vælg ét sammenhængende uddrag fra svaret på højst 3.200 tegn.").font(.caption)
                    }
                }
                Section(mode == .team ? "Deltagere og roller" : "Uafhængig vurdering") {
                    if !proposed.isEmpty {
                        Button {
                            mode = .team
                            selected = Set(proposed.keys)
                            assignments = proposed
                            individual = individual.filter { selected.contains($0.key) }
                            finder = ""
                        } label: {
                            MuseControlLabel(title: "Foreslå hold", icon: "person.3.fill")
                        }.buttonStyle(MusePress())
                        if mode == .team && assignments == proposed {
                            Text("Skift bot eller rolle. Tjek hvert uddrag inden deling.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Opgave", selection: $mode) {
                        ForEach(AgentTaskStore.ReviewMode.allCases, id: \.self) { role in Text(role.rawValue).tag(role) }
                    }
                    if options.count > 3 {
                        TextField("Find navn eller id · valgte forbliver synlige", text: $finder)
                            .autocorrectionDisabled()
                        if visibleReviewers.isEmpty { Text("Ingen tilgængelige AI’er matcher søgningen.") }
                    }
                    ForEach(visibleReviewers, id: \.self) { id in
                        Button {
                            selectReviewer(id)
                        } label: {
                            Label((options[id] ?? "") + (id == source.owner ? " · samme AI" : ""),
                                  systemImage: selected.contains(id) ? "checkmark.circle.fill" : "circle")
                        }
                        .disabled(selected.count >= 3 && !selected.contains(id))
                        .accessibilityAddTraits(selected.contains(id) ? .isSelected : [])
                        if mode == .team && selected.contains(id) { assignedPassage(id) }
                    }
                    Text(options.isEmpty ? "Der mangler en klar lokal model eller adgang til filer." :
                         "Vælg op til tre AI’er. De læser hver sit godkendte uddrag, én ad gangen på iPhone. Ingen opslag, filer, hukommelse eller andre samtaler følger med.")
                        .font(.caption).foregroundStyle(.secondary)
                    if mode == .team, !selected.isEmpty {
                        Text("\(total) af 3.200 tegn · ens uddrag tæller én gang").font(.footnote)
                        if total > 3200 { Text("Forkort et eller flere uddrag for at fortsætte.").font(.caption) }
                    }
                    Button(action: prepareApproval) {
                        MuseControlLabel(title: "Gennemgå før deling", icon: "lock.shield")
                    }.buttonStyle(MusePress())
                        .disabled(selected.isEmpty || total > 3200 || !selected.allSatisfy { valid(passage(for: $0)) }
                            || (mode == .team && (selected.count < 2 || options[source.owner] == nil)))
                    if mode == .team {
                        Text("Vælg 2–3 bots. En optaget rolle byttes. Din første bot samler svarene.")
                            .font(.footnote)
                    }
                }
            } else {
                Section(mode == .team ? "Holdets arbejde" : "Åbn vurderinger") {
                    if links.isEmpty { Text("Delingen er ikke længere tilgængelig her.") }
                    else { PhoneReviewRows(source: source, links: links, remove: nil) }
                    Text("Hver AI har sin egen kopi under Opgaver på sin iPhone-computer. Du kan slette kopierne enkeltvis dér.").font(.footnote)
                }
            }
            if let errorText { Text(errorText).foregroundStyle(.secondary) }
        }
        .navigationTitle("Ekstra øjne")
        .scrollContentBackground(.hidden).background { FadedBackground(variant: .agents) }
        .onAppear {
            if children.isEmpty {
                let ready = agent.reviewOptions(for: source)
                options = ready
                var specialties: [UUID: String] = [:]
                for bot in VillageBot.list(from: MigratedAppData.shared.villageBots) where ready[bot.id] != nil {
                    specialties[bot.id] = [bot.specialty, bot.responsibility].compactMap { $0 }.joined(separator: " ")
                }
                proposed = AgentTaskStore.suggestedTeam(for: source, eligible: Set(ready.keys), specialties: specialties)
            } else { reloadLinks() }
        }
        .onChange(of: agent.records.map(\.id)) { _, _ in reloadLinks() }
        .onChange(of: agent.reviewLinksRevision) { _, _ in reloadLinks() }
        .sheet(item: $approval) { plan in reviewSheet(plan) }
    }

    private func reviewSheet(_ plan: Approval) -> some View {
        NavigationStack {
            List {
                Section(plan.mode.rawValue) {
                    Text("Version \((plan.source.revision ?? 0) + 1) · \(plan.targets.count) \(plan.targets.count == 1 ? "modtager" : "modtagere")")
                }.museRowSurface()
                Section("Gem en kopi hos hver AI") {
                    ForEach(plan.targets.indices, id: \.self) { i in
                        let target = plan.targets[i]
                        VStack(alignment: .leading, spacing: 6) {
                            Text((plan.names[target.owner] ?? "AI") + " · " + target.role(in: plan.mode, index: i).rawValue)
                                .font(.headline)
                            Text("iPhone · " + target.model).font(.caption).foregroundStyle(.secondary)
                            Text(verbatim: target.excerpt ?? plan.excerpt).textSelection(.enabled)
                        }
                    }
                    if let model = plan.summaryModel {
                        Text("Alle viste uddrag og vurderinger kopieres også til " + (plan.names[plan.source.owner] ?? "afsenderen") + " til ét samlet svar på iPhone med " + model + ".")
                    }
                    Text("Hvis du sletter det oprindelige svar, bevares hver selvstændig kopi.")
                    Button("Godkend og start på iPhone") {
                        guard children.isEmpty else { return }
                        do {
                            _ = try agent.startReviews(from: plan.source, text: plan.excerpt, mode: plan.mode, targets: plan.targets, names: plan.names, summaryModel: plan.summaryModel)
                            children = plan.targets
                            reloadLinks()
                            errorText = nil
                        } catch { errorText = error.localizedDescription }
                        approval = nil
                    }
                }.museRowSurface()
            }.musePageSurface().navigationTitle("Tjek delingen").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuller") { approval = nil } } }
        }
    }
}

@MainActor private struct PhoneQueueEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var problem: String?
    let save: (String) throws -> Void
    init(initial: String, save: @escaping (String) throws -> Void) {
        _text = State(initialValue: initial)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Besked i kø") {
                    TextField("Hvad skal jeg gøre?", text: $text, axis: .vertical)
                        .lineLimit(3...10)
                    Text("Senere trin bevares og får det nye resultat. Hvis køen allerede er rykket videre, gemmes ændringen ikke.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                }.museRowSurface()
            }.musePageSurface()
            .navigationTitle("Ret besked")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gem") {
                        do { try save(text); dismiss() }
                        catch { problem = error.localizedDescription }
                    }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.unicodeScalars.count > 2000)
                }
            }
        }
    }
}

@MainActor private struct PhoneRouteProgress: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false

    private func pulses(_ phase: AgentRecord.Stage.Phase) -> Bool {
        phase == .running && task.state == .running && scenePhase == .active && !reduced && !calm
    }

    private func stepColor(_ phase: AgentRecord.Stage.Phase) -> Color {
        switch phase {
        case .running, .verified: return palette.cyan
        case .unconfirmed, .paused: return palette.warning
        case .suggested, .waiting: return palette.secondary
        }
    }

    @ViewBuilder private func stepDetails(_ stage: AgentRecord.WorkItem, delivered: Set<String>) -> some View {
        if let ms = task.currentReceipts.last(where: { $0.id.uuidString == stage.id })?.receivedAtMilliseconds {
            let date = Date(timeIntervalSince1970: Double(ms) / 1_000)
            Text("Registreret " + date.formatted(date: .abbreviated, time: .standard))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        // 02B: kilde, tilladelse og konsekvens ved hvert
        // trin — fra værktøjets egen specifikation og den
        // faktiske tilladelse for denne bot, ikke gæt.
        if let spec = PhoneAgentTools.specs.first(where: { $0.name == stage.name }) {
            Text("Kilde · " + spec.summary)
                .font(.caption).foregroundStyle(.secondary)
            Text("Tilladelse · " + (PhoneAgentToolAccess.allowed(stage.name, owner: task.owner) ? "Tilladt for denne AI" : "Ikke tilladt for denne AI")
                 + (spec.approval ? " · kræver dit ja før kørsel" : ""))
                .font(.caption).foregroundStyle(.secondary)
            Text("Konsekvens · " + (spec.changesData ? "Kan ændre data" : "Kun læsning · ændrer ikke data"))
                .font(.caption).foregroundStyle(.secondary)
        }
        if delivered.contains(stage.id) {
            Label("Brugt i resultatet", systemImage: "link")
                .font(.caption.weight(.medium))
        }
    }

    let task: AgentRecord
    // Plan 4 runde A (02A): trinene er motorens faktiske trin
    // (task.workTimeline fra rigtige kvitteringer — intet opdigtet og
    // ingen hårdkodede spørgsmål). Mens opgaven kører eller venter, står
    // listen åben, så et sammensat spørgsmål kan følges trin for trin;
    // bagefter kan den foldes sammen.
    @State private var expanded: Bool
    init(task: AgentRecord) {
        self.task = task
        _expanded = State(initialValue: task.state != .completed)
    }
    private func describe(_ phase: AgentRecord.Stage.Phase) -> (String, String) {
        switch phase {
        case .suggested: return ("Foreslået", "circle.dotted")
        case .waiting: return (task.state == .awaitingApproval ? "Afventer dit ja" : "Venter", "clock")
        case .running: return ("I gang", "ellipsis.circle")
        case .verified: return ("Udført", "checkmark.circle.fill")
        case .paused: return ("På pause", "pause.circle")
        case .unconfirmed: return ("Ikke bekræftet", "exclamationmark.circle")
        }
    }
    var body: some View {
        let timeline = task.workTimeline
        let confirmed = timeline.filter { $0.phase == .verified }.count
        let title = timeline.isEmpty ? "Arbejdsplan" : "Arbejdsplan · \(confirmed) af \(timeline.count) trin bekræftet"
        DisclosureGroup(title, isExpanded: $expanded) {
            if let plan = task.workPlan {
                Text(plan.planSource == "model" ? "Planlægning · modellens forslag" : "Trin fra opgavens krav")
                    .font(.caption).foregroundStyle(.secondary)
                if let check = plan.completionCheck {
                    Text(verbatim: "Mål · " + check).font(.subheadline)
                }
            }
            let delivered = Set(task.deliverySteps.map(\.id))
            ForEach(timeline) { stage in
                let status = describe(stage.phase)
                let title = PhoneAgentTools.specs.first(where: { $0.name == stage.name })?.title ?? stage.name
                if palette.isDark {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(stage.role).font(.caption.bold())
                            stepDetails(stage, delivered: delivered)
                        }.padding(.vertical, 6)
                    } label: {
                        HStack(spacing: 8) {
                            if let index = timeline.firstIndex(where: { $0.id == stage.id }) {
                                Text("\(index + 1)").font(.caption.bold().monospacedDigit())
                                    .foregroundStyle(palette.cyan)
                                    .frame(minWidth: 22, minHeight: 22)
                                    .background(palette.cyan.opacity(0.13), in: Circle())
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).font(.subheadline).foregroundStyle(palette.text)
                                Text(status.0).font(.caption).foregroundStyle(palette.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: status.1).accessibilityHidden(true)
                                .foregroundStyle(stepColor(stage.phase))
                                .symbolEffect(.pulse, options: .repeating.speed(0.7), isActive: pulses(stage.phase))
                        }
                        .frame(minHeight: 44)
                    }
                    .padding(.horizontal, 8)
                    .background(palette.raised.opacity(0.56), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    Label {
                        VStack(alignment: .leading) {
                            Text(title)
                            Text(stage.role + " · " + status.0).font(.caption).foregroundStyle(.secondary)
                            stepDetails(stage, delivered: delivered)
                        }
                    } icon: { Image(systemName: status.1) }
                    .accessibilityElement(children: .combine)
                }
            }
            if task.hasUncertainChange {
                Label("Udfaldet er ukendt. Kontrollér handlingen, før den gentages.", systemImage: "exclamationmark.triangle")
            } else if task.state == .completed {
                VStack(alignment: .leading, spacing: 6) {
                    if task.deletedResults.contains(where: { task.deliveryEvidence?.contains($0) == true }) {
                        Label("En del af grundlaget er slettet", systemImage: "minus.circle")
                    } else if task.resultsChecked {
                        Label("Udførte trin har kvitteringer", systemImage: "checkmark.shield")
                    }
                    if task.reviewedResult == true {
                        Label("Modellen har også gennemgået indholdet", systemImage: "text.magnifyingglass")
                    }
                    if let file = task.deliveredDocumentID, delivered.contains(file.uuidString) {
                        Label("Dokumentet er gemt og læst tilbage", systemImage: "doc.badge.checkmark")
                    }
                }.font(.footnote).accessibilityElement(children: .combine)
            }
            Text("Rollerne er trin i samme opgave. En kvittering viser, hvad et værktøj har gjort.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

@MainActor private struct PhoneStepActions: View {
    let task: AgentRecord
    private struct Pick {
        let seen: AgentRecord
        let text: String
    }
    @State private var picked: Pick?
    @State private var problem: String?
    var body: some View {
        Group {
            if let question = task.openQuestion {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Vælg et svar eller skriv selv i opgaven").font(.caption).foregroundStyle(.secondary)
                    ForEach(question.options, id: \.self) { value in
                        Button { picked = Pick(seen: task, text: value) } label: {
                            Text(verbatim: value).multilineTextAlignment(.leading).frame(minHeight: 32)
                        }.buttonStyle(.bordered)
                    }
                    if let cloud = task.cloudProvider { Text("Fortsætter via " + cloud).font(.caption) }
                }
                .confirmationDialog("Brug svaret i denne opgave?",
                    isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }),
                    titleVisibility: .visible, presenting: picked) { snapshot in
                    Button("Brug svaret") { submit(snapshot.seen, .choice(snapshot.text)) }
                    Button("Annuller", role: .cancel) {}
                } message: { snapshot in
                    Text(verbatim: snapshot.text + "\nSvaret giver ingen ny tilladelse.")
                }
            } else if task.state == .needsHelp || task.state == .paused,
                      let call = task.retryableRead(using: PhoneAgentToolAccess.catalog(owner: task.owner)) {
                Button("Prøv kun det fejlede opslag igen", systemImage: "arrow.clockwise") {
                    submit(task, .retry(call.id))
                }.buttonStyle(.bordered)
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func submit(_ snapshot: AgentRecord, _ action: AgentTaskStore.Recovery) {
        do { try PhoneAgentCoordinator.shared.continueStep(snapshot, action: action); problem = nil }
        catch { problem = error.localizedDescription }
    }
}

@MainActor private struct PhoneNextMessageView: View {
    let task: AgentRecord
    let item: AgentNextMessage
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    private enum QueueChange {
        case all
        case tail(UUID)
        case step(AgentNextMessage.FollowingEdit)

        var title: String {
            switch self {
            case .all: "Fjern alle ventende beskeder i denne kø?"
            case .tail: "Fjern dette og alle efterfølgende trin?"
            case .step(.remove): "Fjern kun dette trin?"
            case .step(.move): "Flyt det ventende trin?"
            }
        }

        var verb: String {
            switch self {
            case .all: "Fjern kø"
            case .tail: "Fjern herfra"
            case .step(.remove): "Fjern trin"
            case .step(.move): "Flyt trin"
            }
        }

        var role: ButtonRole? {
            if case .step(.move) = self { return nil }
            return .destructive
        }

        var detail: String {
            switch self {
            case .all, .tail:
                "Opgaven og færdige resultater bevares."
            case .step:
                "Ventende trin bruger svaret fra det foregående trin i den nye rækkefølge. Færdige resultater bevares."
            }
        }
    }

    private struct QueueConfirmation {
        let change: QueueChange
        let seen: AgentNextMessage
    }

    private struct QueueDraft: Identifiable {
        let id: UUID
        let seen: AgentNextMessage
        let text: String
    }
    @State private var editing: QueueDraft?
    @State private var confirmation: QueueConfirmation?
    @State private var next = ""
    @State private var errorText: String?

    private var steps: [AgentNextMessage.Step] { item.following ?? [] }
    var body: some View {
        Section(item.kind == .correction ? "Gemt rettelse" : "Næste opgave i kø") {
            HStack {
                Label("1 · " + item.text, systemImage: "arrow.right.circle").textSelection(.enabled)
                Spacer()
                Button {
                    editing = .init(id: item.id, seen: item, text: item.text)
                } label: {
                    Label("Redigér første besked", systemImage: "pencil").labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }.buttonStyle(.borderless).disabled(task.hasUncertainChange)
            }
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                stepRow(step, index: index)
            }
            if item.count < 8 && !task.hasUncertainChange {
                TextField("Hvad skal ske med sidste svar?", text: $next, axis: .vertical)
                    .textFieldStyle(.fadedTask).lineLimit(1...4)
                Button {
                    do { try agent.appendStep(item, text: next); next = ""; errorText = nil }
                    catch { errorText = error.localizedDescription }
                } label: {
                    MuseControlLabel(title: "Tilføj trin \(item.count + 1)", icon: "list.bullet.clipboard")
                }.buttonStyle(MusePress()).disabled(next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("Samme bot og model bruger kun det seneste svar. Nye handlinger kræver eget ja.").font(.caption)
            if let provider = task.cloudProvider { Label("Cloud · " + provider, systemImage: "cloud") }
            if task.hasUncertainChange {
                Label("Afventer kontrol af den igangværende ændring.", systemImage: "hand.raised")
            } else if task.state != .running && task.state != .queued {
                if item.kind == .correction || task.state == .completed {
                    Button(item.kind == .correction ? "Brug rettelsen" : "Start næste opgave") { agent.applyMessage(item) }
                } else {
                    Text("Fortsæt opgaven nedenfor. Når du retter grundlaget, venter køen på det nye resultat.")
                }
            }
            if let notice = agent.notice { Text(notice).font(.footnote) }
            if let errorText { Text(errorText).font(.footnote) }
            Button("Fjern hele køen", role: .destructive) { confirm(.all) }
        }
        .sheet(item: $editing) { draft in
            PhoneQueueEditor(initial: draft.text) { value in
                try agent.editQueueText(draft.seen, step: draft.id, text: value)
            }
        }
        .confirmationDialog(confirmation?.change.title ?? "Redigér køen",
                            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
                            titleVisibility: .visible, presenting: confirmation) { action in
            Button(action.change.verb, role: action.change.role) { apply(action) }
            Button("Annuller", role: .cancel) {}
        } message: { action in
            Text(action.change.detail)
        }
    }

    private func confirm(_ change: QueueChange) {
        confirmation = QueueConfirmation(change: change, seen: item)
    }

    private func stepRow(_ step: AgentNextMessage.Step, index: Int) -> some View {
        HStack {
            Label("\(index + 2) · " + step.text, systemImage: "arrow.turn.down.right").textSelection(.enabled)
            Spacer()
            Menu {
                Button("Ret besked", systemImage: "pencil") {
                    editing = .init(id: step.id, seen: item, text: step.text)
                }.disabled(task.hasUncertainChange)
                if index > 0 {
                    Button("Flyt op", systemImage: "arrow.up") {
                        confirm(.step(.move(step.id, to: steps[index - 1].id)))
                    }
                }
                if index + 1 < steps.count {
                    Button("Flyt ned", systemImage: "arrow.down") {
                        confirm(.step(.move(step.id, to: steps[index + 1].id)))
                    }
                }
                Button("Fjern kun dette trin", systemImage: "minus.circle", role: .destructive) {
                    confirm(.step(.remove(step.id)))
                }
                if index + 1 < steps.count {
                    Button("Fjern herfra", systemImage: "trash", role: .destructive) { confirm(.tail(step.id)) }
                }
            } label: {
                Label("Redigér trin \(index + 2)", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }.buttonStyle(.borderless)
        }
    }

    private func apply(_ action: QueueConfirmation) {
        errorText = nil
        switch action.change {
        case .all: agent.discardMessage(action.seen)
        case .tail(let id): agent.removeSteps(action.seen, startingAt: id)
        case .step(let edit):
            do { try agent.editFollowing(action.seen, change: edit) }
            catch { errorText = error.localizedDescription }
        }
    }
}

@MainActor private struct PhoneCostInspector: View {
    let task: AgentRecord
    let canEdit: Bool
    let edit: (String) -> Void
    var body: some View {
        let items = AgentCostEvidence.breakdown(in: task)
        if !items.isEmpty {
            Section("Sådan er prisen regnet ud") {
                ForEach(items) { item in
                    DisclosureGroup {
                        Text(item.calculation).font(.body.monospacedDigit())
                        if let previous = item.previous { Text("Før rettelsen · " + previous).font(.caption) }
                        if let correction = item.correction {
                            Text("Din rettelse").font(.caption.bold())
                            Text(correction).textSelection(.enabled)
                        }
                        Label(item.file, systemImage: "doc.text").font(.caption.bold())
                        Text(item.source).textSelection(.enabled)
                        if canEdit && [.needsHelp, .completed, .paused].contains(task.state) {
                            Button("Skriv en rettelse", systemImage: "pencil") {
                                edit("")
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).font(.headline)
                            Text(item.amount).font(.body.monospacedDigit())
                            if item.lowest { Label("Laveste total", systemImage: "checkmark.circle").font(.caption) }
                        }
                    }
                }
            }
        }
    }
}

/// A shortcut is not a permanent grant. Re-resolve the sender's live receipt
/// and owner restrictions inside the destination, not just its list label.
@MainActor private struct PhoneReviewDestination: View {
    let source: AgentRecord
    let ticket: UUID
    let summary: Bool
    @ObservedObject private var agent = PhoneAgentCoordinator.shared

    private var target: AgentRecord? {
        guard let link = (try? agent.reviewReceipts(for: source))?.first(where: { $0.id == ticket }) else { return nil }
        let owners = Set(agent.reviewOptions(for: source).keys)
        if summary { return link.teamSummary(in: agent.records, from: source, permittedOwners: owners) }
        return link.visibleReview(in: agent.records, from: source, permittedOwners: owners)
    }

    var body: some View {
        if let target {
            AnyView(PhoneAgentTaskDetail(id: target.id, owner: target.owner))
        } else {
            Text("Delingen er ikke længere tilgængelig her.")
        }
    }
}

@MainActor private struct PhoneReviewRows: View {
    let source: AgentRecord
    let links: [AgentTaskStore.ReviewReceipt]
    let remove: ((UUID) -> Void)?
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var problem: String?

    private var current: AgentRecord? {
        agent.records.first { $0.id == source.id && $0.owner == source.owner }
    }

    private func resume(_ child: AgentRecord, ticket: UUID, summary: Bool) {
        do {
            guard let latest = current, let link = try agent.reviewReceipts(for: latest).first(where: { $0.id == ticket }),
                  link.revision == (latest.revision ?? 0), latest.deletedResults.isEmpty, !latest.hasUncertainChange
            else { throw PhoneAgentError.missing }
            let owners = Set(agent.reviewOptions(for: latest).keys)
            let allowed = summary ? link.teamSummary(in: agent.records, from: latest, permittedOwners: owners)
                                  : link.visibleReview(in: agent.records, from: latest, permittedOwners: owners)
            guard allowed == child, child.state == .paused, owners.contains(child.owner),
                  PhoneModels.readyTextModel(for: child.owner) == child.model,
                  agent.queuedMessages[child.id] == nil else {
                throw PhoneAgentError.invalid("Vurderingen, modellen eller adgangen er ændret. Åbn opgaven hos den valgte AI.")
            }
            problem = nil
            agent.resume(child.id)
        } catch { problem = error.localizedDescription }
    }

    private func status(_ task: AgentRecord) -> (String, String) {
        switch task.state {
        case .queued: ("I kø", "clock")
        case .running: ("Arbejder", "ellipsis.circle")
        case .paused: ("På pause", "pause.circle")
        case .awaitingApproval: ("Afventer godkendelse", "hand.raised")
        case .needsHelp: ("Kræver svar", "questionmark.circle")
        case .completed: ("Færdig", "checkmark.circle.fill")
        }
    }

    @ViewBuilder private func contribution(_ task: AgentRecord, link: AgentTaskStore.ReviewReceipt,
                                            name: String, summary: Bool, canResume: Bool) -> some View {
        let state = status(task)
        NavigationLink {
            PhoneReviewDestination(source: source, ticket: link.id, summary: summary)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(name + " · " + (summary ? "Holdets svar" : link.mode.rawValue)).font(.headline)
                Label(state.0, systemImage: state.1).font(.subheadline)
                Text(task.message).font(.caption).foregroundStyle(.secondary)
                if remove == nil && !task.answer.isEmpty {
                    Text(verbatim: task.answer).lineLimit(summary ? nil : 6)
                }
            }
        }
        if task.state == .paused && canResume {
            Button("Fortsæt hos " + name, systemImage: "play.circle") {
                resume(task, ticket: link.id, summary: summary)
            }.buttonStyle(.borderless)
        }
    }

    var body: some View {
        if let source = current, let first = links.first {
            let names = agent.reviewOptions(for: source)
            let owners = Set(names.keys)
            let sameVersion = first.revision == (source.revision ?? 0) && source.deletedResults.isEmpty && !source.hasUncertainChange
            if !sameVersion {
                Label("Kun version \(first.revision + 1). Ændringer deles ikke automatisk.", systemImage: "clock.arrow.circlepath")
                    .font(.footnote)
            } else if first.batchID != nil {
                if let progress = first.teamProgress(in: agent.records, from: source, links: links, permittedOwners: owners) {
                    ProgressView(value: Double(progress.ready), total: Double(progress.total)) {
                        Text("\(progress.ready) af \(progress.total) vurderinger klar")
                    }
                    if progress.ready == progress.total,
                       let child = first.visibleReview(in: agent.records, from: source, permittedOwners: owners) {
                        Button("Fortsæt fælles svar") { agent.completeTeam(child, manual: true) }.buttonStyle(.borderless)
                    }
                } else if first.awaitingTeam {
                    Text("Holdet afventer alle godkendte bidrag. Tjek adgangen hos hver AI.").font(.footnote)
                }
            }
            ForEach(links) { link in
                if let name = names[link.recipient],
                   let task = link.visibleReview(in: agent.records, from: source, permittedOwners: owners) {
                    contribution(task, link: link, name: name, summary: false, canResume: sameVersion)
                } else { Text("Vurderingen er ikke tilgængelig her.") }
                if let remove {
                    Button("Fjern genvej", role: .destructive) { remove(link.id) }.buttonStyle(.borderless)
                }
            }
            if let summary = first.teamSummary(in: agent.records, from: source, permittedOwners: owners),
               let name = names[summary.owner] {
                contribution(summary, link: first, name: name, summary: true, canResume: sameVersion)
            }
            if let problem { Text(problem).font(.footnote) }
            if first.batchID != nil, let notice = agent.notice { Text(notice).font(.footnote) }
        } else { Text("Delingen er ikke længere tilgængelig her.") }
    }
}

@MainActor private struct PhoneReviewHistory: View {
    let source: AgentRecord
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @Binding var reviews: [AgentTaskStore.ReviewReceipt]
    @State private var removing: UUID?
    @State private var problem: String?
    private struct Batch: Identifiable {
        let id: UUID
        let links: [AgentTaskStore.ReviewReceipt]
    }
    private var batches: [Batch] {
        let byBatch = Dictionary(grouping: reviews, by: { $0.batchID ?? $0.id })
        var seen = Set<UUID>()
        return reviews.compactMap { link in
            let key = link.batchID ?? link.id
            guard seen.insert(key).inserted, let members = byBatch[key] else { return nil }
            return Batch(id: key, links: members)
        }
    }

    var body: some View {
        Group {
            ForEach(batches) { batch in
                if let first = batch.links.first {
                    let title = first.batchID == nil ? "Ekstra øjne" : "Hold · " + String(batch.id.uuidString.prefix(6))
                    Section(title + " · version \(first.revision + 1)") {
                        PhoneReviewRows(source: source, links: batch.links, remove: { removing = $0 })
                    }
                }
            }
            if let problem { Text(problem).font(.footnote) }
        }
        .onChange(of: agent.reviewLinksRevision) { _, _ in reload() }
        .confirmationDialog("Fjern genvejen? En ventende sammenfatning stoppes. Allerede gemte kopier bevares hos hver AI.",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { id in
            Button("Fjern genvej", role: .destructive) {
                do { try agent.forgetReviewReceipt(id, task: source); reload() }
                catch { problem = error.localizedDescription }
            }
        }
    }

    private func reload() {
        do { reviews = try agent.reviewReceipts(for: source); problem = nil }
        catch { reviews = []; problem = error.localizedDescription }
    }
}

@MainActor private struct PhoneTaskHistoryView: View {
    let task: AgentRecord
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var history: [AgentAnswerVersion] = []
    @State private var clearing = false
    @State private var errorText: String?
    var body: some View {
        let linked = agent.records.filter { $0.owner == task.owner && ($0.id == task.parentTaskID || ($0.parentTaskID == task.id && ($0.isSharedExcerpt != true || $0.isTeamSummary == true))) }
        if !linked.isEmpty {
            Section("Sammenhæng") {
                ForEach(linked) { other in
                    NavigationLink {
                        AnyView(PhoneAgentTaskDetail(id: other.id, owner: task.owner))
                    } label: {
                        VStack(alignment: .leading) {
                            Text(other.id == task.parentTaskID ? "Udgangspunkt · version \((task.parentRevision ?? 0) + 1)" : (other.isTeamSummary == true ? "Holdets svar" : "Efterfølgende opgave")).font(.caption)
                            Text(other.goal).lineLimit(2)
                            Text(other.message).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if (task.revision ?? 0) > 0 && task.deletedResults.isEmpty {
            Section {
                DisclosureGroup("Svarhistorik") {
                    if history.isEmpty { Text("Ingen tidligere svar i arkivet.").foregroundStyle(.secondary) }
                    ForEach(history) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Version \(entry.id + 1) · " + entry.updated.formatted()).font(.caption.bold())
                            if let change = entry.change { Text(change).font(.caption).foregroundStyle(.secondary) }
                            Text(entry.answer).textSelection(.enabled)
                        }
                    }
                    if !history.isEmpty && task.state != .running && task.state != .queued {
                        Button("Ryd svararkiv", role: .destructive) { clearing = true }
                    }
                }
                if let errorText { Text(errorText).font(.footnote) }
            }
            .task(id: task.revision) {
                do { history = try agent.versions(for: task) } catch { errorText = error.localizedDescription }
            }
            .confirmationDialog("Slet kun arkiverede svar? Den aktuelle opgave, arbejdsgrundlag, filer og chat bevares.", isPresented: $clearing, titleVisibility: .visible) {
                Button("Ryd svararkiv", role: .destructive) {
                    do { try agent.clearVersions(for: task); history = []; errorText = nil }
                    catch { errorText = error.localizedDescription }
                }
            }
        }
    }
}

/// Only verified source rows can produce an edit. No model-supplied action,
/// account or file path is accepted from a chat bubble.
@MainActor private struct PhonePriceActions: View {
    let task: AgentRecord
    @Environment(\.fadedPalette) private var palette
    @State private var showDetails = false
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var selected: AgentCostEvidence.Breakdown?
    @State private var editing: AgentRecord?
    @State private var amount = ""
    @State private var issue: String?
    @State private var busy = false

    var body: some View {
        let rows = AgentCostEvidence.breakdown(in: task)
        if !rows.isEmpty {
            if task.state == .completed, rows.count == 2, rows.contains(where: { $0.lowest }),
               rows.allSatisfy({ ($0.totalDKK ?? -1) >= 0 }),
               let maximum = rows.compactMap(\.totalDKK).max(), maximum > 0 {
                Button { showDetails.toggle() } label: {
                    VStack(spacing: 14) {
                        ForEach(rows) { item in
                            if let total = item.totalDKK {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(verbatim: item.name).font(.headline)
                                        Spacer(minLength: 4)
                                        Text(item.amount).monospacedDigit().layoutPriority(1)
                                    }
                                    ProgressView(value: NSDecimalNumber(decimal: total / maximum).doubleValue)
                                        .progressViewStyle(.linear)
                                        .tint(item.lowest ? palette.cyan : palette.secondary)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                    }.padding(14).fadedGlassSurface(radius: 16)
                }.buttonStyle(.plain)
                    .accessibilityHint("Vis eller skjul beregning og fragt")
            }
            DisclosureGroup("Se totaler og ret fragt", isExpanded: $showDetails) {
                ForEach(rows) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: item.name).bold()
                            Spacer(minLength: 4)
                            Text(item.amount).monospacedDigit()
                        }
                        if item.lowest { Label("Laveste total", systemImage: "checkmark.circle") }
                        Text(item.calculation).font(.footnote.monospacedDigit())
                        Text(verbatim: item.file).font(.caption).foregroundStyle(.secondary)
                        if let previous = item.previous { Text("Tidligere total · " + previous).font(.caption) }
                        if agent.queuedMessages[task.id] == nil, item.canEditDelivery {
                            Button {
                                amount = ""; issue = nil; editing = task; selected = item
                            } label: {
                                Label("Ret fragt", systemImage: "pencil").frame(minHeight: 44)
                            }.buttonStyle(.borderless)
                            .accessibilityLabel("Ret fragt for " + item.name)
                        }
                    }.padding(.vertical, 6)
                }
            }
            .sheet(item: $selected) { row in
                NavigationStack {
                    Form {
                        Section("Tilbud") {
                            Text(verbatim: row.name).bold()
                            Text(row.calculation)
                            Text(verbatim: row.file).font(.footnote)
                        }.museRowSurface()
                        Section("Ny fragt i danske kroner") {
                            TextField("Fx 49,95", text: $amount).keyboardType(.decimalPad)
                            if let original = editing,
                               original == task, agent.queuedMessages[original.id] == nil {
                                if let change = AgentCostEvidence.deliveryEdit(in: original, id: row.id, amount: amount) {
                                    Text(verbatim: "Ny fragt · \(amount) DKK")
                                    Button("Beregn igen") {
                                        guard !busy else { return }
                                        busy = true
                                        Task {
                                            defer { busy = false }
                                            do {
                                                guard agent.queuedMessages[original.id] == nil else {
                                                    issue = "Der er en anden rettelse i kø. Åbn opgaven først."
                                                    return
                                                }
                                                try await agent.clarify(original, text: change, model: original.model)
                                                selected = nil
                                            } catch { issue = error.localizedDescription }
                                        }
                                    }
                                } else if !amount.isEmpty {
                                    Text("Skriv kun fragtbeløbet med højst to decimaler.")
                                }
                            } else if !busy {
                                Text("Opgaven er ændret. Luk og åbn den nyeste udgave.")
                            }
                            if busy { ProgressView("Opdaterer opgaven") }
                            if let issue { Text(issue).foregroundStyle(.red) }
                        }.museRowSurface()
                    }.musePageSurface()
                    .disabled(busy)
                    .navigationTitle("Ret fragt")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Luk") { selected = nil }.disabled(busy) }
                    }
                }.interactiveDismissDisabled(busy)
            }
        }
    }
}

@MainActor struct PhoneAgentTurnStatus: View {
    let id: UUID
    let owner: UUID
    let fallback: String
    var liveAnswer = true
    var privatePresentation = false
    var separateTaskButton = false
    var showsToolActivity = false
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var show = false

    // A receipt confirms an individual tool call, never the entire reply.
    // Older revisions and deleted results cannot count toward this answer.
    static func receiptSummary(_ task: AgentRecord) -> String? {
        guard task.state == .completed else { return nil }
        if task.hasUncertainChange { return "En ændring er ikke bekræftet" }
        let receipts = task.currentReceipts
        guard !receipts.isEmpty else { return nil }
        if receipts.contains(where: { task.deletedResults.contains($0.id) }) {
            return "En del af grundlaget er slettet"
        }
        let count = receipts.filter(\.verified).count
        if count == receipts.count {
            return count == 1 ? "1 bekræftet værktøjskald" : "\(count) bekræftede værktøjskald"
        }
        return "\(count) af \(receipts.count) værktøjskald bekræftet"
    }

    var body: some View {
        if let task = agent.records.first(where: { $0.id == id && $0.owner == owner }) {
            VStack(alignment: .leading, spacing: 10) {
                if liveAnswer {
                    if !task.answer.isEmpty {
                        ChatTranscriptView(reply: task.answer, privatePresentation: privatePresentation,
                                           streaming: task.state == .running)
                        if task.state == .completed, owner != VillageBot.lumiID, task.deletedResults.isEmpty,
                           !task.hasUncertainChange, task.answer.utf8.count >= 220 || task.deliveredDocumentID != nil {
                            PhoneCanvasButton(task: task)
                        }
                    }
                    else if task.chatResult != task.message, task.state == .needsHelp || task.state == .paused {
                        ChatTranscriptView(reply: task.chatResult, privatePresentation: privatePresentation)
                    }
                    PhoneTaskPageResult(task: task, owner: owner)
                    PhoneWebEvidenceList(task: task, owner: owner)
                    // Plan/status vises af ChatAgentPlanCard i chattråden
                    // (ChatComponents.swift) på task.workTimeline.
                    // PhoneRouteProgress bruges fortsat i opgavedetaljen.
                    if (task.state == .completed || task.state == .needsHelp),
                       (task.hasSharedFile == true || task.receipts.contains(where: { $0.tool == "workspace_read" && $0.verified })),
                       task.readOnlyTurn != true, task.deletedResults.isEmpty,
                       !task.hasUncertainChange, task.isSharedExcerpt != true {
                        PhonePriceActions(task: task)
                    }
                } else if !fallback.isEmpty { ChatTranscriptView(reply: fallback, privatePresentation: privatePresentation) }
                if !liveAnswer && !fallback.isEmpty {
                    // The latest message owns the live task status and controls.
                    EmptyView()
                } else if separateTaskButton {
                    if task.state != .completed || task.answer.isEmpty {
                        Text(task.message).font(.subheadline.weight(.medium))
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if liveAnswer, showsToolActivity, task.stages.isEmpty, let summary = Self.receiptSummary(task) {
                        Label(summary, systemImage: "list.bullet.rectangle")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Button { show = true } label: {
                        Label(task.message, systemImage: task.state == .awaitingApproval ? "hand.raised" : "checklist")
                            .frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
                if liveAnswer && (!separateTaskButton || task.state != .completed) {
                    Text("Senest registreret " + task.updated.formatted()).font(.caption).foregroundStyle(.secondary)
                }
            }.sheet(isPresented: $show) {
                NavigationStack { PhoneAgentTaskDetail(id: id, owner: owner).toolbar { Button("Luk") { show = false } } }
            }
        } else if !fallback.isEmpty {
            ChatTranscriptView(reply: fallback, privatePresentation: privatePresentation)
        } else { Text("Opgaven er slettet fra denne telefon.") }
    }
}

/// These are the current durable AG-UI snapshot's receipts, not predicted steps.
@MainActor private struct PhoneMethodProgress: View {
    let method: AgentSkillLibrary.Recipe
    let task: AgentRecord
    private var labels: [String: String] {
        ["source_read": "Delt materiale", "list_pages": "Mine Pages", "calculator": "Beregning",
         "web_read": "Webside", "mail_read": "Mail", "calendar_list": "Kalender", "reminder_list": "Påmindelser"]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            ForEach(method.requiredReads.sorted(), id: \.self) { name in
                let current = task.currentReceipts.filter { $0.tool == name && !task.deletedResults.contains($0.id) }
                let done = current.contains { $0.verified && !$0.changesData }
                let status = done ? "Kvittering modtaget" : current.isEmpty ? "Afventer" : "Kunne ikke kontrolleres"
                Label((labels[name] ?? name) + " · " + status, systemImage: done ? "checkmark.circle" : "circle")
                    .font(.footnote)
            }
        }.accessibilityAddTraits(.updatesFrequently)
    }
}

/// Render only typed page data and local actions. Never execute UI from model text.
@MainActor private struct PhonePageApproval: View {
    let proposal: AssistantPageTools.Update
    let raw: String

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if let version = proposal.expectedVersion {
                Text("Erstat indholdet i \(proposal.id) · version \(version)").font(.headline)
                Text("Den tidligere version kommer i historikken.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(verbatim: proposal.title ?? proposal.id).font(.headline)
                Text(verbatim: proposal.id).font(.caption).foregroundStyle(.secondary)
            }
            Text(verbatim: proposal.content.summary)
            if let layout = proposal.content.collection {
                LabeledContent("Kortgitter", value: layout.style == .pixel ? "4-bit" : "Enkelt")
                LabeledContent("Vis", value: layout.scope == .pokemon ? "Pokémon" : "Alle kategorier")
                Text("CSV-filen vælges og gemmes separat på telefonen.").font(.caption)
            }
            ForEach(proposal.content.kpis.indices, id: \.self) { i in
                let field = proposal.content.kpis[i]
                LabeledContent { Text(verbatim: field.value) } label: { Text(verbatim: field.label) }
            }
            ForEach(proposal.content.tables.indices, id: \.self) { i in
                let table = proposal.content.tables[i]
                DisclosureGroup("\(table.title) · \(table.rows.count) rækker") {
                    Text(verbatim: table.columns.joined(separator: " · ")).font(.caption.bold())
                    ForEach(table.rows.indices, id: \.self) { row in
                        Text(verbatim: table.rows[row].joined(separator: " · ")).font(.footnote)
                    }
                }
            }
            if !proposal.content.charts.isEmpty {
                Text("Grafer · " + proposal.content.charts.map(\.title).joined(separator: ", ")).font(.subheadline)
            }
            if let refresh = proposal.refreshPrompt {
                Text("Ved senere opdatering · " + refresh).font(.footnote)
            }
            DisclosureGroup("Se præcis hvad der gemmes") {
                Text(verbatim: raw).font(.caption.monospaced()).textSelection(.enabled)
            }
        }
    }
}

@MainActor private struct PhoneTaskPageResult: View {
    let task: AgentRecord
    let owner: UUID
    @State private var show = false

    var body: some View {
        if owner != VillageBot.lumiID, let result = AssistantPageTools.result(in: task, owner: owner),
           PhoneAgentToolAccess.enabled("Pages", owner: owner) {
            Button { show = true } label: {
                HStack(spacing: FadedSpacing.s) {
                    Image(systemName: "chart.bar.xaxis").accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text(verbatim: result.title).font(.headline)
                        Text("Gemt som version \(result.version) · Åbn seneste version").font(.caption)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .padding(FadedSpacing.s)
                .fadedGlassSurface(radius: 14)
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $show) {
                NavigationStack {
                    AssistantPageDetail(owner: owner, id: result.id, resultLink: result) { pageID in
                        try await AssistantPageUpdates.refresh(id: pageID, owner: owner, expectedInstanceID: result.instanceID)
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { show = false } } }
                }
            }
        }
    }
}

/// GrokBot research pattern. Surface source reads and saved memory beside the task answer.
@MainActor private struct PhoneTaskProvenance: View {
    let task: AgentRecord
    let owner: UUID
    let facts: [AgentFact]
    let ownedTaskIDs: Set<UUID>

    var body: some View {
        let receipts = task.evidenceReceipts(owner: owner)
        let hits = AgentSharedDocumentSearch.verifiedHits(in: task, taskID: task.id, owner: owner)
        let memories = task.owner == owner ? task.currentMemoryInputs : []
        if !receipts.isEmpty || !hits.isEmpty || !memories.isEmpty {
            Section {
                DisclosureGroup("Det brugte jeg") {
                    Text("Her ser du de brugte minder og værktøjernes fund i denne version.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(hits) { hit in
                        DisclosureGroup(hit.title) {
                            Text(verbatim: hit.excerpt).textSelection(.enabled)
                        }
                    }
                    ForEach(receipts) { receipt in
                        receiptDetails(receipt)
                    }
                    if !memories.isEmpty {
                        DisclosureGroup("Gemt hukommelse") {
                            ForEach(memories.indices, id: \.self) { index in
                                let input = memories[index]
                                if let fact = facts.first(where: {
                                    $0.id == input.id && $0.version == input.version && ownedTaskIDs.contains($0.taskID)
                                }) {
                                    Text(verbatim: fact.text).textSelection(.enabled)
                                } else {
                                    Text("Oplysningen er ændret eller glemt.").foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func receiptDetails(_ receipt: AgentReceipt) -> some View {
        let title = PhoneAgentTools.specs.first(where: { $0.name == receipt.tool })?.title ?? receipt.tool
        return DisclosureGroup(title) {
            Text(verbatim: receipt.output).textSelection(.enabled)
            PhoneReceiptLinks(task: task, receipt: receipt)
        }
    }
}

@MainActor private struct PhoneReceiptLinks: View {
    let task: AgentRecord
    let receipt: AgentReceipt

    var body: some View {
        let read = AgentWebEvidence.readURL(receipt, in: task)
        let rawLinks = receipt.tool == "web_read" ? [read].compactMap { $0 } : receipt.sourceURLs ?? []
        let links = Array(Set(rawLinks)).sorted().compactMap(AssistantWatchRequest.url)
        if !links.isEmpty {
            if receipt.tool == "web_search" { Text("Fundet i søgningen").font(.caption) }
            if read != nil { Text("Side læst").font(.caption) }
            ForEach(links, id: \.self) { url in
                Link(destination: url) {
                    Label(url.absoluteString, systemImage: "link").lineLimit(2)
                }
            }
        }
    }
}

@MainActor private struct PhoneWebEvidenceList: View {
    let task: AgentRecord
    let owner: UUID

    var body: some View {
        if task.currentReceipts.contains(where: { $0.tool == "web_search" || $0.tool == "web_read" }) {
            let evidence = AgentWebEvidence(task: task, owner: owner)
            // Plan 4 runde A (16): samme link må kun stå én gang — et
            // dubletlink fra søgningen fjernes, før listen vises.
            let read = Array(Set(evidence.read.compactMap(AssistantWatchRequest.url))).sorted { $0.absoluteString < $1.absoluteString }
            let found = Array(Set(evidence.foundOnly.compactMap(AssistantWatchRequest.url))).sorted { $0.absoluteString < $1.absoluteString }
                .filter { !read.contains($0) }
            if !read.isEmpty || !found.isEmpty {
                DisclosureGroup("Webkilder · \(read.count) læst · \(found.count) kun fundet") {
                    VStack(alignment: .leading, spacing: 10) {
                        if !read.isEmpty {
                            Text("Læst i dette svar · kan være uddrag").font(.caption)
                            links(read)
                        }
                        if !found.isEmpty {
                            Text("Kun fundet · siderne er ikke læst i dette svar").font(.caption)
                            links(found)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote)
            }
        }
    }

    private func links(_ sources: [URL]) -> some View {
        ForEach(sources, id: \.self) { url in
            Link(destination: url) {
                Label(url.absoluteString, systemImage: "link").lineLimit(2)
            }
        }
    }
}
