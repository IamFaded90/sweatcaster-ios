import SwiftUI
import PhoneAgentCore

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
                ForEach(agent.records.filter { $0.owner == owner }) { task in
                    Section {
                        NavigationLink { PhoneAgentTaskDetail(id: task.id, owner: owner) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(task.goal).lineLimit(3)
                                Label(task.message, systemImage: task.resultsChecked ? "checkmark.seal" : task.state == .awaitingApproval ? "hand.raised" : "iphone")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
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
                    if agent.memories(owner: owner).isEmpty { Text("Ingen gemte oplysninger endnu. Sig fx: Husk at jeg foretrækker korte svar.") }
                    ForEach(agent.memories(owner: owner)) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.text); Text(item.created.formatted()).font(.caption).foregroundStyle(.secondary)
                            Button("Ret oplysning", systemImage: "pencil") { editing = item; memoryText = item.text }
                            Button("Glem dette", systemImage: "trash", role: .destructive) { forgetting = item }
                        }
                    }
                    let bot = VillageBot.list(from: MigratedAppData.shared.villageBots).first { $0.id == owner } ?? VillageBot(id: owner, name: "FadedAI")
                    NavigationLink("Gemte chatønsker og tidligere oplysninger") { AgentMemoryView(bot: bot, highlighted: []) }
                }
            }
        }.scrollContentBackground(.hidden).background { FadedBackground() }.navigationTitle("FadedAI på iPhone")
            .confirmationDialog("Slet opgaven, dens kildetekst/foto, log, opfølgning og tilknyttede hukommelse? Originalfiler, oprettede dokumenter, kalenderaftaler og kopier i chathistorikken bevares og slettes i deres egne biblioteker.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Slet opgave", role: .destructive) { if let deleting { agent.delete(deleting.id) }; deleting = nil }
            }
            .confirmationDialog("Fjern denne oplysning fra hukommelsen?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), titleVisibility: .visible) {
                Button("Glem", role: .destructive) { if let forgetting { agent.forget(forgetting.id) }; forgetting = nil }
            }
            .alert("Ret hukommelse", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                TextField("Oplysning", text: $memoryText)
                Button("Gem") { if let editing { agent.reviseMemory(editing.id, owner: owner, text: memoryText) }; editing = nil }
                Button("Annuller", role: .cancel) { editing = nil }
            }
    }
}

