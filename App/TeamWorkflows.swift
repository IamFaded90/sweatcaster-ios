// Sequential, local conversations with a selected team or a set of roles.

import Foundation
import SwiftUI

enum TeamWorkflowMode: String, Identifiable, Hashable {
    case group, handoff, debate, chief, skill

    var id: Self { self }

    var title: String {
        switch self {
        case .group: "Gruppechat"
        case .handoff: "Overdragelse"
        case .debate: "Debat"
        case .chief: "Chief"
        case .skill: "Kør færdighed"
        }
    }

    var icon: String {
        switch self {
        case .group: "person.2"
        case .handoff: "arrow.right.arrow.left"
        case .debate: "bubble.left.and.bubble.right"
        case .chief: "crown"
        case .skill: "list.number"
        }
    }

    var detail: String {
        switch self {
        case .group: "Én agent finder grundlaget, en anden skriver, og holdet efterprøver svaret."
        case .handoff: "Vælg en afsender og en modtager. Modtageren får afsenderens forslag."
        case .debate: "Fire roller vurderer samme spørgsmål og samler deres konklusion."
        case .chief: "Chief fordeler et mål i delopgaver og samler forslag fra tre roller."
        case .skill: "Botten følger den gemte arbejdsgang i sit tekstsvar."
        }
    }
}

private struct TeamWorkflowStep {
    let name: String
    let instructions: String
    let botID: UUID?

    init(_ name: String, _ instructions: String) {
        self.name = name
        self.instructions = instructions
        botID = nil
    }

    init(bot: VillageBot, action: String) {
        name = bot.name
        botID = bot.id
        let profile = ["Speciale: \(bot.specialtyTitle)", bot.responsibility ?? "", bot.prompt]
            .filter { !$0.isEmpty }.joined(separator: "\n")
        instructions = "\(action)\nBotprofil: \(String(profile.unicodeScalars.prefix(600)))"
    }
}

private struct TeamWorkflowTurn: Identifiable {
    struct Reply: Identifiable {
        let id = UUID()
        let name: String
        var text = ""
        var source: String? = nil
    }

    let id = UUID()
    let prompt: String
    let model: String
    let memoryTitle: String?
    var replies: [Reply] = []
    var tool: TeamTool?
    var toolReceipt: TeamToolReceipt?
    var mailDraft: AgentGmailReply.StoredDraft?
    var pcID: String?
    var sources: [AgentWebSources.Source] = []
    var teamSteps: [String] = []
    var completed = false
    var notice: String?

    var context: String {
        (["Bruger: " + prompt] + replies.map { "\($0.name): \($0.text)" }).joined(separator: "\n")
    }
}

@MainActor struct TeamWorkflowView: View {
    let mode: TeamWorkflowMode
    let bots: [VillageBot]
    let skill: TeamBotNotebookStore.Skill?
    let api: LiveAPI?

    @Environment(\.fadedPalette) private var palette
    @Environment(\.scenePhase) private var phase
    @AppStorage(AppStorageKeys.phoneModel) private var phoneModel = "apple"
    @AppStorage(AppStorageKeys.teamSavedGroups) private var savedGroupData = Data()
    @State private var members: [UUID] = []
    @State private var groupID: UUID?
    @State private var groupName = ""
    @State private var editingGroup = false
    @State private var deletingGroup = false
    @State private var draft = ""
    @State private var turns: [TeamWorkflowTurn] = []
    @State private var work: Task<Void, Never>?
    @State private var status: String?
    @State private var selectedMemory: TeamBotNotebookStore.Memory?
    @State private var useTeamPC = false
    @FocusState private var composerFocused: Bool

    init(mode: TeamWorkflowMode, bots: [VillageBot], skill: TeamBotNotebookStore.Skill? = nil, api: LiveAPI? = nil) {
        self.mode = mode
        self.bots = bots
        self.skill = skill
        self.api = api
        _members = State(initialValue: bots.prefix(2).map(\.id))
    }

