import SwiftUI
import UniformTypeIdentifiers
import NaturalLanguage

private struct AgentSkillDocument: FileDocument {
    static var markdown: UTType { UTType(filenameExtension: "md") ?? .plainText }
    static var readableContentTypes: [UTType] { [markdown] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw AgentSkillLibrary.Failure.format }
        data = contents
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// One optional draft edit in either local chat. No suggestion reads message
/// history or starts generation. Dismissing it does not edit the saved rule.
@MainActor struct AgentWorkflowSuggestion: View {
    let owner: UUID
    @Binding var draft: String
    let limit: Int
    @State private var hint: AgentSkillLibrary.WorkflowHint?
    @State private var hidden = false
    @Environment(\.verticalSizeClass) private var sizeClass
    private let store = AgentSkillLibrary.Store()

    var body: some View {
        VStack(spacing: 0) {
            if let hint, !hidden, hint.method.workflowOwner == owner, sizeClass != .compact {
                HStack(spacing: FadedSpacing.xs) {
                    Button {
                        let available = PhoneAgentToolAccess.skillCapabilities(owner: owner)
                        if hint.similarity == nil || PhoneAgentToolAccess.allowed("memory_search", owner: owner),
                           let updated = store.applying(hint, owner: owner, draft: draft,
                                                       available: available, limit: limit) {
                            draft = updated
                        }
                        self.hint = nil
                    } label: {
                        HStack {
                            Image(systemName: "list.bullet.rectangle")
                            VStack(alignment: .leading, spacing: 2) {
                                Text((hint.method.appliesCheckAutomatically ? "Brug hele metoden · " : "Føj til kladden · ") + hint.method.name).font(.subheadline.bold()).lineLimit(1)
                                Text(hint.reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "plus.circle")
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityHint("Tilføjer metoden til kladden. Du sender selv beskeden.")
                    Button { hidden = true; self.hint = nil } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Skjul forslaget i denne kladde")
                }
                .buttonStyle(.plain)
                .padding(.leading, FadedSpacing.m)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, FadedSpacing.edge)
            }
        }
        .task(id: owner.uuidString + draft) {
            hint = nil
            if draft.isEmpty { hidden = false }
            guard !hidden, draft.count >= 8, sizeClass != .compact,
                  !AgentSkillLibrary.firstLineIsInvocation(draft),
                  !AgentSkillLibrary.Recipe.hasMarker(draft) else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard !Task.isCancelled, !hidden, let methods = try? store.load(),
                  methods.contains(where: { $0.workflowOwner == owner && $0.rule != nil }) else { return }
            hint = AgentSkillLibrary.WorkflowHint.best(in: methods, owner: owner, draft: draft,
                available: PhoneAgentToolAccess.skillCapabilities(owner: owner), limit: limit)
            guard hint == nil, (20...360).contains(draft.count),
                  PhoneAgentToolAccess.allowed("memory_search", owner: owner),
                  methods.contains(where: { $0.workflowOwner == owner && $0.enabledFor.contains(owner) && $0.rule != nil })
            else { return }
            let query = draft
            let labels = AgentSkillLibrary.WorkflowRule.Condition.allCases.map { ($0.rawValue, $0.title) }
            let scores = await Self.localScores(query, labels: labels)
            guard !Task.isCancelled, !hidden, query == draft,
                  PhoneAgentToolAccess.allowed("memory_search", owner: owner),
                  let similarity = AgentSkillLibrary.WorkflowHint.Similarity(draft: query, scores: scores),
                  let fresh = try? store.load() else { return }
            hint = AgentSkillLibrary.WorkflowHint.best(in: fresh, owner: owner, draft: query,
                available: PhoneAgentToolAccess.skillCapabilities(owner: owner), limit: limit, similarity: similarity)
        }
    }

    nonisolated private static func localScores(_ query: String, labels: [(String, String)]) async -> [String: Float] {
        let system = ProcessInfo.processInfo
        guard !Task.isCancelled, !system.isLowPowerModeEnabled, system.thermalState == .nominal,
              LocalCompute.headroom > 1_536 * 1_048_576,
              let model = LocalTextRanking.installedEmbedding() else { return [:] }
        defer { model.unload() }
        guard let vector = LocalTextRanking.vector(for: query, using: model) else { return [:] }
        var scores: [String: Float] = [:]
        for (key, title) in labels {
            guard !Task.isCancelled, system.thermalState == .nominal,
                  let sample = LocalTextRanking.vector(for: title, using: model) else { return [:] }
            scores[key] = LocalTextRanking.similarity(vector, sample)
        }
        return scores
    }
}

@MainActor struct AgentSkillsView: View {
    let bot: VillageBot
    var onResult: (String) -> Void = { _ in }
    var onDraft: (String) -> Void = { _ in }
    @State private var skills: [AgentSkillLibrary.Skill] = []
    @State private var importing = false
    @State private var exporting = false
    @State private var exportDocument: AgentSkillDocument?
    @State private var showContacts = false
    @State private var editing: AgentSkillLibrary.Skill?
    @State private var deleting: AgentSkillLibrary.Skill?
    @State private var notice: String?
    @State private var context: [AgentPhoneContext.Item] = []
    @State private var previewQuestion = ""
    @Environment(\.dismiss) private var dismiss
    private let store = AgentSkillLibrary.Store()
    private var available: Set<String> { PhoneAgentToolAccess.skillCapabilities(owner: bot.id) }
    private var visibleSkills: [AgentSkillLibrary.Skill] { skills.filter { $0.visible(to: bot.id) } }
    var body: some View {
        NavigationStack {
            List {
                Section("Værktøjer på telefonen") {
                    if bot.id != VillageBot.lumiID {
                        NavigationLink { PhoneToolPermissionsView(owner: bot.id) } label: {
                            LumiStudioTile(title: "Værktøjer og adgang", symbol: "slider.horizontal.3",
                                           picture: MuseTool.office.artwork, height: 100)
                        }
                    }
                    Button { showContacts = true } label: {
                        LumiStudioTile(title: "Find en kontakt", symbol: "person.crop.circle",
                                       picture: MuseTool.garden.artwork, height: 100)
                    }.buttonStyle(MusePress())
                    DisclosureGroup("Sådan bruger du værktøjerne") {
                        Text("Brug kalender og alarmer fra chatten. Find kamera, browser og filer under Værktøjer.").font(.footnote).foregroundStyle(.secondary)
                    }
                }.museRowSurface()
                if bot.id != VillageBot.lumiID {
                    AgentSkillStyleChoices(owner: bot.id)
                    Section {
                        NavigationLink {
                            AgentRecipePicker(owner: bot.id) { text in
                                onDraft(text)
                                dismiss()
                            }
                        } label: {
                            LumiStudioTile(title: "Vælg iPhone-metode", symbol: "list.bullet.rectangle",
                                           picture: MuseTool.feather.artwork, subtitle: "Åbn i kladden")
                        }
                    } footer: {
                        Text("Prøv en arbejdsmetode i kladden. Du kan se, hvilke kilder den læser, og hvad du skal godkende.")
                    }.museRowSurface()
                }
                if !context.isEmpty {
                    Section("Valgt til næste opgave") {
                        ForEach(Array(context.enumerated()), id: \.offset) { _, item in VStack(alignment: .leading) { Text(item.title); Text(item.source).font(.caption).foregroundStyle(.secondary) } }
                        Button("Ryd opfølgningskontekst", systemImage: "trash", role: .destructive) { do { try AgentPhoneContext.Store().clear(bot.id); load() } catch { notice = error.localizedDescription } }
                    }.museRowSurface()
                }
                Section("Færdigheder til \(bot.name)") {
                    if visibleSkills.isEmpty { Text("Importér en SKILL.md-fil. Du kan gennemgå teksten og slå den til for denne agent.") }
                    ForEach(visibleSkills) { skill in skillRow(skill) }
                }.museRowSurface()
                Section("Prøv en besked") {
                    TextField("Fx Lav et svarudkast", text: $previewQuestion)
                    if !previewQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let matches = store.selected(bot: bot.id, question: previewQuestion, available: available)
                        Text(matches.isEmpty ? "Ingen aktive færdigheder matcher." : matches.map(\.name).joined(separator: " · "))
                    }
                    Text("Lokale opgaver kan bruge op til to relevante færdigheder. Prøven vælger kun arbejdsmetoder.").font(.footnote).foregroundStyle(.secondary)
                }.museRowSurface()
                Section("Forslag til færdigheder") {
                    ForEach(AgentSkillLibrary.suggested, id: \.name) { skill in
                        DisclosureGroup(skill.name) {
                            Text(skill.instructions).font(.footnote)
                            if let examples = skill.examples {
                                Text(examples.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                            }
                            Button("Tilføj til biblioteket", systemImage: "plus") {
                                do {
                                    try store.add(skill)
                                    load()
                                    notice = "\(skill.name) er tilføjet. Slå den til for \(bot.name), når du vil bruge den."
                                } catch { notice = error.localizedDescription }
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }.museRowSurface()
                Section {
                    Button { importing = true } label: {
                        LumiStudioTile(title: "Importér SKILL.md", symbol: "square.and.arrow.down",
                                       picture: MuseTool.sketch.artwork, height: 92)
                    }.buttonStyle(MusePress())
                    PasteButton(payloadType: String.self) { values in if let text = values.first { importSkill(Data(text.utf8)) } }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                }.museRowSurface()
            }.musePageSurface().navigationTitle("Færdigheder og telefonværktøjer").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Luk") { dismiss() } }.onAppear(perform: load)
                .fileExporter(isPresented: $exporting, document: exportDocument,
                              contentType: AgentSkillDocument.markdown, defaultFilename: "SKILL.md") { result in
                    exportDocument = nil
                    switch result {
                    case .success: notice = "SKILL.md er gemt som en selvstændig kopi i Filer."
                    case .failure(let error): notice = error.localizedDescription
                    }
                }
                .fileImporter(isPresented: $importing, allowedContentTypes: [AgentSkillDocument.markdown, .plainText, .text]) { result in
                    do {
                        let url = try result.get(), scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 24_000 else { throw AgentSkillLibrary.Failure.format }
                        importSkill(try Data(contentsOf: url))
                    } catch { notice = error.localizedDescription }
                }
                .sheet(isPresented: $showContacts, onDismiss: load) { AgentContactsView(bot: bot, onResult: onResult) }
                .sheet(item: $editing, onDismiss: load) { skill in
                    AgentRuleEditor(skill: skill) { try store.change(skill, owner: bot.id, $0) }
                }
                .confirmationDialog("Slet fra biblioteket?", isPresented: Binding(
                    get: { deleting != nil }, set: { if !$0 { deleting = nil } }
                ), presenting: deleting) { skill in
                    Button("Slet \(skill.name)", role: .destructive) { apply(.remove, to: skill) }
                    Button("Annuller", role: .cancel) {}
                } message: { skill in
                    Text(skill.workflowOwner == nil
                         ? "Færdigheden fjernes for alle agenter. Kildefilen og tidligere opgaver bevares."
                         : "Færdigheden og alle regelversioner fjernes fra \(bot.name). Opgaver, resultater, kildefiler og eksporterede kopier bevares.")
                }
        }
    }
    private func skillRow(_ skill: AgentSkillLibrary.Skill) -> some View {
        let missing = Set(skill.requestedTools).subtracting(available).sorted()
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(skill.name, isOn: Binding(
                get: { skill.enabledFor.contains(bot.id) }, set: { apply(.enable($0), to: skill) }
            )).disabled(!skill.unsupported.isEmpty)
            Text(skill.description).font(.subheadline).foregroundStyle(.secondary)
            if !skill.unsupported.isEmpty {
                Text("Disse værktøjer findes ikke her: " + skill.unsupported.joined(separator: ", ")).font(.caption)
            } else if !missing.isEmpty {
                Text("Afventer værktøjer: " + missing.joined(separator: ", ")).font(.caption)
            }
            DisclosureGroup("Se instruktionerne") {
                Text(verbatim: skill.effectiveInstructions).font(.footnote).textSelection(.enabled)
            }
            if skill.requiresExplicitUse == true {
                if let rule = skill.rule { Text(rule.condition.title).font(.subheadline) }
                Button {
                    editing = skill
                } label: {
                    MuseControlLabel(title: "Redigér regel · v\(skill.revision)", icon: "slider.horizontal.3")
                }.buttonStyle(MusePress())
                DisclosureGroup("Afprøv og eksportér SKILL.md") {
                    Text("Kopien har navn, trin og regel. Du aktiverer selv ved import og sletter kopien i Filer.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        do {
                            let data = try store.exportFile(skill, owner: bot.id)
                            let copy = try AgentSkillLibrary.parse(data, owner: bot.id)
                            previewQuestion = copy.invocation
                            notice = missing.isEmpty
                                ? "SKILL.md kunne genindlæses med de samme trin. Ingen værktøjer blev brugt."
                                : "SKILL.md kunne genindlæses. Mangler adgang til " + missing.joined(separator: ", ")
                        } catch { notice = error.localizedDescription }
                    } label: {
                        MuseControlLabel(title: "Afprøv uden at sende", icon: "list.bullet.clipboard")
                    }.buttonStyle(MusePress())
                    Button {
                        do {
                            exportDocument = AgentSkillDocument(data: try store.exportFile(skill, owner: bot.id))
                            exporting = true
                        } catch { notice = error.localizedDescription }
                    } label: {
                        MuseControlLabel(title: "Gem SKILL.md i Filer", icon: "archivebox")
                    }.buttonStyle(MusePress())
                }
                Button {
                    onDraft(skill.invocation)
                    dismiss()
                } label: {
                    MuseControlLabel(title: "Føj til kladden", icon: "pencil.line")
                }.buttonStyle(MusePress())
                .disabled(!skill.enabledFor.contains(bot.id) || !missing.isEmpty || !skill.unsupported.isEmpty)
                .frame(minHeight: 44)
            }
            Button(skill.workflowOwner != nil ? "Slet hos denne AI" : "Slet for alle agenter",
                   systemImage: "trash", role: .destructive) { deleting = skill }.frame(minHeight: 44)
        }.buttonStyle(.borderless).padding(.vertical, 4)
    }

    private func load() { do { skills = try store.load(); context = try AgentPhoneContext.Store().load(bot.id) } catch { notice = error.localizedDescription } }
    private func apply(_ change: AgentSkillLibrary.Store.Change, to skill: AgentSkillLibrary.Skill) {
        do { try store.change(skill, owner: bot.id, change); notice = nil }
        catch { notice = error.localizedDescription }
        load()
    }
    private func importSkill(_ data: Data) { do { let skill = try store.importFile(data, owner: bot.id); load(); notice = "\(skill.name) er importeret. Gennemgå den og slå den til for \(bot.name)." } catch { notice = error.localizedDescription } }
}

@MainActor private struct AgentSkillStyleChoices: View {
    let owner: UUID
    @State private var values: [String] = []
    @State private var notice: String?

    var body: some View {
        Section {
            DisclosureGroup("Svarstil hos denne AI") {
                ForEach(AgentChatPreferences.StyleChoice.allCases, id: \.self) { category in
                    Picker(category.rawValue, selection: Binding<String?>(
                        get: { category.selected(in: values) },
                        set: { choice in
                            let saved = category.set(choice, owner: owner, snapshot: values)
                            values = AgentChatPreferences.values(for: owner)
                            notice = saved ? nil : "Intet ændret. Tjek de gemte ønsker og ledig plads."
                        }
                    )) {
                        Text("Intet personligt valg").tag(nil as String?)
                        ForEach(category.choices, id: \.self) { option in
                            Text(option).tag(Optional(option))
                        }
                    }
                }
                Text("Vælg Intet personligt valg for at fjerne denne bots ønske. Fælles ønsker bevares. Din besked går først.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !PhoneAgentToolAccess.allowed("memory_search", owner: owner) {
                    Text("Gemte ønsker er slået fra i lokale agentopgaver, mens hukommelse er deaktiveret.")
                        .font(.footnote)
                }
                if let notice { Text(notice).font(.footnote) }
            }
        }.onAppear { values = AgentChatPreferences.values(for: owner) }.museRowSurface()
    }
}

@MainActor private struct AgentRuleFields: View {
    typealias Rule = AgentSkillLibrary.WorkflowRule
    @Binding var rule: Rule?

    var body: some View {
        Section("Regel for den valgte metode") {
            Picker("Betingelse", selection: Binding<Rule.Condition?>(
                get: { rule?.condition },
                set: { condition in
                    let fallback = rule?.unclear ?? .flag
                    rule = condition.map { Rule(condition: $0, unclear: fallback) }
                }
            )) {
                Text("Ingen regel").tag(nil as Rule.Condition?)
                ForEach(Rule.Condition.allCases, id: \.self) { condition in
                    Text(condition.title).tag(Optional(condition))
                }
            }
            if let active = rule {
                Picker("Ved tvivl", selection: Binding(
                    get: { active.unclear }, set: { rule?.unclear = $0 }
                )) {
                    ForEach(Rule.Unclear.allCases, id: \.self) { fallback in
                        Text(fallback.title).tag(fallback)
                    }
                }
                Text(active.instruction).font(.subheadline)
                DisclosureGroup("Se tre fiktive eksempler") {
                    ForEach(active.examples, id: \.input) { example in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(example.input).font(.subheadline.weight(.medium))
                            Text(active.outcome(example.matches)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Text("Forhåndsvisning af reglen. Der kaldes ingen model eller værktøjer.").font(.caption)
                }
            }
        }.museRowSurface()
    }
}

@MainActor private struct AgentRuleEditor: View {
    let skill: AgentSkillLibrary.Skill
    let change: (AgentSkillLibrary.Store.Change) throws -> Void
    @State private var rule: AgentSkillLibrary.WorkflowRule?
    @State private var lesson = ""
    @State private var proposalID: UUID?
    @State private var clearingHistory = false
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss

    init(skill: AgentSkillLibrary.Skill, change: @escaping (AgentSkillLibrary.Store.Change) throws -> Void) {
        self.skill = skill
        self.change = change
        _rule = State(initialValue: skill.rule)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Gemt · v\(skill.revision)") {
                    Text(skill.description)
                    Text(skill.rule?.instruction ?? "Ingen regel").font(.subheadline).foregroundStyle(.secondary)
                    if let owner = skill.workflowOwner, skill.enabledFor.contains(owner), skill.rule != nil {
                        Label(skill.appliesCheckAutomatically ? "Automatisk kontrol er slået til" : "Kun efter eget valg",
                              systemImage: skill.appliesCheckAutomatically ? "checkmark.shield.fill" : "hand.tap")
                        Button(skill.appliesCheckAutomatically ? "Slå automatisk kontrol fra" : "Brug reglen i lignende opgaver") {
                            apply(.automaticCheck(!skill.appliesCheckAutomatically))
                        }
                        .disabled(rule != skill.rule || proposalID != nil)
                        Text("Kræver hukommelse og en relevant besked. Ingen filer eller godkendelser overføres. Aktivér igen efter ændring.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.museRowSurface()
                revisionSection
                AgentRuleFields(rule: $rule).disabled(proposalID != nil)
                if rule != skill.rule {
                    Section("Ændringer ved næste gemning") {
                        if skill.rule?.condition != rule?.condition {
                            diff("Betingelse", from: skill.rule?.condition.title, to: rule?.condition.title)
                        }
                        if skill.rule?.unclear != rule?.unclear {
                            diff("Ved tvivl", from: skill.rule?.unclear.title, to: rule?.unclear.title)
                        }
                        Button("Fortryd kladden") { rule = skill.rule; notice = nil }
                            .disabled(proposalID != nil)
                    }.museRowSurface()
                }
                if !skill.history.isEmpty {
                    Section("Tidligere regler") {
                        ForEach(Array(skill.history.enumerated()), id: \.offset) { _, snapshot in
                            DisclosureGroup("Version \(snapshot.version ?? 1)") {
                                Text(snapshot.rule?.instruction ?? "Ingen regel").font(.subheadline)
                                Button("Hent til kladden", systemImage: "arrow.uturn.backward") {
                                    rule = snapshot.rule
                                }.disabled(proposalID != nil)
                            }
                        }
                        Button("Slet tidligere regler", role: .destructive) { clearingHistory = true }
                            .disabled(rule != skill.rule || proposalID != nil)
                            .confirmationDialog("Slet alle tidligere regler? Den aktuelle metode og eksporterede kopier bevares.", isPresented: $clearingHistory) {
                                Button("Slet tidligere regler", role: .destructive) { apply(.clearHistory) }
                            }
                    }.museRowSurface()
                }
                Text("Op til 8 versioner. Gendan, tjek og gem. Ændringer slår automatisk kontrol fra og bevarer adgangen.")
                    .font(.footnote).foregroundStyle(.secondary).museRowSurface()
                if let notice { Text(notice).museRowSurface() }
            }
            .musePageSurface()
            .navigationTitle(skill.name).navigationBarTitleDisplayMode(.inline)
            .task(id: proposalID) {
                if let id = proposalID { await propose(id) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gem") { apply(.setRule(rule)) }.disabled(rule == skill.rule || proposalID != nil)
                }
            }
        }
    }

    private var revisionSection: some View {
        Section("Foreslå ændring på iPhone") {
            TextField("Fx spørg ved tvivl om fragt", text: $lesson, axis: .vertical)
                .lineLimit(1...4).disabled(proposalID != nil)
            if proposalID != nil {
                ProgressView("Forbereder forslag på iPhone")
                Button("Stop forslag") { proposalID = nil }
            } else {
                Button {
                    notice = nil
                    proposalID = UUID()
                } label: {
                    MuseChoice(title: "Foreslå en regel på iPhone", icon: "pencil.line", height: 75)
                }.buttonStyle(MusePress())
                .disabled(lesson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || lesson.unicodeScalars.count > 500)
            }
            Text("Kun din beskrivelse og reglens to valg bruges. Gennemgå forslaget, før du gemmer.").font(.caption)
            if lesson.unicodeScalars.count > 500 { Text("Brug højst 500 tegn.").font(.caption) }
        }.museRowSurface()
    }

    private func diff(_ label: String, from: String?, to: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline.weight(.semibold))
            Text("Før · " + (from ?? "Ingen")).foregroundStyle(.secondary)
            Text("Nu · " + (to ?? "Ingen"))
        }.font(.footnote)
    }

    private func propose(_ id: UUID) async {
        typealias Revision = AgentSkillLibrary.RuleRevision
        defer { if proposalID == id { proposalID = nil } }
        guard let owner = skill.workflowOwner, skill.requiresExplicitUse == true else { return }
        let model = PhoneModels.readyTextModel(for: owner)
        guard PhoneModels.isReady(model) else { notice = "Hent en lokal chatmodel eller ret reglen selv."; return }
        do {
            let raw = try await PhoneAgentCoordinator.infer(model: model, cloud: nil,
                prompt: Revision.prompt(current: rule, lesson: lesson), instructions: Revision.instructions)
            try Task.checkCancellation()
            guard proposalID == id else { return }
            let proposed = try Revision.decode(raw)
            notice = proposed == rule ? "Forslaget er identisk med den valgte regel." : "Forslaget står i kladden. Intet er gemt."
            rule = proposed
        } catch {
            if !Task.isCancelled, proposalID == id { notice = "Intet brugbart forslag. Reglen er bevaret. Du kan rette den selv." }
        }
    }

    private func apply(_ action: AgentSkillLibrary.Store.Change) {
        do { try change(action); dismiss() }
        catch { notice = error.localizedDescription }
    }
}

/// A built-in method pre-fills a draft. It never submits, downloads, installs
/// or grants access. The same definition constrains the executor on resume.
@MainActor struct AgentRecipePicker: View {
    let owner: UUID
    let choose: (String) -> Void
    @Environment(\.fadedPalette) private var palette
    @State private var selected: AgentSkillLibrary.Recipe?
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var quietMotion = false
    private func pictureIcon(_ method: AgentSkillLibrary.Recipe) -> String {
        switch method {
        case .publicPage: "safari"
        case .filePage: "doc.richtext"
        case .invoice: "pencil.line"
        case .conflicts: "envelope.fill"
        case .day: "sun.max"
        }
    }
    @State private var saved: [AgentSkillLibrary.Skill] = []
    @State private var unavailable = false
    private var available: Set<String> { PhoneAgentToolAccess.skillCapabilities(owner: owner) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                Text("Vælg en metode. Du retter og sender selv kladden.")
                    .foregroundStyle(palette.secondary)
                if unavailable { Text("Kunne ikke åbne dine gemte metoder.").foregroundStyle(palette.secondary) }
                if !saved.isEmpty {
                    Text("Dine metoder").font(.headline)
                    ForEach(saved) { skill in
                        FadedCard {
                            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                                Text("\(skill.name) · v\(skill.revision)").font(.headline)
                                Text(skill.description).font(.subheadline)
                                if let rule = skill.rule { Text(rule.instruction).font(.footnote).foregroundStyle(palette.secondary) }
                                let missing = Set(skill.requestedTools).subtracting(available).sorted()
                                if missing.isEmpty {
                                    Button {
                                        choose(skill.invocation)
                                    } label: {
                                        MuseControlLabel(title: "Føj til kladden", icon: "pencil.line")
                                    }.buttonStyle(MusePress())
                                } else {
                                    Text("Mangler adgang til " + missing.map(AgentSkillLibrary.Recipe.capabilityTitle).joined(separator: " og "))
                                        .font(.footnote)
                                }
                            }
                        }
                    }
                    Text("Flere metoder").font(.headline)
                }
                ForEach(AgentSkillLibrary.Recipe.allCases) { method in
                    FadedCard {
                        VStack(alignment: .leading, spacing: FadedSpacing.s) {
                            Button {
                                withAnimation(reducedMotion || quietMotion ? nil : .easeInOut(duration: 0.19)) {
                                    selected = selected == method ? nil : method
                                }
                            } label: {
                                HStack(spacing: FadedSpacing.m) {
                                    if let image = MusePlace.buttonImage(pictureIcon(method), palette: palette) {
                                        MuseThumbnail(image: image, height: 66, radius: 13).frame(width: 78)
                                    } else {
                                        Image(systemName: method.icon).foregroundStyle(palette.cyan)
                                            .frame(width: 28).accessibilityHidden(true)
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(method.rawValue).font(.headline)
                                        Text(method.accessLabels.joined(separator: " · ")).font(.caption).foregroundStyle(palette.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: selected == method ? "chevron.up" : "chevron.down")
                                        .font(.caption.weight(.semibold))
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(MusePress())
                            .accessibilityValue(selected == method ? "Åben" : "Lukket")
                            if selected == method {
                                Text(method.request)
                                Text(method.hint).font(.subheadline).foregroundStyle(palette.secondary)
                                Label(method.writesPage ? "Du godkender indholdet før lagring i Pages." : "Kun læsning og beregning. Svaret bliver i opgaven.",
                                      systemImage: method.writesPage ? "hand.raised" : "lock")
                                    .font(.footnote.weight(.medium))
                                if let issue = method.issue(available: available, hasMaterial: false) {
                                    Label(issue, systemImage: "info.circle").font(.footnote)
                                } else {
                                    FadedPrimaryButton("Føj til kladden", icon: "square.and.pencil") {
                                        choose(method.introduction)
                                    }
                                }
                            }
                        }
                    }
                }
                Text("Kræver en klar lokal model. iOS kan bede om adgang. Alle metoder starter en ny opgave hos den valgte AI.")
                    .font(.footnote).foregroundStyle(palette.secondary)
            }
            .padding(FadedSpacing.edge)
        }
        .background { FadedBackground() }
        .navigationTitle("iPhone-metoder").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            do {
                saved = try AgentSkillLibrary.Store().load().filter {
                    $0.requiresExplicitUse == true && $0.workflowOwner == owner && $0.enabledFor.contains(owner)
                }
                unavailable = false
            } catch { unavailable = true; saved = [] }
        }
    }
}

@MainActor struct AgentWorkflowReview: View {
    let steps: [AgentSkillLibrary.WorkflowStep]
    let owner: UUID
    let save: (String, [AgentSkillLibrary.WorkflowStep], AgentSkillLibrary.WorkflowRule?) throws -> Void
    @State private var rule: AgentSkillLibrary.WorkflowRule?
    @State private var name = ""
    @State private var selected: Set<AgentSkillLibrary.WorkflowStep>
    @State private var notice: String?
    @State private var lesson = ""
    @State private var suggestionID: UUID?
    @Environment(\.dismiss) private var dismiss

    private let recovery: AgentSkillLibrary.WorkflowStep?

    init(steps: [AgentSkillLibrary.WorkflowStep], owner: UUID, lesson: String? = nil,
         recovery: AgentSkillLibrary.WorkflowStep? = nil,
         save: @escaping (String, [AgentSkillLibrary.WorkflowStep], AgentSkillLibrary.WorkflowRule?) throws -> Void) {
        self.steps = steps
        self.owner = owner
        self.recovery = recovery
        self.save = save
        _lesson = State(initialValue: lesson ?? "")
        _selected = State(initialValue: Set(steps))
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Få et forslag på iPhone") {
                    TextField("Hvad skal kunne bruges igen?", text: $lesson, axis: .vertical)
                        .lineLimit(1...4).disabled(suggestionID != nil)
                    Button {
                        notice = nil
                        suggestionID = UUID()
                    } label: {
                        MuseChoice(title: "Foreslå metode", icon: "pencil.line", height: 74)
                    }.buttonStyle(MusePress())
                    .disabled(suggestionID != nil || lesson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if suggestionID != nil { ProgressView("Skriver metodeforslag…") }
                }.museRowSurface()
                TextField("Navn på arbejdsmetode", text: $name)
                    .disabled(suggestionID != nil).museRowSurface()
                Section("Vælg de trin, der kan bruges igen") {
                    ForEach(steps, id: \.self) { step in
                        Toggle(isOn: Binding(get: { selected.contains(step) }, set: { enabled in
                            if enabled { selected.insert(step) }
                            else { selected.remove(step) }
                        })) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(step.title)
                                Text(step.instruction).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .disabled(suggestionID != nil).museRowSurface()
                if rule == nil,
                   let proposed = AgentSkillLibrary.MethodSuggestion.proposedRule(for: recovery, selected: selected) {
                    Section("Lær af det tidligere opslag") {
                        Text("Opslaget lykkedes ved næste forsøg. Metoden kan tjekke kilden igen.")
                        Button("Tilføj kildekontrol", systemImage: "checkmark.shield") {
                            rule = proposed
                        }.disabled(suggestionID != nil)
                    }.museRowSurface()
                }
                AgentRuleFields(rule: $rule).disabled(suggestionID != nil)
                Text("Gemmer navn, trin og regel uden adgang eller godkendelser. Undgå personoplysninger i navnet. Vælg metoden i næste opgave.")
                    .font(.footnote).foregroundStyle(.secondary).museRowSurface()
                if let notice { Text(notice).foregroundStyle(.secondary).museRowSurface() }
            }
            .musePageSurface()
            .navigationTitle("Gør sådan fremover").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gem") {
                        do { try save(name, steps.filter { selected.contains($0) }, rule); dismiss() }
                        catch { notice = error.localizedDescription }
                    }
                    .disabled(suggestionID != nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selected.isEmpty)
                }
            }
            .task(id: suggestionID) { if let suggestionID { await suggest(suggestionID) } }
        }
    }

    private func suggest(_ id: UUID) async {
        defer { if suggestionID == id { suggestionID = nil } }
        do {
            let model = PhoneModels.readyTextModel(for: owner)
            guard !model.isEmpty else {
                notice = "Vælg en lokal tekstmodel først."
                return
            }
            let input = try AgentSkillLibrary.DraftMethod.prompt(lesson: lesson, verified: steps)
            let raw = try await PhoneAgentCoordinator.infer(model: model, cloud: nil, prompt: input,
                                                            instructions: AgentSkillLibrary.DraftMethod.rules)
            try Task.checkCancellation()
            let suggestion = try AgentSkillLibrary.DraftMethod.decode(raw, verified: steps)
            name = suggestion.name
            selected = Set(suggestion.steps)
            rule = suggestion.rule
            notice = "Gennemgå forslaget. Metoden gemmes først, når du trykker Gem."
        } catch is CancellationError {
            return
        } catch {
            notice = error.localizedDescription
        }
    }
}