@MainActor struct PhoneAgentTaskDetail: View {
    let id: UUID
    let owner: UUID
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var clarification = ""
    @State private var readingCorrection = false
    @State private var correctionError: String?
    @State private var chosenModel = ""
    @State private var deletingResult: UUID?
    private var task: AgentRecord? { agent.records.first { $0.id == id && $0.owner == owner } }
    var body: some View {
        List {
            if let task {
                Section {
                    Text(task.goal).font(.headline)
                    Text(task.message).foregroundStyle(.secondary)
                    if task.state == .running || task.state == .queued {
                        Button("Stop og gem", systemImage: "pause") { agent.stop(task.id) }
                    }
                }
                if task.state == .awaitingApproval, let call = task.pending {
                    Section("Denne handling kræver dit ja") {
                        Text(PhoneAgentTools.specs.first { $0.name == call.tool }?.title ?? call.tool)
                        approvalDetails(call.input)
                        Button("Godkend og fortsæt", systemImage: "checkmark") { agent.approve(id, call: call.id) }
                        Button("Afvis handling", role: .destructive) { agent.reject(id, owner: owner) }
                        Text("Godkendelsen gælder kun de viste oplysninger.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if task.state == .running || task.state == .queued {
                    Section("Ret den igangværende opgave") {
                        TextField("Hvad skal ændres?", text: $clarification, axis: .vertical)
                        Button(readingCorrection ? "Venter på et sikkert stop" : "Ret næste trin", systemImage: "pencil") {
                            let submitted = clarification
                            correctionError = nil
                            readingCorrection = true
                            Task {
                                defer { readingCorrection = false }
                                do {
                                    try await agent.stopAndClarify(task.id, owner: task.owner, text: submitted)
                                    if clarification == submitted { clarification = "" }
                                } catch { correctionError = error.localizedDescription }
                            }
                        }.disabled(readingCorrection || clarification.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Text("Det igangværende trin bliver færdigt, før rettelsen bruges. Opgaven fortsætter derefter med de nye krav.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let correctionError { Text(correctionError).font(.footnote) }
                    }
                }
                if task.state != .running && task.state != .queued {
                    Section("Fortsæt opgaven") {
                        if let provider = task.cloudProvider { Text("Godkendt cloud: " + provider) }
                        else { Picker("Lokal model", selection: $chosenModel) {
                            ForEach(PhoneModels.textOptions.filter { PhoneModels.isReady($0.id) }) { option in Text(option.name).tag(option.id) }
                        } }
                        TextField("Tilføj en præcisering (valgfrit)", text: $clarification, axis: .vertical)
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
                PhoneAgentCostSourcesView(versions: task.visibleCostCitations(taskID: id, owner: owner))
                if let comparison = task.answerDiffInput(taskID: id, owner: owner) {
                    Section("Sammenlign svar") { PhoneAgentAnswerDiffView(input: comparison) }
                }
                Section("Udførte trin") {
                    ForEach(task.receipts) { result in
                        VStack(alignment: .leading, spacing: 8) {
                            let title = PhoneAgentTools.specs.first { $0.name == result.tool }?.title ?? result.tool
                            if let error = result.inlineToolError(title: title) {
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
                            if task.deletedResults.contains(result.id) { Text("Resultatet er slettet").font(.caption).foregroundStyle(.secondary) }
                            else if PhoneAgentTools.canDelete(result.tool) {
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
            .confirmationDialog("Slet det valgte resultat? Andre filer og aftaler bevares.", isPresented: Binding(get: { deletingResult != nil }, set: { if !$0 { deletingResult = nil } }), titleVisibility: .visible) {
                Button("Slet resultat", role: .destructive) {
                    if let callID = deletingResult { Task { await agent.deleteResult(taskID: id, callID: callID) } }
                    deletingResult = nil
                }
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


@MainActor struct PhoneAgentComputerPanel: View {
    let bot: VillageBot
    let api: LiveAPI?
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var request = ""
    @State private var accessRevision = 0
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
                    if !task.answer.isEmpty { ChatTranscriptView(reply: task.answer) }
                    else if task.chatResult != task.message, task.state == .needsHelp || task.state == .paused {
                        ChatTranscriptView(reply: task.chatResult)
                    }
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

private struct PhoneAgentCostSourcesView: View {
    let versions: [AgentCostCitationView]
    var body: some View {
        if !versions.isEmpty {
            Section("Kilder til prissammenligningen") {
                ForEach(versions) { version in
                    DisclosureGroup("Version " + String(version.id + 1)) {
                        ForEach(version.rows) { row in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(row.label).font(.subheadline.weight(.semibold))
                                if let source = row.source {
                                    DisclosureGroup(row.token + " · " + source.title) {
                                        Text(source.excerpt).textSelection(.enabled)
                                    }
                                } else {
                                    Text("Den oprindelige priskilde er ikke tilgængelig.").font(.caption)
                                }
                                if let correction = row.correction {
                                    DisclosureGroup(row.correctedTotal ? "Din rettelse af totalprisen" : "Din fragtbesked") {
                                        Text(correction).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct PhoneAgentAnswerDiffView: View {
    let input: AgentAnswerDiff.Input
    @State private var displayed: AgentAnswerDiff?
    @State private var loadedInput: AgentAnswerDiff.Input?
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("Se hvad rettelsen ændrede", isExpanded: $expanded) {
            if loadedInput == input, let displayed {
                switch displayed {
                case .unchanged: Text("Ingen tekstændringer.")
                case .tooLarge: Text("Udgaverne er for store til sammenligning her.")
                case .cancelled: EmptyView()
                case .changes(let rows):
                    Text("Sammenligner svarteksten, som den blev vist. Det er ikke en kontrol af filerne eller af indholdets rigtighed.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            Label((row.kind == .removed ? "Fjernet" : "Tilføjet") + " · linje \(row.number) · \(row.ending)",
                                  systemImage: row.kind == .removed ? "minus.circle" : "plus.circle")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(row.text.isEmpty ? "(tom linje)" : row.text).textSelection(.enabled)
                        }
                    }
                }
            } else {
                ProgressView("Sammenligner udgaver")
            }
        }
        .task(id: expanded ? input : nil) {
            guard expanded else { return }
            let result = await input.compare()
            guard !Task.isCancelled else { return }
            loadedInput = input
            displayed = result
        }
    }
}