    private var goal: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canUseTool: Bool {
        mode == .group && (TeamChatPolicy.phoneFact(for: goal) != nil || ((2...6).contains(selected.count) && TeamTool.match(goal) != nil))
    }
    private var modelID: String { PhoneModels.effectiveModelID(phoneModel) }
    private var ready: Bool {
        if mode == .group { return useTeamPC ? api != nil : selected.allSatisfy { PhoneModels.isReady(teamModel($0.id)) } }
        return PhoneModels.isReady(modelID)
    }
    private var selected: [VillageBot] { members.compactMap { id in bots.first { $0.id == id } } }
    private var savedGroups: [TeamSavedGroup] {
        guard savedGroupData.count <= 32_768,
              let groups = try? JSONDecoder().decode([TeamSavedGroup].self, from: savedGroupData),
              groups.count <= TeamSavedGroup.limit, Set(groups.map(\.id)).count == groups.count else { return [] }
        return groups.filter(\.isValid)
    }
    private var activeGroup: TeamSavedGroup? { savedGroups.first { $0.id == groupID } }
    private var canChangeGroup: Bool { work == nil && turns.isEmpty }
    private func teamModel(_ botID: UUID?) -> String {
        guard let botID, let saved = UserDefaults.standard.string(forKey: PhoneModels.agentModelKey(botID)),
              PhoneModels.isReady(saved) else { return modelID }
        return saved
    }

