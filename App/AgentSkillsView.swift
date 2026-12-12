import SwiftUI
import UniformTypeIdentifiers

/// One optional draft edit in either local chat. No suggestion reads message
/// history or starts a model, and dismissing it does not edit the saved rule.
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
                        if let updated = store.applying(hint, owner: owner, draft: draft,
                                                       available: available, limit: limit) {
                            draft = updated
                        }
                        self.hint = nil
                    } label: {
                        HStack {
                            Image(systemName: "list.bullet.rectangle")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Føj til kladden · " + hint.method.name).font(.subheadline.bold()).lineLimit(1)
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
        .task(id: draft) {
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
        }
    }
}

@MainActor struct AgentSkillsView: View {
    let bot: VillageBot
    var onResult: (String) -> Void = { _ in }
    var onDraft: (String) -> Void = { _ in }
    @State private var skills: [AgentSkillLibrary.Skill] = []
    @State private var importing = false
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
                    Button("Find en kontakt", systemImage: "person.crop.circle") { showContacts = true }.frame(minHeight: 44)
                    Text("Kalender, Påmindelser og alarmer bruges fra chatten. Browser, kamera og filer ligger også i agentens værktøjsmenu. En Skill tilføjer en arbejdsmetode til de værktøjer, appen allerede har.").font(.footnote).foregroundStyle(.secondary)
                }
                if bot.id != VillageBot.lumiID {
                    Section {
                        NavigationLink {
                            AgentRecipePicker(owner: bot.id) { text in
                                onDraft(text)
                                dismiss()
                            }
                        } label: {
                            Label("Vælg iPhone-metode", systemImage: "list.bullet.rectangle")
                        }
                    } footer: {
                        Text("Prøv en arbejdsmetode i kladden. Du kan se, hvilke kilder den læser, og hvad du skal godkende.")
                    }
                }
                if !context.isEmpty {
                    Section("Valgt til næste opgave") {
                        ForEach(Array(context.enumerated()), id: \.offset) { _, item in VStack(alignment: .leading) { Text(item.title); Text(item.source).font(.caption).foregroundStyle(.secondary) } }
                        Button("Ryd opfølgningskontekst", systemImage: "trash", role: .destructive) { do { try AgentPhoneContext.Store().clear(bot.id); load() } catch { notice = error.localizedDescription } }
                    }
                }
                Section("Færdigheder til \(bot.name)") {
                    if visibleSkills.isEmpty { Text("Importér en SKILL.md-fil. Du kan gennemgå teksten og slå den til for denne agent.") }
                    ForEach(visibleSkills) { skill in skillRow(skill) }
                }
                Section("Prøv en besked") {
                    TextField("Fx Lav et svarudkast", text: $previewQuestion)
                    if !previewQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let matches = store.selected(bot: bot.id, question: previewQuestion, available: available)
                        Text(matches.isEmpty ? "Ingen aktive færdigheder matcher." : matches.map(\.name).joined(separator: " · "))
                    }
                    Text("Lokale opgaver kan bruge op til to relevante færdigheder. Prøven vælger kun arbejdsmetoder.").font(.footnote).foregroundStyle(.secondary)
                }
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
                }
                Section {
                    Button("Importér SKILL.md", systemImage: "square.and.arrow.down") { importing = true }.frame(minHeight: 44)
                    PasteButton(payloadType: String.self) { values in if let text = values.first { importSkill(Data(text.utf8)) } }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                }
            }.scrollContentBackground(.hidden).background { FadedBackground() }.navigationTitle("Færdigheder og telefonværktøjer").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Luk") { dismiss() } }.onAppear(perform: load)
                .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .text]) { result in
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
                         : "Metoden og dens tidligere regel fjernes fra \(bot.name). Opgaver, filer og resultater bevares.")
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
                Button("Redigér regel · v\(skill.revision)", systemImage: "slider.horizontal.3") {
                    editing = skill
                }.frame(minHeight: 44)
                Button("Føj til kladden", systemImage: "square.and.pencil") {
                    onDraft(skill.invocation)
                    dismiss()
                }
                .disabled(!skill.enabledFor.contains(bot.id) || !missing.isEmpty || !skill.unsupported.isEmpty)
                .frame(minHeight: 44)
            }
            Button(skill.requiresExplicitUse == true ? "Slet arbejdsmetoden" : "Slet for alle agenter",
                   systemImage: "trash", role: .destructive) { deleting = skill }.frame(minHeight: 44)
        }.buttonStyle(.borderless).padding(.vertical, 4)
    }

    private func load() { do { skills = try store.load(); context = try AgentPhoneContext.Store().load(bot.id) } catch { notice = error.localizedDescription } }
    private func apply(_ change: AgentSkillLibrary.Store.Change, to skill: AgentSkillLibrary.Skill) {
        do { try store.change(skill, owner: bot.id, change); notice = nil }
        catch { notice = error.localizedDescription }
        load()
    }
    private func importSkill(_ data: Data) { do { let skill = try store.importFile(data); load(); notice = "\(skill.name) er importeret. Gennemgå den og slå den til for \(bot.name)." } catch { notice = error.localizedDescription } }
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
        }
    }
}

