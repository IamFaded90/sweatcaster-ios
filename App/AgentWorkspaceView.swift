import CastBrowserFeature
import SwiftUI
import UniformTypeIdentifiers

@MainActor struct AgentWorkspaceView: View {
    let bot: VillageBot
    let api: LiveAPI?
    let model: String
    var initialKind: AgentWorkspace.Kind?
    var initialPrompt = ""
    var useFile: ((AgentDocument) -> Void)?
    var resumeTask: ((UUID) -> Void)?
    @StateObject private var runner: AgentWorkspaceRunner
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var promptFocused: Bool
    @State private var page = Page.work
    @State private var selectedModel: String
    @State private var availableModels: [PhoneModels.TextOption] = []
    @State private var showingModels = false
    @State private var addingShortcut = false
    @State private var showingAllJobs = false
    @State private var showingComputer = false
    @State private var prompt = ""
    @State private var kind = AgentWorkspace.Kind.document
    @State private var inputFileID: UUID?
    @State private var secondFileID: UUID?
    @State private var recipe: AgentWorkspace.Recipe?
    @State private var importing = false
    @State private var documentImport: Task<Void, Never>?
    @State private var removingFile: AgentWorkspace.File?
    @State private var removingCode: AgentWorkspace.Job?
    @State private var stoppingComputer: AgentWorkspace.Job?
    @State private var shortcutName = ""
    @State private var shortcutPurpose = ""
    @State private var shortcutInput = ""
    @State private var pendingShortcut: AgentWorkspace.Shortcut?
    @State private var started = false

    private struct PollKey: Equatable {
        let phase: ScenePhase
        let target: String?
    }

    private enum Page: String, CaseIterable {
        case work = "Opgaver", files = "Filer", tools = "Værktøjer"
    }

    init(bot: VillageBot, api: LiveAPI?, model: String, initialKind: AgentWorkspace.Kind? = nil,
         initialPrompt: String = "", resumeTask: ((UUID) -> Void)? = nil, useFile: ((AgentDocument) -> Void)? = nil, startsWithFiles: Bool = false) {
        self.bot = bot; self.api = api; self.model = model
        self.initialKind = initialKind; self.initialPrompt = initialPrompt; self.useFile = useFile; self.resumeTask = resumeTask
        _runner = StateObject(wrappedValue: AgentWorkspaceRunner.shared(for: bot.id))
        _selectedModel = State(initialValue: model.isEmpty ? PhoneModels.readyTextModel(for: bot.id) : PhoneModels.selectionID(for: model))
        _page = State(initialValue: startsWithFiles ? .files : .work)
    }