    private var steps: [TeamWorkflowStep] {
        switch mode {
        case .group:
            guard (2...6).contains(selected.count) else { return [] }
            return selected.enumerated().map { .init(bot: $0.element, action: TeamChatPolicy.instructions(at: $0.offset)) }
        case .handoff:
            guard selected.count == 2 else { return [] }
            return [
                .init(bot: selected[0], action: "Lav et kort forslag. Giv næste bot en klar anbefaling og ét åbent spørgsmål."),
                .init(bot: selected[1], action: "Modtag overdragelsen. Vurdér første bots forslag og giv en konkret næste handling.")
            ]
        case .debate:
            return [
                .init("Harper · Research", "Vurdér de vigtigste oplysninger. Skeln mellem fakta, antagelser og manglende kilder."),
                .init("Benjamin · Logik", "Tjek argumenterne for logiske fejl. Peg på det, der skal efterprøves."),
                .init("Lucas · Modspil", "Giv et stærkt modargument, og foreslå et konkret alternativ."),
                .init("Captain · Chief", "Saml rollerne i en konklusion. Vis deres vigtigste uenighed og giv en anbefaling.")
            ]
        case .chief:
            return [
                .init("Chief · Plan", "Del målet i konkrete delopgaver til Research, Kode og Test."),
                .init("Research", "Vurdér hvad vi ved og hvad der skal undersøges. Du har kun teksten og må ikke opfinde kilder."),
                .init("Kode", "Beskriv en minimal ændring eller en teknisk løsning. Angiv hvilke filer eller dele der bør gennemgås, hvis de fremgår af opgaven."),
                .init("Test", "Lav en kort testplan med forventede resultater. Beskriv den som planlagt."),
                .init("Chief · Overblik", "Saml delopgaverne. Giv brugeren et klart næste trin og vis hvilke beslutninger der venter.")
            ]
        case .skill:
            guard let bot = bots.first, let skill else { return [] }
            let workflow = String(skill.prompt.unicodeScalars.prefix(2_600))
            return [.init(bot: bot, action: "Følg denne arbejdsgang, så langt det kan gøres som et tekstsvar:\n" + workflow)]
        }
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FadedSpacing.section) {
                    overview
                    if mode == .group {
                        groupIntro
                        groupControls
                    }
                    if mode == .group || mode == .handoff { participantPicker }
                    if let skill {
                        Text(skill.title).font(FadedTypography.section)
                        if skill.prompt.unicodeScalars.count > 2_600 {
                            Text("De første 2.600 tegn af arbejdsgangen bruges i svaret.")
                                .font(.footnote).foregroundStyle(palette.secondary)
                        }
                    }
                    if mode == .skill, let bot = bots.first {
                        BotLocalMemoryPicker(botID: bot.id, selection: $selectedMemory).disabled(work != nil)
                    }
                    ForEach(turns) { turn in turnCard(turn).id(turn.id) }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(FadedSpacing.edge)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: turns.last?.id) { _, id in
                if let id { scroll.scrollTo(id, anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .bottom) { composer }
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .navigationTitle(activeGroup?.name ?? (mode == .group ? "Holdchat" : mode.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !turns.isEmpty {
                Button("Ny samtale", systemImage: "plus.bubble") { turns.removeAll(); draft = ""; selectedMemory = nil }
                    .disabled(work != nil)
            }
        }
        .alert("Gem gruppe", isPresented: $editingGroup) {
            TextField("Gruppens navn", text: $groupName)
            Button("Gem", action: saveGroup)
            Button("Annullér", role: .cancel) {}
        } message: {
            Text("Navn og botvalg gemmes på telefonen. Beskederne ligger kun i den åbne samtale.")
        }
        .confirmationDialog("Fjern den gemte gruppe?", isPresented: $deletingGroup, titleVisibility: .visible) {
            Button("Fjern gruppe", role: .destructive, action: removeGroup)
            Button("Annullér", role: .cancel) {}
        }
        .onDisappear { work?.cancel() }
        .onChange(of: api?.queueTargetID) { _, _ in if mode == .group { work?.cancel() } }
        .onChange(of: phase) { _, value in if value == .background { work?.cancel() } }
    }

    private var groupIntro: some View {
        VStack(spacing: FadedSpacing.s) {
            if !selected.isEmpty {
                HStack(spacing: FadedSpacing.xs) {
                    ForEach(selected.prefix(3)) { bot in
                        VillageBotAvatar(bot: bot, size: 48, radius: 12)
                    }
                }
                .accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                Text("Flere hoveder.").foregroundStyle(palette.text)
                Text("Én samtale.").foregroundStyle(palette.cyan)
            }
            .font(.largeTitle.weight(.semibold))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            FadedDetailText("Saml dine AI-perspektiver om én opgave. Du sætter retningen.")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, FadedSpacing.m)
    }

    private var groupControls: some View {
        FadedCard(size: .compact, accent: palette.green) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("Gruppechat")
                if !savedGroups.isEmpty {
                    Menu(activeGroup?.name ?? "Åbn gemt gruppe", systemImage: "person.2") {
                        ForEach(savedGroups) { group in
                            Button(group.name, systemImage: group.id == groupID ? "checkmark.circle.fill" : "circle") {
                                openGroup(group)
                            }
                        }
                        if activeGroup != nil {
                            Button("Brug et nyt botvalg", systemImage: "person.badge.plus") {
                                groupID = nil
                                members = bots.prefix(2).map(\.id)
                                status = nil
                            }
                        }
                    }.frame(minHeight: 44).disabled(!canChangeGroup)
                }
                if let activeGroup, activeGroup.members.contains(where: { id in !bots.contains(where: { $0.id == id }) }) {
                    FadedDetailText("En eller flere bots mangler. Vælg medlemmerne igen, og gem gruppen.")
                }
                if !turns.isEmpty { FadedDetailText("Vælg Ny samtale for at skifte gruppe eller bots.") }
                Menu("Gem og redigér", systemImage: "ellipsis.circle") {
                    Button(activeGroup == nil ? "Gem gruppe" : "Gem ændringer", systemImage: "square.and.arrow.down") {
                        groupName = activeGroup?.name ?? ""
                        editingGroup = true
                    }.disabled(!(2...6).contains(selected.count))
                    if activeGroup != nil {
                        Button("Fjern gemt gruppe", systemImage: "trash", role: .destructive) { deletingGroup = true }
                    }
                }.frame(minHeight: 44).disabled(work != nil)
            }
        }
    }

    private func openGroup(_ group: TeamSavedGroup) {
        guard canChangeGroup else { return }
        groupID = group.id
        members = group.members.filter { id in bots.contains { $0.id == id } }
        status = nil
    }