@MainActor private struct AgentRuleEditor: View {
    let skill: AgentSkillLibrary.Skill
    let change: (AgentSkillLibrary.Store.Change) throws -> Void
    @State private var rule: AgentSkillLibrary.WorkflowRule?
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
                }
                AgentRuleFields(rule: $rule)
                if let previous = skill.previousRule {
                    Section("Tidligere regel") {
                        Text(previous.rule?.instruction ?? "Ingen regel").font(.subheadline)
                        Button("Gendan den tidligere regel", systemImage: "arrow.uturn.backward") {
                            apply(.undoRule)
                        }.disabled(rule != skill.rule)
                    }
                }
                Text("Reglen bruges kun, når du vælger metoden. Adgang og værktøjer er uændrede. Kun den seneste ændring kan fortrydes.")
                    .font(.footnote).foregroundStyle(.secondary)
                if let notice { Text(notice) }
            }
            .scrollContentBackground(.hidden).background { FadedBackground() }
            .navigationTitle(skill.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gem") { apply(.setRule(rule)) }.disabled(rule == skill.rule)
                }
            }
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
    @State private var saved: [AgentSkillLibrary.Skill] = []
    @State private var unavailable = false
    private var available: Set<String> { PhoneAgentToolAccess.skillCapabilities(owner: owner) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                Text("Vælg en metode, og tilføj din opgave i kladden. Du sender selv beskeden.")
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
                                    FadedPrimaryButton("Føj til kladden", icon: "square.and.pencil") {
                                        choose(skill.invocation)
                                    }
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
                                selected = selected == method ? nil : method
                            } label: {
                                HStack(spacing: FadedSpacing.m) {
                                    Image(systemName: method.icon).foregroundStyle(palette.cyan)
                                        .frame(width: 28).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(method.rawValue).font(.headline)
                                        Text(method.accessLabels.joined(separator: " · ")).font(.caption).foregroundStyle(palette.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: selected == method ? "chevron.up" : "chevron.down")
                                        .font(.caption.weight(.semibold))
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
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
    let save: (String, [AgentSkillLibrary.WorkflowStep], AgentSkillLibrary.WorkflowRule?) throws -> Void
    @State private var rule: AgentSkillLibrary.WorkflowRule?
    @State private var name = ""
    @State private var selected: Set<AgentSkillLibrary.WorkflowStep>
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss

    init(steps: [AgentSkillLibrary.WorkflowStep], save: @escaping (String, [AgentSkillLibrary.WorkflowStep], AgentSkillLibrary.WorkflowRule?) throws -> Void) {
        self.steps = steps
        self.save = save
        _selected = State(initialValue: Set(steps))
    }

    var body: some View {
        NavigationStack {
            List {
                TextField("Navn på arbejdsmetode", text: $name)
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
                AgentRuleFields(rule: $rule)
                Text("Kun dit navn på metoden, de valgte trin og din eventuelle regel gemmes. Undgå personoplysninger i navnet. Du vælger selv metoden i en ny opgave. Ingen adgang eller godkendelser følger med.")
                    .font(.footnote).foregroundStyle(.secondary)
                if let notice { Text(notice).foregroundStyle(.secondary) }
            }
            .scrollContentBackground(.hidden).background { FadedBackground() }
            .navigationTitle("Gør sådan fremover").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gem") {
                        do { try save(name, steps.filter { selected.contains($0) }, rule); dismiss() }
                        catch { notice = error.localizedDescription }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selected.isEmpty)
                }
            }
        }
    }
}