    var body: some View {
        NavigationStack {
            presentedWorkspace
                .task { prepareInitialRequest() }
                .confirmationDialog("Slet filen og dens tidligere versioner fra denne AI? Originaler, opgaver og andre kopier bevares.", isPresented: Binding(get: { removingFile != nil }, set: { if !$0 { removingFile = nil } }), titleVisibility: .visible, presenting: removingFile) { file in
                    Button("Slet " + file.name, role: .destructive) { deleteFile(file) }
                }
                .task(id: PollKey(phase: phase, target: api?.queueTargetID)) {
                    guard phase == .active else { return }
                    await runner.poll(bot: bot, api: api, model: selectedModel)
                }
                .onReceive(NotificationCenter.default.publisher(for: AgentShortcutBridge.changed)) { _ in runner.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: AgentWorkspaceRunner.changed)) { event in
                    if event.object as? UUID == bot.id { runner.refresh() }
                }
                .onAppear { runner.refresh(); refreshModels() }
                .onChange(of: selectedModel) { _, value in
                    if PhoneModels.isReady(value) { UserDefaults.standard.set(value, forKey: PhoneModels.agentModelKey(bot.id)) }
                }
                .onChange(of: page) { _, _ in promptFocused = false }
                .onDisappear { documentImport?.cancel() }
        }
    }

    private var workspaceContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                introduction
                pagePicker
                if let notice = runner.notice {
                    FadedCard(size: .compact) {
                        Label(notice, systemImage: "info.circle").font(.subheadline)
                            .foregroundStyle(palette.text).accessibilityAddTraits(.updatesFrequently)
                    }
                }
                if documentImport != nil {
                    HStack {
                        ProgressView("Læser dokumentet på iPhone…")
                        Spacer()
                        Button("Stop") { documentImport?.cancel() }.frame(minHeight: 44)
                    }
                }
                switch page {
                case .work:
                    PinnedPhoneResult(owner: bot.id)
                    if runner.snapshot.assistantRuns?.isEmpty == false { assistantRuns }
                    if !runner.snapshot.jobs.isEmpty { jobs }
                    if prompt.isEmpty && runner.snapshot.jobs.isEmpty { suggestions }
                    composer
                case .files: files
                case .tools: tools
                }
            }
            .padding(20).frame(maxWidth: 680).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .tint(palette.lime)
        .navigationTitle("Arbejdsrum")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
    }

    private var presentedWorkspace: some View {
        workspaceContent
            .sheet(isPresented: $showingModels, onDismiss: refreshModels) {
                PhoneModelsView(allowsImageDownloads: false) { id in
                    selectedModel = id
                    showingModels = false
                }
            }
            .sheet(isPresented: $showingComputer) { computerSheet }
            .confirmationDialog("Slet opgaven med dens kode og gemte input?",
                isPresented: Binding(get: { removingCode != nil }, set: { if !$0 { removingCode = nil } }),
                titleVisibility: .visible, presenting: removingCode) { job in
                    Button("Slet opgave", role: .destructive) {
                        runner.change { try runner.storage.removeSavedCode(job) }
                    }
                } message: { job in Text(job.prompt + "\nFilerne i arbejdsrummet bevares.") }
            .confirmationDialog("Stop opgaven på PC’en?",
                isPresented: Binding(get: { stoppingComputer != nil }, set: { if !$0 { stoppingComputer = nil } }),
                titleVisibility: .visible, presenting: stoppingComputer) { job in
                    Button("Stop på PC", role: .destructive) { runner.stopComputer(job, api: api) }
                } message: { job in Text(job.prompt + "\nPC’en skal bekræfte stoppet. Et allerede færdigt resultat hentes i stedet.") }
            .fileImporter(isPresented: $importing, allowedContentTypes: AgentDocumentIndex.localTypes) { result in
                importDocument(result)
            }
            .confirmationDialog("Kør genvejen?", isPresented: Binding(get: { pendingShortcut != nil }, set: { if !$0 { pendingShortcut = nil } }), titleVisibility: .visible) {
                if let shortcut = pendingShortcut {
                    Button("Kør \(shortcut.name)") { launch(shortcut) }
                    Button("Annuller", role: .cancel) { pendingShortcut = nil }
                }
            } message: {
                Text("Apples Genveje åbner og udfører den valgte genvej. Input: \(shortcutInput.isEmpty ? "Intet" : shortcutInput)")
            }
    }

    private var computerSheet: some View {
        NavigationStack {
            AgentComputerScreenView(bot: bot, screen: runner.screen, files: runner.snapshot.files,
                onStop: stopComputerAction, useFile: fileAction)
                .toolbar { Button("Tilbage til opgaver") { showingComputer = false } }
        }.presentationDetents([.large]).presentationDragIndicator(.visible)
    }

    private var stopComputerAction: (() -> Void)? {
        guard runner.active != nil else { return nil }
        return { runner.pause() }
    }

    private var draftSelection: AgentWorkspace.DraftSelection {
        .init(owner: bot.id, kind: kind, recipe: recipe, first: inputFileID, second: secondFileID)
    }

    private func importDocument(_ result: Result<URL, Error>) {
        guard documentImport == nil else { return }
        do {
            let url = try result.get()
            let forWork = page == .work
            let selection = draftSelection
            documentImport = Task {
                defer { documentImport = nil }
                let reader = Task.detached(priority: .userInitiated) { try AgentDocumentIndex.ingest(url) }
                do {
                    let document = try await withTaskCancellationHandler { try await reader.value } onCancel: { reader.cancel() }
                    try Task.checkCancellation()
                    guard selection.owner == bot.id else { return }
                    runner.change {
                        let imported = AgentWorkspaceRunner.importedFile(document)
                        let file = try runner.storage.addFile(name: imported.name, text: imported.text,
                            id: imported.id, deadlines: imported.deadlines)
                        if forWork, page == .work {
                            switch selection.attachment(ifUnchanged: draftSelection) {
                            case .first: inputFileID = file.id
                            case .second: secondFileID = file.id
                            case nil: break
                            }
                        }
                    }
                } catch {
                    if !Task.isCancelled { runner.notice = error.localizedDescription }
                }
            }
        } catch let error as CocoaError where error.code == .userCancelled { }
        catch { runner.notice = error.localizedDescription }
    }

    private func prepareInitialRequest() {
        guard !started else { return }
        started = true
        prompt = initialPrompt
        if let initialKind, initialKind != .shortcut {
            kind = initialKind
            if !prompt.isEmpty { start() }
        }
        if initialKind == .shortcut {
            page = .tools
            let pieces = initialPrompt.components(separatedBy: " | ")
            shortcutInput = pieces.dropFirst().joined(separator: " | ")
            pendingShortcut = runner.snapshot.shortcuts.first { $0.name.localizedCaseInsensitiveCompare(pieces[0]) == .orderedSame }
            if pendingShortcut == nil { runner.notice = "Tilføj genvejen nedenfor med præcis samme navn som i Apples Genveje." }
            prompt = ""
        }
    }

    private var pagePicker: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ForEach(Page.allCases, id: \.self) { item in
                Button { page = item } label: {
                    LumiStudioTile(title: item.rawValue, symbol: item == .work ? "checklist" : item == .files ? "folder" : "hammer",
                                   picture: pageArt(item), height: 98, selected: page == item)
                }.buttonStyle(MusePress())
            }
        }
    }

    private func pageArt(_ item: Page) -> Image? {
        switch item {
        case .work: MuseTool.office.artwork
        case .files: MuseTool.feather.artwork
        case .tools: palette.isDark ? MusePlace.code.darkArtwork : MusePlace.code.artwork
        }
    }

    private func workArt(_ icon: String) -> Image? {
        if icon == "lightbulb" { return MuseTool.dawn.artwork }
        if icon == "doc.text.magnifyingglass" { return MuseTool.sketch.artwork }
        if icon == "terminal" { return palette.isDark ? MusePlace.pc.darkArtwork : MusePlace.pc.artwork }
        let place = MusePlace.illustration(for: icon) ?? .models
        return palette.isDark ? place.darkArtwork : place.artwork
    }

    private var introduction: some View {
        HStack(alignment: .top, spacing: 16) {
            VillageBotAvatar(bot: bot, size: 64, radius: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(bot.name)s arbejdsrum").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Label("Egne filer på din iPhone", systemImage: "iphone").font(.caption.weight(.medium))
                    .foregroundStyle(palette.isDark ? palette.lime : palette.text)
            }
        }.padding(.vertical, 8)
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 12) {
            FadedSectionLabel("Prøv en idé")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 145), spacing: 12)], spacing: 12) {
                suggestion("Planlæg en filmaften", detail: "En hyggelig plan", icon: "popcorn", kind: .document,
                           prompt: "Lav en kort plan til en hyggelig filmaften derhjemme, med snacks og et godt setup.")
                suggestion("Gør en idé konkret", detail: "Trin for trin", icon: "lightbulb", kind: .document,
                           prompt: "Hjælp mig med at gøre denne idé til en enkel plan: ")
                suggestion("Find noget på nettet", detail: "Med kilder · internet", icon: "globe", kind: .research,
                           prompt: "Find tre gratis værktøjer til at redigere gamingklip, og gem kilderne.")
                suggestion("Få overblik over en fil", detail: "Vælg et dokument", icon: "doc.text.magnifyingglass", kind: .document,
                           prompt: "Opsummér den vedhæftede fil kort, og fremhæv det vigtigste.", importFile: true)
            }
        }
    }

    private func suggestion(_ title: String, detail: String, icon: String, kind: AgentWorkspace.Kind,
                            prompt: String, importFile: Bool = false) -> some View {
        Button {
            self.kind = kind; self.prompt = prompt
            if importFile { importing = true }
        } label: {
            LumiStudioTile(title: title, symbol: icon, picture: workArt(icon), subtitle: detail, height: 136)
        }.buttonStyle(MusePress()).accessibilityHint("Indsætter et forslag. Du kan rette det, før opgaven starter.")
    }

    private var composer: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 16) {
                FadedSectionLabel("Hvad skal \(bot.name) lave?")
                Picker("Opgavetype", selection: $kind) {
                    Text("Skriv og planlæg · iPhone").tag(AgentWorkspace.Kind.document)
                    Text("Undersøg på nettet").tag(AgentWorkspace.Kind.research)
                    Text("Arbejd på min PC").tag(AgentWorkspace.Kind.computer)
                }.pickerStyle(.menu).frame(minHeight: 44)
                if kind == .document {
                    Picker("Værktøj på iPhone", selection: $recipe) {
                        Text("Skriv og opsummér").tag(AgentWorkspace.Recipe?.none)
                        Text("Sammenlign to filer").tag(Optional(AgentWorkspace.Recipe.compare))
                        Text("Find frister og klargør påmindelser").tag(Optional(AgentWorkspace.Recipe.deadlines))
                    }.pickerStyle(.menu).frame(minHeight: 44)
                    if recipe == .compare { FadedDetailText("Vælg to filer. Agenten gemmer en sammenligning med tydelige A/B-kilder lokalt.") }
                    if recipe == .deadlines { FadedDetailText("Finder trykte datoer med årstal. Du vælger og godkender hvert forslag i Afventer dig. Virker uden model.") }
                }
                TextField("Beskriv det med dine egne ord…", text: $prompt, axis: .vertical)
                    .lineLimit(3...8).textFieldStyle(.fadedTask).focused($promptFocused)
                    .accessibilityLabel("Opgave til \(bot.name)")
                if kind != .research { inputPicker }
                if kind == .document && recipe != .deadlines { modelPicker }
                if kind == .research { FadedDetailText("Søger via internettet og gemmer et overblik med kilder her. Kræver internet.") }
                if kind == .computer {
                    FadedDetailText(api == nil ? "Opgaven gemmes på iPhone. Vælg Send til tilsluttet PC i opgaven, når din PC er forbundet." : "Din PC udfører opgaven. Du følger status og resultat her.")
                }
                if prompt.count > 1_200 { Text("Forkort opgaven til 1.200 tegn. Den fylder \(prompt.count) tegn.").font(.caption).foregroundStyle(palette.coralText) }
                if documentImport != nil {
                    Label("Vent på dokumentet, før du starter.", systemImage: "doc.badge.clock").font(.subheadline)
                } else if prompt.count > 1_200 {
                    Label("Forkort teksten med \(prompt.count - 1_200) tegn. Du kan også vedhæfte et dokument.", systemImage: "text.badge.minus").font(.subheadline)
                } else if runner.active != nil {
                    Label("En opgave er allerede i gang.", systemImage: "hourglass").font(.subheadline)
                }
                FadedPrimaryButton(kind == .computer && api == nil ? "Gem til min PC" : "Lad \(bot.name) gå i gang", icon: "arrow.up") { start() }
                    .disabled(!canStart)
            }
        }
    }

    private var canStart: Bool {
        guard AgentWorkspace.DraftSelection.acceptsStart(importing: documentImport != nil,
                active: runner.active != nil, count: prompt.count) else { return false }
        if kind == .document {
            if recipe == .deadlines { return inputFileID != nil }
            if recipe == .compare {
                return inputFileID != nil && secondFileID != nil && inputFileID != secondFileID && PhoneModels.isReady(selectedModel)
            }
            if !PhoneModels.isReady(selectedModel) { return false }
        }
        return !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var inputPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !runner.snapshot.files.isEmpty {
                Picker(recipe == .compare && kind == .document ? "Fil A" : "Vedhæftet fil", selection: $inputFileID) {
                    Text("Ingen fil").tag(Optional<UUID>.none)
                    ForEach(runner.snapshot.files) { Text($0.name).tag(Optional($0.id)) }
                }.pickerStyle(.menu).frame(minHeight: 44)
                if kind == .document && recipe == .compare {
                    Picker("Fil B", selection: $secondFileID) {
                        Text("Vælg en anden fil").tag(Optional<UUID>.none)
                        ForEach(runner.snapshot.files.filter { $0.id != inputFileID }) { Text($0.name).tag(Optional($0.id)) }
                    }.pickerStyle(.menu).frame(minHeight: 44)
                }
            }
            Button { importing = true } label: {
                MuseControlLabel(title: "Tilføj et dokument", icon: "doc.on.doc")
            }.buttonStyle(MusePress()).disabled(documentImport != nil)
            if kind == .computer && inputFileID != nil {
                FadedDetailText("Den valgte fils tekst sendes til din parrede PC sammen med opgaven.")
            }
        }
    }

    private var modelPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !availableModels.isEmpty {
                Picker("Telefonmodel", selection: $selectedModel) {
                    if !availableModels.contains(where: { $0.id == selectedModel }) {
                        Text(selectedModel.isEmpty ? "Vælg model" : PhoneModels.textModelName(selectedModel) + " · ikke klar").tag(selectedModel)
                    }
                    ForEach(availableModels) { Text($0.name).tag($0.id) }
                }.pickerStyle(.menu).frame(minHeight: 44).disabled(runner.active != nil)
            }
            FadedDetailText(PhoneModels.isReady(selectedModel) ? "Genbruger den fælles download. Dokumenter kan laves uden PC og internet." : "Vælg eller hent en telefonmodel for at skrive og planlægge offline.")
            if let minimum = GGUFPhoneModel.installed(id: selectedModel)?.memoryEstimateMiB,
               minimum > LocalCompute.headroom / 1_048_576 {
                Label("For lidt ledig RAM lige nu. Prøv en mindre model, når du starter.", systemImage: "memorychip")
                    .font(.caption).foregroundStyle(palette.coralText)
            }
            Button { showingModels = true } label: {
                MuseControlLabel(title: "Vælg eller hent modeller", icon: "cpu.fill")
            }.buttonStyle(MusePress()).disabled(runner.active != nil)
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 16) {
            FadedSectionHeader("Mine filer · \(runner.snapshot.files.count)", detail: "Dokumenter og resultater, som \(bot.name) kan arbejde videre med.")
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button { importing = true } label: {
                    LumiStudioTile(title: "Importér dokument", symbol: "square.and.arrow.down", picture: MuseTool.sketch.artwork)
                }.disabled(documentImport != nil)
                Button {
                    runner.change { _ = try runner.storage.addFile(name: "Ny note", text: "") }
                } label: {
                    LumiStudioTile(title: "Skriv en note", symbol: "square.and.pencil", picture: MuseTool.lofi.artwork)
                }
            }.buttonStyle(MusePress())
            if runner.snapshot.files.isEmpty {
                FadedCard { FadedDetailText("Giv \(bot.name) en fil, eller start en opgave. Resultatet gemmes her, så du kan åbne, rette og dele det.") }
            }
            ForEach(runner.snapshot.files.reversed()) { file in
                NavigationLink {
                    AgentWorkspaceFileView(file: file, storage: runner.storage, use: fileAction)
                } label: {
                    FadedCard(size: .compact) {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text").foregroundStyle(palette.isDark ? palette.lime : palette.text)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(file.name).font(.headline).foregroundStyle(palette.text).lineLimit(2)
                                Text(file.updated, style: .date).font(.caption).foregroundStyle(palette.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.secondary)
                        }
                    }
                }.buttonStyle(.plain)
                    .contextMenu { Button("Slet fil", role: .destructive) { removingFile = file } }
                    .accessibilityAction(named: Text("Slet fil")) { removingFile = file }
                Button("Slet " + file.name, systemImage: "trash", role: .destructive) { removingFile = file }
                    .font(.footnote).lineLimit(1).frame(minHeight: 44)
            }
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 16) {
            FadedSectionHeader("Giv \(bot.name) flere muligheder", detail: "Lav små værktøjer, arbejd med lokale filer, eller brug dine Apple-genveje.")
            FadedCard { modelPicker }
            DisclosureGroup("Telefonens kræfter og igangværende AI") { PhoneResourceStatusView(selectedModel: selectedModel) }
            NavigationLink {
                UnifiedTasksView(api: api, owner: bot.id)
            } label: {
                LumiStudioTile(title: "Alle opgaver og resultater", symbol: "checklist", picture: MuseTool.office.artwork)
            }.buttonStyle(MusePress())
            NavigationLink { AgentBrowserView(bot: bot, model: selectedModel) } label: {
                toolLabel("Agentens browser", detail: "Se siden live, tag over, og vend tilbage til samme opgave. Resultatet gemmes i arbejdsrummet.", icon: FadedActionSymbol.browser)
            }.buttonStyle(.plain)
            NavigationLink { AgentLocalCodeView(bot: bot, model: selectedModel, embeddedInNavigation: true, onResult: fileAction) } label: {
                toolLabel("Lav et lille værktøj", detail: "Beskriv fx en beregner. Se koden, prøv den, og gem den til næste gang.", icon: "curlybraces")
            }.buttonStyle(.plain)
            NavigationLink { AgentLocalCodeView(bot: bot, model: selectedModel, linux: true, embeddedInNavigation: true, onResult: fileAction) } label: {
                toolLabel("Lokal computer", detail: "Linux på din iPhone. Følg terminalen live, se koden, og åbn agentens filer. Kan bruges offline efter hentning.", icon: "terminal")
            }.buttonStyle(.plain)
            shortcuts
        }
    }

    private func toolLabel(_ title: String, detail: String, icon: String) -> some View {
        LumiStudioTile(title: title, symbol: icon, picture: workArt(icon), subtitle: detail, height: 132)
    }

    private func refreshModels() {
        availableModels = FadedModelRegistry.installedText
        // Keep an explicit choice, including an unavailable one; never switch a
        // running agent behind the user's back. An empty first visit can inherit.
        if selectedModel.isEmpty { selectedModel = PhoneModels.readyTextModel(for: bot.id) }
    }

    private func deleteFile(_ file: AgentWorkspace.File) {
        let id = file.id
        runner.change { try runner.storage.removeWorkspaceFile(file) }
        guard !runner.snapshot.files.contains(where: { $0.id == id }) else { return }
        if inputFileID == id { inputFileID = nil }
        if secondFileID == id { secondFileID = nil }
    }

    private var assistantRuns: some View {
        VStack(alignment: .leading, spacing: 12) {
            FadedSectionLabel("Lokale chatopgaver")
            ForEach(Array((runner.snapshot.assistantRuns ?? []).sorted { $0.updated > $1.updated }.prefix(6))) { task in
                FadedCard(size: .compact) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(task.request).font(.headline).lineLimit(3)
                        Text(assistantRunStatus(task)).font(.caption).foregroundStyle(palette.secondary)
                        if let fileID = task.fileID,
                           let file = runner.snapshot.files.first(where: { $0.id == fileID }) {
                            DisclosureGroup(file.name) {
                                Text(file.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else if task.phase != .completed, !AssistantToolRuntime.isWorkspaceRunActive(task.id),
                                  let resumeTask {
                            Button("Fortsæt i chat", systemImage: "arrow.clockwise") {
                                dismiss()
                                resumeTask(task.id)
                            }.frame(minHeight: 44)
                        }
                    }
                }
            }
        }
    }

    private func assistantRunStatus(_ task: AgentWorkspace.AssistantRun) -> String {
        if task.phase == .completed {
            return runner.snapshot.files.contains(where: { $0.id == task.fileID }) ? "Færdig · fil gemt" : "Færdig · filen er ikke længere i arbejdsrummet"
        }
        if AssistantToolRuntime.isWorkspaceRunActive(task.id) { return "Arbejder på iPhone" }
        switch task.step {
        case .foundFiles: return "Afbrudt · fandt lokale filer"
        case .readSources: return "Afbrudt · læste lokale kilder"
        case .started, .savedNote: return "Afbrudt · intet bekræftet resultat"
        }
    }

    private var jobs: some View {
        VStack(alignment: .leading, spacing: 12) {
            FadedSectionLabel("Dine opgaver")
            if runner.snapshot.jobs.isEmpty {
                FadedCard(size: .compact) { FadedDetailText("Når du starter, kan du følge arbejdet her. Færdige resultater ligger også under Filer.") }
            }
            ForEach(visibleJobs) { job in
                FadedCard(size: .compact) {
                    VStack(alignment: .leading, spacing: 12) {
                        if runner.screenJobID == job.id && job.kind != .computer {
                            Button { showingComputer = true } label: {
                                MuseChoice(title: "Se \(bot.name)s computer", icon: "desktopcomputer", height: 75)
                            }.buttonStyle(MusePress())
                        }
                        DisclosureGroup {
                            NavigationLink("Gennemgå kilder, status og resultat") {
                                AgentWorkReviewView(bot: bot, model: selectedModel, storage: runner.storage, jobID: job.id, resume: { id in runner.run(id, bot: bot, api: api, model: selectedModel) }, useFile: fileAction)
                            }
                            let disconnected = job.kind == .computer && job.submitted &&
                                [.checking, .waitingForPC].contains(job.state) &&
                                (api == nil || job.pcID != api?.queueTargetID)
                            if disconnected {
                                Text("Forbind den samme PC for at tjekke status. Opgaven kan stadig køre.")
                            } else {
                                Text(job.result.isEmpty ? "Opgaven er gemt." : job.result).textSelection(.enabled)
                            }
                            if runner.active != job.id, job.kind != .shortcut, job.kind != .localCode, job.kind != .browser, job.state != .completed, job.state != .cancelled {
                                Button(job.submitted ? "Kontrollér på PC" : job.kind == .computer ? "Send til tilsluttet PC" : "Fortsæt", systemImage: "arrow.clockwise") {
                                    runner.run(job.id, bot: bot, api: api, model: selectedModel)
                                }.disabled(runner.active != nil || disconnected || (job.kind == .computer && api == nil))
                                if job.kind == .computer, [.checking, .waitingForPC].contains(job.state) {
                                    Button(job.submitted ? "Stop på PC" : "Sæt opgaven på pause", systemImage: "stop.circle") {
                                        if job.submitted { stoppingComputer = job }
                                        else { runner.stopComputer(job, api: api) }
                                    }.disabled(runner.active != nil || disconnected)
                                }
                            }
                            if job.kind == .shortcut && job.state == .checking {
                                Text("Intet svar fra Genveje endnu. Kontrollér appen, før du starter genvejen igen.").font(.caption)
                            }
                            if job.kind == .browser, job.state != .completed, job.state != .cancelled {
                                NavigationLink("Åbn browseropgaven") { AgentBrowserView(bot: bot, model: selectedModel, initialJobID: job.id) }
                            }
                            if job.kind == .localCode, job.state != .running, let code = job.localCode {
                                NavigationLink(job.runsLinux == true ? "Åbn Linux med gemt input" : "Åbn det lokale værktøj") {
                                    AgentLocalCodeView(bot: bot, model: selectedModel, initialRecipe: .init(name: String(job.prompt.dropFirst("Lokal kode: ".count)), code: code), initialInput: job.localInput, initialJob: job.id, linux: job.runsLinux == true, initialFiles: job.localFiles ?? [], embeddedInNavigation: true, onResult: fileAction)
                                }
                                Button("Slet opgave og input", systemImage: "trash", role: .destructive) {
                                    removingCode = job
                                }.frame(minHeight: 44)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(job.prompt).font(.headline).lineLimit(2)
                                Label(job.state.title, systemImage: job.state == .completed ? "checkmark.circle" : "clock")
                                    .font(.caption).foregroundStyle(palette.secondary)
                            }.padding(.vertical, 4)
                        }
                        if let fileID = job.fileID, job.state == .completed,
                           let file = runner.snapshot.files.first(where: { $0.id == fileID }) {
                            NavigationLink {
                                AgentWorkspaceFileView(file: file, storage: runner.storage, use: fileAction)
                            } label: { Label("Åbn " + file.name, systemImage: "doc.text").frame(minHeight: 44) }
                        }
                        if runner.localJobID == job.id {
                            Button("Stop og gem input", systemImage: "stop.circle") {
                                runner.stopLocalJob(job.id)
                            }.frame(minHeight: 44)
                        }
                        if runner.active == job.id {
                            HStack {
                                ProgressView().accessibilityLabel("Arbejder på opgaven")
                                Text("\(bot.name) arbejder…").font(.subheadline)
                                Spacer()
                                if job.kind != .computer {
                                    Button("Pause", systemImage: "pause") { runner.pause() }.frame(minHeight: 44)
                                }
                            }.accessibilityAddTraits(.updatesFrequently)
                        }
                    }
                }
                .contextMenu { if runner.active != job.id && job.state != .checking && job.state != .running {
                    if job.kind == .localCode {
                        Button("Slet", role: .destructive) { removingCode = job }
                    } else {
                        Button("Slet", role: .destructive) { runner.change { try runner.storage.edit { $0.jobs.removeAll { $0.id == job.id } } } }
                    }
                } }
            }
            if runner.snapshot.jobs.count > 3 {
                Button(showingAllJobs ? "Vis færre opgaver" : "Vis alle \(runner.snapshot.jobs.count) opgaver") {
                    showingAllJobs.toggle()
                }.frame(minHeight: 44)
            }
        }
    }

    private var visibleJobs: [AgentWorkspace.Job] {
        // A resumed older job must stay visible while it is running.
        let all = runner.snapshot.jobs.filter { $0.id == runner.active }
            + runner.snapshot.jobs.reversed().filter { $0.id != runner.active }
        return showingAllJobs ? all : Array(all.prefix(3))
    }

    private var shortcuts: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 14) {
                FadedSectionLabel("Mine Apple-genveje")
                Text("Tilføj genveje, du allerede har i Apples Genveje. De kan bruge de apps og tilladelser, du har sat op dér.").font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("Tilføj en Apple-genvej", isExpanded: $addingShortcut) {
                    TextField("Genvejens præcise navn", text: $shortcutName).textFieldStyle(.fadedTask)
                    TextField("Hvad gør den?", text: $shortcutPurpose).textFieldStyle(.fadedTask)
                    Button("Tilføj genvej", systemImage: "plus") {
                        runner.change {
                            let name = shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
                            try runner.storage.edit {
                                guard !$0.shortcuts.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { throw AgentWorkspace.Failure.invalid }
                                $0.shortcuts.append(.init(id: UUID(), name: name, purpose: String(shortcutPurpose.prefix(240))))
                            }
                            shortcutName = ""; shortcutPurpose = ""; addingShortcut = false
                        }
                    }.disabled(shortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || shortcutName.count > 120)
                      .frame(minHeight: 44)
                }.frame(minHeight: 44)
                if !runner.snapshot.shortcuts.isEmpty {
                    TextField("Tekst til genvejen (valgfrit)", text: $shortcutInput, axis: .vertical).lineLimit(1...4).textFieldStyle(.fadedTask)
                }
                ForEach(runner.snapshot.shortcuts) { shortcut in
                    Button { pendingShortcut = shortcut } label: {
                        VStack(alignment: .leading) { Label(shortcut.name, systemImage: "square.stack.3d.up"); Text(shortcut.purpose).font(.caption).foregroundStyle(.secondary) }
                    }.frame(minHeight: 44).disabled(shortcutInput.count > 4_000)
                    .contextMenu { Button("Slet", role: .destructive) {
                        runner.change { try runner.storage.edit { $0.shortcuts.removeAll { $0.id == shortcut.id } } }
                    } }
                }
                Text("Fra chatten: ‘kør genvej: Navn | tekst’. Du ser handlingen, før den starter.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func openFileInChat(_ file: AgentWorkspace.File) {
        guard let useFile else { return }
        useFile(AgentDocument(id: file.id, name: file.name, model: nil,
                              passages: [.init(page: nil, text: file.text, vector: nil)]))
        dismiss()
    }
    private var fileAction: ((AgentWorkspace.File) -> Void)? {
        guard useFile != nil else { return nil }
        return { file in openFileInChat(file) }
    }
    private func start() {
        guard canStart else { return }
        promptFocused = false
        page = .work
        runner.change {
            let selectedRecipe = kind == .document ? recipe : nil
            let instruction = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = instruction.isEmpty ? (selectedRecipe == .compare ? "Sammenlign de to filer" : "Find frister og klargør påmindelser") : instruction
            let job = try runner.storage.enqueue(title, kind: kind, pcID: kind == .computer ? api?.queueTargetID : nil,
                inputFileID: kind == .research ? nil : inputFileID, recipe: selectedRecipe,
                secondFileID: selectedRecipe == .compare ? secondFileID : nil)
            runner.refresh()
            runner.run(job.id, bot: bot, api: api, model: selectedModel)
            prompt = ""
            inputFileID = nil
            secondFileID = nil
        }
    }
    private func launch(_ shortcut: AgentWorkspace.Shortcut) {
        pendingShortcut = nil
        runner.change {
            let job = try runner.storage.enqueue("Kør \(shortcut.name)", kind: .shortcut, shortcut: shortcut, input: shortcutInput)
            guard let url = AgentShortcutBridge.launchURL(job: job, botID: bot.id) else { throw AgentWorkspace.Failure.invalid }
            try runner.storage.update(job.id) { $0.state = .checking; $0.submitted = true; $0.result = "Afventer svar fra Genveje." }
            openURL(url) { accepted in
                if !accepted { runner.change { try runner.storage.update(job.id) { $0.state = .failed; $0.result = "Apples Genveje kunne ikke åbnes."; $0.callbackToken = nil } } }
            }
        }
    }
}