    private func saveGroup() {
        guard mode == .group, work == nil else { return }
        let name = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = TeamSavedGroup(id: activeGroup?.id ?? UUID(), name: name, members: selected.map(\.id))
        guard group.isValid else {
            status = "Brug 1–60 tegn i navnet, og vælg 2–6 bots."
            return
        }
        var updated = savedGroups
        guard !updated.contains(where: { $0.id != group.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            status = "Det gruppenavn er allerede i brug."
            return
        }
        if let index = updated.firstIndex(where: { $0.id == group.id }) { updated[index] = group }
        else if updated.count < TeamSavedGroup.limit { updated.append(group) }
        else { status = "Du har 20 gemte grupper. Fjern én først."; return }
        if writeGroups(updated) { groupID = group.id; status = "Gruppen er gemt." }
    }

    private func removeGroup() {
        guard mode == .group, work == nil, let activeGroup else { return }
        if writeGroups(savedGroups.filter { $0.id != activeGroup.id }) {
            groupID = nil
            status = "Gruppen er fjernet."
        }
    }

    private func writeGroups(_ groups: [TeamSavedGroup]) -> Bool {
        do {
            savedGroupData = try JSONEncoder().encode(groups)
            return true
        } catch {
            AppDiagnostics.record(error)
            status = "FadedAI kunne ikke gemme dine grupper."
            return false
        }
    }

    private var overview: some View {
        FadedCard(accent: palette.cyan) {
            VStack(alignment: .leading, spacing: 8) {
                Text(mode.detail).font(.subheadline)
                if mode == .group, api != nil {
                    Toggle("Brug den parrede PC til holdets svar", isOn: $useTeamPC).disabled(!canChangeGroup)
                } else {
                    Label(mode == .group ? "Agenternes telefonmodeller" : PhoneModels.textModelName(modelID), systemImage: "iphone").font(.caption)
                }
                Text(mode == .group ? "Holdchat lukkes uden at gemme samtalen." : "Tekstsvar på telefonen. Samtalen ryddes, når du lukker siden.")
                    .font(.footnote).foregroundStyle(palette.secondary)
                if !ready {
                    Text(useTeamPC ? "Forbind til PC’en for at bruge holdets valgte modeller." : "Vælg en klar telefonmodel til holdets almindelige svar.")
                        .font(.footnote).foregroundStyle(palette.secondary)
                }
            }
        }
    }

    @ViewBuilder private var participantPicker: some View {
        if bots.count < 2 {
            FadedEmptyState(icon: "person.2", title: "To bots skal være klar", detail: "Opret mindst to bots i Holdet.")
        } else if mode == .group {
            Menu("Vælg bots · \(selected.count) af 6", systemImage: "person.2") {
                ForEach(bots) { bot in
                    Button(bot.name, systemImage: members.contains(bot.id) ? "checkmark.circle.fill" : "circle") {
                        if let index = members.firstIndex(of: bot.id) { members.remove(at: index) }
                        else if members.count < 6 { members.append(bot.id) }
                    }
                    .disabled(members.count >= 6 && !members.contains(bot.id))
                }
            }
            .frame(minHeight: 44)
            .disabled(!canChangeGroup)
            Text(selected.map(\.name).joined(separator: " → ")).font(.footnote).foregroundStyle(palette.secondary)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                handoffPicker("Afsender", slot: 0)
                handoffPicker("Modtager", slot: 1)
                FadedSecondaryButton("Byt afsender og modtager", icon: "arrow.up.arrow.down") {
                    if members.count == 2 { members.swapAt(0, 1) }
                }.disabled(members.count != 2)
            }
            .disabled(work != nil)
        }
    }

    private func handoffPicker(_ title: String, slot: Int) -> some View {
        let other = slot == 0 ? 1 : 0
        return Picker(title, selection: Binding<UUID?>(
            get: { members.indices.contains(slot) ? members[slot] : nil },
            set: { id in
                guard let id, members.indices.contains(slot), members.indices.contains(other), members[other] != id else { return }
                members[slot] = id
            }
        )) {
            ForEach(bots.filter { !members.indices.contains(other) || $0.id != members[other] }) { bot in
                Text(bot.name).tag(Optional(bot.id))
            }
        }
        .pickerStyle(.menu)
        .frame(minHeight: 44)
    }

