import SwiftUI
import PhoneAgentCore
import UIKit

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
                Picker("Vis", selection: $tab) { Text("Opgaver").tag(0); Text("Hukommelse").tag(1) }.pickerStyle(.segmented)
                if let notice = agent.notice { Text(notice).foregroundStyle(.secondary) }
            }
            if tab == 0 {
                Section("Giv FadedAI en opgave") {
                    TextField("Hvad skal jeg ordne?", text: $draft, axis: .vertical)
                    Button("Start på iPhone", systemImage: "play.fill") {
                        let text = draft; draft = ""
                        Task { do { _ = try await agent.respond(owner: owner, goal: text, prompt: text,
                            model: PhoneModels.readyTextModel(for: owner), history: []) } catch { agent.notice = error.localizedDescription } }
                    }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("Arbejder videre, mens du skifter side. Når iOS lukker eller suspenderer appen, gemmes arbejdet til genoptagelse.").font(.caption).foregroundStyle(.secondary)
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
                    }
                }
                Section("Dine eksisterende opgaver") {
                    NavigationLink("Alle opgaver, arbejdsrum og medier") { UnifiedTasksView(api: api, owner: owner) }
                    AssistantWatchButton(owner: owner, api: api)
                }
            } else {
                Section("Det FadedAI husker på telefonen") {
                    Text("Valget styrer nye opslag i denne AIs opgavehukommelse. Tidligere beskeder, resultater og allerede sendte forespørgsler bevares.").font(.caption).foregroundStyle(.secondary)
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
                    NavigationLink("Gemte chatønsker og tidligere oplysninger") { AgentMemoryView(bot: bot, highlighted: []) }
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
    private struct WorkflowSource: Identifiable {
        let id: UUID
        let revision: Int?
        let steps: [AgentSkillLibrary.WorkflowStep]
    }

    let id: UUID
    let owner: UUID
    var startsInCorrection = false
    @FocusState private var correctionFocused: Bool
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var clarification = ""
    @State private var readingCorrection = false
    @State private var nextKind = AgentNextMessage.Kind.correction
    @State private var correctionError: String?
    @State private var chosenModel = ""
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
                if let queued = agent.queuedMessages[id], queued.owner == owner {
                    PhoneNextMessageView(task: task, item: queued)
                }
                if task.state == .awaitingApproval, let call = task.pending, agent.queuedMessages[id]?.kind != .correction {
                    Section("Denne handling kræver dit ja") {
                        Text(PhoneAgentTools.specs.first { $0.name == call.tool }?.title ?? call.tool)
                        if ["create_page", "update_page"].contains(call.tool),
                           let proposal = try? AssistantPageTools.decode(AssistantPageTools.Update.self, call.input) {
                            PhonePageApproval(proposal: proposal, raw: call.input)
                        } else { approvalDetails(call.input) }
                        Button("Godkend og fortsæt", systemImage: "checkmark") { agent.approve(id, call: call.id) }
                        Button("Afvis handling", role: .destructive) { agent.reject(id, owner: owner) }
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
                            ForEach(PhoneModels.textOptions.filter { PhoneModels.isReady($0.id) }) { option in Text(option.name).tag(option.id) }
                        } }
                        TextField("Tilføj en præcisering (valgfrit)", text: $clarification, axis: .vertical)
                            .focused($correctionFocused)
                        Button(readingCorrection ? "Læser rettelsen…" : (task.state == .completed ? "Ret resultatet" : "Fortsæt"), systemImage: "play.fill") {
                            let submitted = clarification
                            correctionError = nil
                            readingCorrection = true
                            Task {
                                defer { readingCorrection = false }
                                do {
                                    try await agent.clarify(task, text: submitted, model: chosenModel.isEmpty ? task.model : chosenModel)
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
                PhoneCostInspector(task: task, canEdit: agent.queuedMessages[id]?.kind != .correction && clarification.isEmpty && !readingCorrection) { suggestion in
                    clarification = suggestion
                    correctionFocused = true
                }
                if !reviews.isEmpty { PhoneReviewHistory(source: task, reviews: $reviews) }
                PhoneTaskHistoryView(task: task)
                if let inputs = task.memoryInputs, !inputs.isEmpty {
                    Section("Hukommelse med i modelkonteksten") {
                        Text("Viser oplysninger, som indgik helt eller delvist i forespørgslen. Deres betydning for svaret kan variere.").font(.caption)
                        ForEach(inputs.indices, id: \.self) { index in
                            let input = inputs[index]
                            if let fact = agent.facts.first(where: { $0.id == input.id && $0.version == input.version }),
                               agent.records.contains(where: { $0.id == fact.taskID && $0.owner == owner }) {
                                Text(fact.text).textSelection(.enabled)
                            } else { Text("Oplysningen er ændret eller glemt.").foregroundStyle(.secondary) }
                        }
                    }
                }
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
                        } label: { Label("Prøv et alternativ eller få en ekstra vurdering", systemImage: "person.2") }
                    }
                }
                PhoneTaskPageResult(task: task, owner: owner)
                if owner != VillageBot.lumiID { PhoneTaskPCHandoff(task: task) }
                if let source = reusableSource(task) {
                    Section("Gør sådan fremover") {
                        Button("Gennemgå og gem arbejdsmetode", systemImage: "list.bullet.rectangle.portrait") {
                            workflowSaved = false
                            workflowSource = source
                        }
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
                PhoneSharedDocumentCitations(hits: AgentSharedDocumentSearch.verifiedHits(in: task, taskID: id, owner: owner))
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
                        NavigationLink("Åbn denne AIs iPhone-computer") { BotComputerView(bot: bot, roster: profiles, api: nil) }
                    } else { Text("AI-profilen findes ikke længere. Filerne tilhører fortsat det oprindelige bot-ID.").font(.caption) }
                    NavigationLink("Filer og sletning") { AgentWorkspaceView(bot: bot, api: nil, model: task.model, startsWithFiles: true) }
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
                AgentWorkflowReview(steps: source.steps) { name, steps, rule in
                    guard let task, let current = reusableSource(task), current.id == source.id,
                          current.revision == source.revision, current.steps == source.steps else {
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
        guard task.owner == owner, owner != VillageBot.lumiID, task.resultsChecked else { return nil }
        let steps = AgentSkillLibrary.workflowSteps(verifiedTools: task.currentReceipts.map(\.tool))
        return steps.isEmpty ? nil : WorkflowSource(id: task.id, revision: task.revision, steps: steps)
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


@MainActor struct PhoneAgentComputerPanel: View {
    let bot: VillageBot
    let api: LiveAPI?
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var request = ""
    @State private var accessRevision = 0
    @State private var showPages = false
    var body: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("Din iPhone-computer", systemImage: "iphone").font(.headline)
                Text("Egne filer, opgaver og hukommelse for " + bot.name).font(.subheadline)
                if bot.id == VillageBot.lumiID {
                    Text("Arbejdsopgaver her gemmes separat. Lumis private samtale og valgte stemme fortsætter som før.").font(.caption).foregroundStyle(.secondary)
                }
                TextField("Hvad skal jeg ordne?", text: $request, axis: .vertical)
                    .padding(12).fadedGlassSurface(radius: 12)
                Button("Start opgave på iPhone", systemImage: "play.fill") {
                    let text = request; request = ""
                    Task { do { _ = try await agent.respond(owner: bot.id, goal: text, prompt: text,
                        model: PhoneModels.readyTextModel(for: bot.id), history: []) } catch { agent.notice = error.localizedDescription } }
                }.disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                PhoneAgentTaskButton(owner: bot.id, api: api)
                if bot.id != VillageBot.lumiID && PhoneAgentToolAccess.enabled("Pages", owner: bot.id) {
                    Button("Pages for " + bot.name, systemImage: "rectangle.3.group") { showPages = true }
                }
                NavigationLink("Samtale med " + bot.name) { AgentPhoneChat(bot: bot, api: api, startsOnPhone: true) }
                NavigationLink("Mine filer på iPhone") { AgentWorkspaceView(bot: bot, api: nil, model: PhoneModels.readyTextModel(for: bot.id), startsWithFiles: true) }
                DisclosureGroup("Tilladte værktøjer for " + bot.name) {
                    ForEach(PhoneAgentToolAccess.groups, id: \.self) { group in
                        Toggle(group, isOn: Binding(get: { _ = accessRevision; return PhoneAgentToolAccess.enabled(group, owner: bot.id) }, set: {
                            PhoneAgentToolAccess.set(group, owner: bot.id, enabled: $0); accessRevision += 1
                        }))
                    }
                    Text("Gælder denne bots iPhone-værktøjer. iOS-adgang og tilsluttede konti kræves stadig. Ingen adgang til andre bots private arbejdsrum.").font(.caption)
                }
                if let notice = agent.notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
                Text("Windows-skrivebordet nedenfor kræver den tilsluttede PC.").font(.caption).foregroundStyle(.secondary)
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
@MainActor struct PhoneAgentLiveControls: View {
    private struct Selected: Identifiable {
        let id: UUID
        let owner: UUID
    }

    let id: UUID?
    let owner: UUID
    @ObservedObject private var coordinator = PhoneAgentCoordinator.shared
    @State private var selected: Selected?

    var body: some View {
        VStack(spacing: 0) {
            if let id, let task = coordinator.records.first(where: { $0.id == id && $0.owner == owner }),
               [.queued, .running, .awaitingApproval].contains(task.state) {
                HStack(spacing: FadedSpacing.s) {
                    Image(systemName: task.state == .awaitingApproval ? "hand.raised" : "list.bullet.rectangle")
                        .accessibilityHidden(true)
                    Text(task.message)
                        .font(.caption)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.updatesFrequently)
                    Button(task.state == .awaitingApproval ? "Se handling" : "Ret opgaven",
                           systemImage: task.state == .awaitingApproval ? "arrow.right" : "pencil") {
                        selected = Selected(id: task.id, owner: task.owner)
                    }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    if task.state != .awaitingApproval {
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
        Button("Åbn i Canvas", systemImage: "doc.richtext") { opened = task }
            .frame(minHeight: 44)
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
        source.owner != VillageBot.lumiID && PhoneAgentToolAccess.enabled("Filer", owner: source.owner)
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
                Button("Gem") { save() }.disabled(!loaded || !current || !permitted || (!dirty && saved != nil))
            }
        }
        .interactiveDismissDisabled(dirty || working)
        .onAppear { if !loaded { load() } }
        .onChange(of: draft) { _, value in
            if let focus, !focus.source.utf8.elementsEqual(value.utf8) { clearExcerpt() }
        }
        .onDisappear { clearExcerpt() }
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
                    FadedSectionLabel("Markeret i kladden")
                    Text(focus.text).textSelection(.enabled)
                    TextField("Fx gør sætningen kortere", text: $request, axis: .vertical)
                        .textFieldStyle(.fadedTask).disabled(working)
                    if agent.reviewOptions(for: source)[source.owner] != nil {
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
                        if let total = preview.total {
                            Label("Ret også summen i tabellen · " + total, systemImage: "sum")
                        }
                        if preview.changedFigures {
                            Text("Andre tal og anbefalinger bliver stående. Brug en rettelse på selve opgaven, hvis de skal vurderes igen.")
                                .font(.footnote)
                        }
                        DisclosureGroup("Se hele kladden med ændringen") { Text(preview.document).textSelection(.enabled) }
                        Button(preview.total == nil ? "Ret kun markeringen" : "Ret celle og sum") {
                            draft = preview.document
                            clearExcerpt()
                        }.disabled(working || !current || !permitted)
                    }
                    Button("Fortryd markering", role: .cancel) { clearExcerpt() }
                }
            }
        } else {
            Button("Ret markeret tekst eller celle", systemImage: "text.cursor") {
                guard let marked, case .selection(let range) = marked.indices,
                      let excerpt = WorkspaceExcerpt(draft, range: range) else {
                    message = "Markér en sætning eller en celle i kladden, højst 2.200 tegn."
                    return
                }
                focus = excerpt
                replacement = excerpt.text
                message = nil
            }.disabled(!current || !permitted)
        }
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
                    ForEach(Array(Set(receipt.sourceURLs ?? [])).sorted(), id: \.self) { link in
                        if let url = URL(string: link), url.scheme == "https", let host = url.host, url.user == nil, url.password == nil {
                            Link("Åbn " + host, destination: url)
                        }
                    }
                }
            }
        }
    }

    private func load() {
        do {
            guard permitted else { throw PhoneAgentError.missing }
            clearExcerpt()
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
        let names: [UUID: String]
        let targets: [AgentTaskStore.ReviewTarget]
        let mode: AgentTaskStore.ReviewMode
        let summaryModel: String?
        let excerpt: String
    }
    let source: AgentRecord
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var excerpt = ""
    @State private var selected = Set<UUID>()
    @State private var options: [UUID: String] = [:]
    @State private var mode = AgentTaskStore.ReviewMode.challenge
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

    private var cleaned: String { excerpt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool {
        !cleaned.isEmpty && cleaned.unicodeScalars.count <= 3200 && source.answer.range(of: cleaned, options: .literal) != nil
    }
    var body: some View {
        List {
            if children.isEmpty {
                Section("Vælg en passage fra version \((source.revision ?? 0) + 1)") {
                    Text(source.answer).textSelection(.enabled)
                    if source.answer.unicodeScalars.count <= 3200 {
                        Button("Brug hele svaret") { excerpt = source.answer }
                    }
                    TextField("Markér, kopiér og indsæt et uddrag", text: $excerpt, axis: .vertical)
                        .lineLimit(3...10).textFieldStyle(FadedTaskFieldStyle())
                    if !valid && !excerpt.isEmpty {
                        Text("Vælg ét sammenhængende uddrag fra svaret på højst 3.200 tegn.").font(.caption)
                    }
                }
                Section("Uafhængig vurdering") {
                    Picker("Opgave", selection: $mode) {
                        ForEach(AgentTaskStore.ReviewMode.allCases, id: \.self) { role in Text(role.rawValue).tag(role) }
                    }
                    ForEach(options.keys.sorted(by: { ($0.uuidString) < ($1.uuidString) }), id: \.self) { id in
                        Button {
                            if !selected.insert(id).inserted { selected.remove(id) }
                        } label: {
                            Label((options[id] ?? "") + (id == source.owner ? " · samme AI" : ""),
                                  systemImage: selected.contains(id) ? "checkmark.circle.fill" : "circle")
                        }
                        .disabled(selected.count >= 3 && !selected.contains(id))
                        .accessibilityAddTraits(selected.contains(id) ? .isSelected : [])
                    }
                    Text(options.isEmpty ? "Der mangler en klar lokal model eller adgang til filer." :
                         "Vælg op til tre AI’er. De læser kun uddraget, én ad gangen på iPhone. Ingen opslag, filer, hukommelse eller andre samtaler følger med.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Gennemgå før deling", systemImage: "eye") {
                        let targets = selected.sorted { $0.uuidString < $1.uuidString }.map {
                            AgentTaskStore.ReviewTarget(owner: $0, model: PhoneModels.readyTextModel(for: $0))
                        }
                        approval = Approval(names: options, targets: targets, mode: mode,
                            summaryModel: mode == .team ? PhoneModels.readyTextModel(for: source.owner) : nil, excerpt: cleaned)
                    }.disabled(!valid || selected.isEmpty || (mode == .team && (selected.count < 2 || options[source.owner] == nil)))
                    if mode == .team {
                        Text("Vælg to eller tre AI’er. De undersøger svagheder, alternativer og eventuelt valg. Den oprindelige AI samler de lokale svar.")
                            .font(.footnote)
                    }
                }
            } else {
                let allowed = agent.reviewOptions(for: source)
                let owners = Set(allowed.keys)
                if mode == .team {
                    Section("Holdets svar") {
                        if let link = links.first, let result = link.teamSummary(in: agent.records, from: source, permittedOwners: owners) {
                            NavigationLink {
                                PhoneReviewDestination(source: source, ticket: link.id, summary: true)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(result.message).font(.caption)
                                    if !result.answer.isEmpty { Text(result.answer).textSelection(.enabled) }
                                }
                            }
                        } else if links.contains(where: \.awaitingTeam) {
                            Text("Det samlede svar kræver alle bidrag fra den godkendte version.")
                        } else { Text("Det fælles svar er ikke tilgængeligt for denne deling.") }
                        if let message = agent.notice { Text(message).font(.footnote) }
                    }
                }
                Section("Åbn vurderinger") {
                    ForEach(children, id: \.ticket) { target in
                        if let link = links.first(where: { $0.id == target.ticket && $0.recipient == target.owner }),
                           let name = allowed[target.owner],
                           let child = link.visibleReview(in: agent.records, from: source, permittedOwners: owners) {
                            NavigationLink {
                                PhoneReviewDestination(source: source, ticket: link.id, summary: false)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(name).font(.headline)
                                    Text(child.message).font(.caption)
                                    if !child.answer.isEmpty { Text(child.answer).lineLimit(6) }
                                }
                            }
                        } else { Text("Vurderingen er ikke tilgængelig her.") }
                    }
                    Text("Hver AI har sin egen kopi under Opgaver på sin iPhone-computer. Du kan slette kopierne enkeltvis dér.").font(.footnote)
                }
            }
            if let errorText { Text(errorText).foregroundStyle(.secondary) }
        }
        .navigationTitle("Ekstra øjne")
        .scrollContentBackground(.hidden).background { FadedBackground(variant: .agents) }
        .onAppear {
            if children.isEmpty { options = agent.reviewOptions(for: source) }
            else { reloadLinks() }
        }
        .onChange(of: agent.records.map(\.id)) { _, _ in reloadLinks() }
        .onChange(of: agent.reviewLinksRevision) { _, _ in reloadLinks() }
        .sheet(item: $approval) { plan in
            NavigationStack {
                List {
                    Section(plan.mode.rawValue) { Text(plan.excerpt).textSelection(.enabled) }
                    Section("Gem en kopi hos hver AI") {
                        ForEach(plan.targets.indices, id: \.self) { i in
                            let target = plan.targets[i]
                            Text((plan.names[target.owner] ?? "AI") + " · " + AgentTaskStore.role(plan.mode, index: i).rawValue)
                            Text("iPhone · " + target.model).font(.caption)
                        }
                        if let model = plan.summaryModel {
                            Text("Hver vurdering og det viste uddrag kopieres også til " + (plan.names[source.owner] ?? "afsenderen") + " til ét samlet svar på iPhone med " + model + ".")
                        }
                        Text("Hvis du sletter det oprindelige svar, bevares hver selvstændig kopi.")
                        Button("Godkend og start på iPhone") {
                            guard children.isEmpty else { return }
                            do {
                                _ = try agent.startReviews(from: source, text: plan.excerpt, mode: plan.mode, targets: plan.targets, names: plan.names, summaryModel: plan.summaryModel)
                                children = plan.targets
                                reloadLinks()
                                errorText = nil
                            } catch { errorText = error.localizedDescription }
                            approval = nil
                        }
                    }
                }.navigationTitle("Tjek uddraget").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuller") { approval = nil } } }
            }
        }
    }
}

@MainActor private struct PhoneNextMessageView: View {
    let task: AgentRecord
    let item: AgentNextMessage
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var removing = false
    @State private var trim: UUID?
    @State private var next = ""
    @State private var errorText: String?
    var body: some View {
        Section(item.kind == .correction ? "Gemt rettelse" : "Næste opgave i kø") {
            Label("1 · " + item.text, systemImage: "arrow.right.circle").textSelection(.enabled)
            ForEach(Array((item.following ?? []).enumerated()), id: \.element.id) { index, step in
                HStack {
                    Label("\(index + 2) · " + step.text, systemImage: "arrow.turn.down.right").textSelection(.enabled)
                    Spacer()
                    Button("Fjern herfra", systemImage: "minus.circle", role: .destructive) { trim = step.id }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .accessibilityLabel("Fjern fra trin \(index + 2) og frem")
                }
            }
            if item.count < 8 && !task.hasUncertainChange {
                TextField("Hvad skal ske med sidste svar?", text: $next, axis: .vertical)
                    .textFieldStyle(.fadedTask).lineLimit(1...4)
                Button("Tilføj trin \(item.count + 1)", systemImage: "plus.circle") {
                    do { try agent.appendStep(item, text: next); next = ""; errorText = nil }
                    catch { errorText = error.localizedDescription }
                }.disabled(next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let errorText { Text(errorText).font(.footnote) }
            }
            Text("Hvert trin bruger kun det foregående svar som arbejdsgrundlag. Samme AI og model. Nye handlinger kræver deres egne godkendelser.").font(.caption)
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
            Button("Fjern hele køen", role: .destructive) { removing = true }
                .confirmationDialog("Fjern alle ventende beskeder i denne kø? Selve opgaven og færdige resultater bevares.", isPresented: $removing, titleVisibility: .visible) {
                    Button("Fjern kø", role: .destructive) { agent.discardMessage(item) }
                }
                .confirmationDialog("Fjern dette trin og alle ventende trin efter det? Tidligere trin bevares.",
                                    isPresented: Binding(get: { trim != nil }, set: { if !$0 { trim = nil } }),
                                    titleVisibility: .visible, presenting: trim) { step in
                    Button("Fjern herfra", role: .destructive) { agent.removeSteps(item, startingAt: step) }
                }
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
                            Button("Ret beløbet", systemImage: "pencil") {
                                edit(item.name + " · ")
                            }.disabled(item.name.isEmpty)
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

@MainActor private struct PhoneReviewHistory: View {
    let source: AgentRecord
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @Binding var reviews: [AgentTaskStore.ReviewReceipt]
    @State private var removing: UUID?
    @State private var problem: String?
    var body: some View {
        Group {
            if !reviews.isEmpty {
                let allowed = agent.reviewOptions(for: source)
                let owners = Set(allowed.keys)
                Section("Ekstra øjne · tidligere delinger") {
                    ForEach(reviews) { review in
                        VStack(alignment: .leading, spacing: 6) {
                            if let name = allowed[review.recipient],
                               let task = review.visibleReview(in: agent.records, from: source, permittedOwners: owners) {
                                NavigationLink {
                                    PhoneReviewDestination(source: source, ticket: review.id, summary: false)
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(name + " · " + review.mode.rawValue).font(.headline)
                                        Text(task.message).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                if review.awaitingTeam && task.state == .completed && review.revision == (source.revision ?? 0) {
                                    Button("Fortsæt fælles svar") { agent.completeTeam(task, manual: true) }.buttonStyle(.borderless)
                                    if let message = agent.notice { Text(message).font(.footnote) }
                                }
                            } else {
                                Text("Vurderingen er ikke tilgængelig her.")
                            }
                            if review.teamSummary(in: agent.records, from: source, permittedOwners: owners) != nil {
                                NavigationLink("Se dette holds svar") {
                                    PhoneReviewDestination(source: source, ticket: review.id, summary: true)
                                }
                            }
                            if review.revision != (source.revision ?? 0) || !source.deletedResults.isEmpty {
                                Label("Gælder kun version \(review.revision + 1). Ændringer deles ikke automatisk.", systemImage: "clock.arrow.circlepath")
                                    .font(.footnote)
                            } else { Text("Version \(review.revision + 1)").font(.caption) }
                            Button("Fjern genvej", role: .destructive) { removing = review.id }.buttonStyle(.borderless)
                        }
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

@MainActor struct PhoneAgentTurnStatus: View {
    let id: UUID
    let owner: UUID
    let fallback: String
    var liveAnswer = true
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var show = false
    var body: some View {
        if let task = agent.records.first(where: { $0.id == id && $0.owner == owner }) {
            VStack(alignment: .leading, spacing: 10) {
                if liveAnswer {
                    if !task.answer.isEmpty {
                        ChatTranscriptView(reply: task.answer)
                        if task.state == .completed, owner != VillageBot.lumiID, task.deletedResults.isEmpty, !task.hasUncertainChange {
                            PhoneCanvasButton(task: task)
                        }
                    }
                    else if task.chatResult != task.message, task.state == .needsHelp || task.state == .paused {
                        ChatTranscriptView(reply: task.chatResult)
                    }
                    PhoneTaskPageResult(task: task, owner: owner)
                } else if !fallback.isEmpty { ChatTranscriptView(reply: fallback) }
                Button { show = true } label: {
                    Label(task.message, systemImage: task.state == .awaitingApproval ? "hand.raised" : "checklist")
                        .frame(minHeight: 44)
                }.buttonStyle(.plain)
                Text("Senest registreret " + task.updated.formatted()).font(.caption).foregroundStyle(.secondary)
            }.sheet(isPresented: $show) {
                NavigationStack { PhoneAgentTaskDetail(id: id, owner: owner).toolbar { Button("Luk") { show = false } } }
            }
        } else { Text(fallback.isEmpty ? "Opgaven er slettet fra denne telefon." : fallback) }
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

private struct PhoneSharedDocumentCitations: View {
    let hits: [AgentSharedDocumentSearch.Hit]
    var body: some View {
        if !hits.isEmpty {
            Section("Fund i opgavens dokumenter") {
                ForEach(hits) { hit in
                    DisclosureGroup(hit.title) {
                        Text(hit.excerpt).textSelection(.enabled)
                    }
                }
            }
        }
    }
}