@MainActor struct AgentWorkspaceFileView: View {
    let file: AgentWorkspace.File
    let storage: AgentWorkspace
    var use: ((AgentWorkspace.File) -> Void)? = nil
    @State private var text = ""
    @State private var previous: String?
    @State private var openedFile: AgentWorkspace.File?
    @State private var notice: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TextField("Indhold", text: $text, axis: .vertical).lineLimit(10...35).textFieldStyle(.fadedTask)
                if let notice { Text(notice).foregroundStyle(.secondary) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                    Button { save() } label: { MuseChoice(title: "Gem", icon: "archivebox", height: 70) }
                    ShareLink(item: text) { MuseChoice(title: "Del", icon: "person.3.fill", height: 70) }
                    if let use {
                        Button { if let saved = save() { use(saved) } } label: {
                            MuseChoice(title: "Brug i chat", icon: "pencil.line", height: 70)
                        }
                    }
                }.buttonStyle(MusePress())
                if let previous {
                    Button("Hent forrige version", systemImage: "arrow.uturn.backward") { text = previous; notice = "Forrige version er indsat. Tryk Gem for at beholde den." }
                }
            }.padding()
        }
        .background { FadedBackground() }
        .navigationTitle(file.name)
        .onAppear {
            if openedFile == nil { openedFile = file; text = file.text; previous = file.previous.last }
        }
    }
    @discardableResult private func save() -> AgentWorkspace.File? {
        do {
            try storage.revise(file.id, text: text, expected: openedFile ?? file)
            let saved = try storage.load().files.first { $0.id == file.id }
            openedFile = saved
            NotificationCenter.default.post(name: AgentWorkspaceRunner.changed, object: storage.botID)
            previous = saved?.previous.last
            notice = "Gemt på iPhone."
            return saved
        }
        catch { notice = error.localizedDescription; return nil }
    }
}