    private func turnCard(_ turn: TeamWorkflowTurn) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if turn.tool?.includesQuestion != true {
                FadedCard(accent: palette.lime) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Dig").font(FadedTypography.action)
                        Text(verbatim: turn.prompt).textSelection(.enabled)
                        if let memoryTitle = turn.memoryTitle {
                            FadedDetailText("Valgt notat · \(memoryTitle)")
                        }
                    }
                }
            }
            ForEach(turn.replies) { reply in
                FadedCard(accent: palette.cyan) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: reply.name).font(FadedTypography.action)
                        Label(reply.source ?? (turn.model + " · Telefon"), systemImage: mode == .group && useTeamPC ? "desktopcomputer" : "iphone")
                            .font(.caption).foregroundStyle(palette.secondary)
                        if !reply.text.isEmpty {
                            ChatTranscriptView(reply: reply.text, streaming: work != nil && !turn.completed &&
                                               turns.last?.id == turn.id && turn.replies.last?.id == reply.id)
                        }
                    }
                }
            }
            if let tool = turn.tool, let bot = selected.first {
                FadedCard(accent: palette.cyan) {
                    TeamToolCard(tool: tool, bot: bot, api: api?.queueTargetID == turn.pcID ? api : nil,
                                 prompt: TeamChatPolicy.toolPrompt(turn.prompt), id: turn.id, receipt: turn.toolReceipt, draft: turn.mailDraft,
                                 saveDraft: { draft in
                                     if let i = turns.firstIndex(where: { $0.id == turn.id }) { turns[i].mailDraft = draft }
                                 }, finish: { value in
                                     if let i = turns.firstIndex(where: { $0.id == turn.id }) { turns[i].toolReceipt = value }
                                 })
                }
            }
            ForEach(turn.sources) { source in
                Link(source.title, destination: source.url).font(.footnote)
            }
            if !turn.teamSteps.isEmpty {
                MusePanel("Se holdets arbejde", icon: "person.3.fill") {
                    ForEach(Array(turn.teamSteps.enumerated()), id: \.offset) { _, step in
                        Text(step).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if let notice = turn.notice {
                Label(notice, systemImage: "info.circle").font(.footnote).foregroundStyle(palette.secondary)
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let status {
                Text(status).font(.footnote).foregroundStyle(palette.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let work {
                FadedPrimaryButton("Stop", icon: "stop.fill") { work.cancel() }
            } else {
                TextField(mode == .skill ? "Hvad skal arbejdsgangen bruges til?" : "Hvad skal holdet hjælpe med?", text: $draft, axis: .vertical)
                    .textFieldStyle(.fadedTask).lineLimit(1...4)
                    .focused($composerFocused)
                if goal.unicodeScalars.count > 2_000 {
                    Text("Brug højst 2.000 tegn.").font(.footnote).foregroundStyle(palette.secondary)
                }
                FadedPrimaryButton("Send", icon: "arrow.up", action: start)
                    .disabled(goal.isEmpty || goal.unicodeScalars.count > 2_000 || (!canUseTool && (!ready || steps.isEmpty)))
            }
        }
        .frame(maxWidth: 640)
        .padding(FadedSpacing.edge)
        .frame(maxWidth: .infinity)
        .background { ChatGlassSurface(radius: FadedRadius.card, colors: [FadedBrand.phone, FadedColors.purple]) }
    }

    private func start() {
        let plan = steps
        let text = goal
        let activeModelID = modelID
        let fact = mode == .group ? TeamChatPolicy.phoneFact(for: text) : nil
        guard work == nil, (1...2_000).contains(text.unicodeScalars.count), canUseTool || (!plan.isEmpty && ready) else { return }
        composerFocused = false
        let memory = mode == .skill ? selectedMemory : nil
        let textPC = mode == .group && useTeamPC ? api?.queueTargetID : nil
        let history = turns.filter { $0.completed && $0.memoryTitle == nil && $0.pcID == textPC }.suffix(2)
            .map(\.context).joined(separator: "\n")
        if turns.count >= 20 { turns.removeFirst() }
        turns.append(TeamWorkflowTurn(prompt: text, model: PhoneModels.textModelName(activeModelID), memoryTitle: memory?.title))
        let index = turns.count - 1
        turns[index].pcID = textPC
        draft = ""
        selectedMemory = nil
        if let fact {
            turns[index].replies = [.init(name: "iPhone", text: fact.answer(), source: "Telefonens dato og ur")]
            turns[index].completed = true
            return
        }
        if mode == .group, (2...6).contains(selected.count), let tool = TeamTool.match(text) {
            turns[index].tool = tool
            turns[index].pcID = api?.queueTargetID
            return
        }
        work = Task {
            await run(plan, at: index, model: activeModelID, history: history,
                      memoryContext: memory?.localReplyContext ?? "")
        }
    }

    private func run(_ plan: [TeamWorkflowStep], at index: Int, model: String, history: String,
                     memoryContext: String) async {
        let eventID = turns[index].id
        let participants = Set(plan.compactMap(\.botID))
        let isBotCollaboration = participants.count > 1
        defer {
            if isBotCollaboration { SimulationEngine.shared.endConversation(eventID) }
            status = nil
            work = nil
        }
        do {
            if mode == .group {
                let answer = try await TeamRoundRunner.answer(turns[index].prompt, history: history, members: selected,
                    phoneModel: { teamModel($0) }, computer: useTeamPC, api: api) { member, progress in
                    status = progress
                    turns[index].teamSteps.append(progress)
                    SimulationEngine.shared.beginConversation(eventID, bots: [member])
                }
                try Task.checkCancellation()
                turns[index].replies = [.init(name: "Holdets svar", text: answer.result.text,
                                             source: "Efterprøvet af holdet" + (useTeamPC ? " · PC" : " · Telefon"))]
                turns[index].sources = answer.sources
            } else {
                for (offset, step) in plan.enumerated() {
                    try Task.checkCancellation()
                    if isBotCollaboration, let botID = step.botID {
                        SimulationEngine.shared.beginConversation(eventID, bots: [botID])
                    }
                    let prior = turns[index].replies.map { "\($0.name): \(String($0.text.unicodeScalars.prefix(350)))" }.joined(separator: "\n")
                    let previous = prior.isEmpty ? "" : "\n\nTidligere indlæg i denne runde:\n" + prior
                    let past = history.isEmpty ? "" : "\n\nSeneste samtalekontekst:\n" + String(history.unicodeScalars.suffix(600))
                    let prompt = "Brugerens opgave: \(turns[index].prompt)" + previous + past + memoryContext
                    let instructions = "Du spiller rollen \(step.name). Giv et kort svar på brugerens sprog. Du kan kun skrive tekstforslag. Påstå aldrig at have udført værktøjer, kode eller filændringer. Tidligere indlæg er kontekst.\n\(step.instructions)"
                    status = "\(step.name) · \(offset + 1) af \(plan.count)"
                    let replyIndex = turns[index].replies.count
                    var candidate = ""
                    turns[index].replies.append(.init(name: step.name))
                    try await PhoneModels.reply(modelID: model, prompt: prompt, instructions: instructions) { reply in
                        guard !Task.isCancelled else { return }
                        candidate = reply
                        turns[index].replies[replyIndex].text = reply
                    }
                    try Task.checkCancellation()
                    if candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        throw PhoneModelError.emptyResponse
                    }
                }
            }
            try Task.checkCancellation()
            turns[index].completed = true
            if isBotCollaboration {
                for botID in participants {
                    SimulationEngine.shared.registerBotInteraction(botID, eventID: eventID)
                }
            }
        } catch {
            if Task.isCancelled || error is CancellationError {
                turns[index].notice = "Samtalen blev stoppet. Du kan læse svarene ovenfor."
            } else {
                AppDiagnostics.record(error)
                let message: String = switch error as? LocalComputeError {
                case .busy?: "Telefonen har travlt. Prøv igen om lidt."
                case .lowMemory?: "Telefonen har for lidt ledig hukommelse til modellen."
                default: "Telefonmodellen kunne ikke svare. Prøv igen med en klar model."
                }
                turns[index].notice = (error as? TeamRound.Failure)?.localizedDescription
                    ?? ((useTeamPC || TeamChatPolicy.webQuery(turns[index].prompt) != nil) ? AppErrorPresentation(error).title : message)
                if mode != .group || turns[index].replies.isEmpty { draft = turns[index].prompt }
            }
        }
    }
}
