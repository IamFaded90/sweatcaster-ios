import CoreMLLLM
import SwiftUI
import UniformTypeIdentifiers

@MainActor struct GGUFModelsView: View {
    private let featured: PhoneModels.Entry?
    private let installedRows: [GGUFPhoneModel]?
    private let canStart: Bool
    private let showsModelLink: Bool
    private let showsTransfer: Bool
    private let privateSessionModel: String?
    private let onSelection: (@MainActor (String) -> Void)?
    init(featured: PhoneModels.Entry? = nil, installedRows: [GGUFPhoneModel]? = nil,
         canStart: Bool = true, showsModelLink: Bool = true,
         showsTransfer: Bool = true, privateSessionModel: String? = nil,
         onSelection: (@MainActor (String) -> Void)? = nil) {
        self.featured = featured
        self.installedRows = installedRows
        self.canStart = canStart
        self.showsModelLink = showsModelLink
        self.showsTransfer = showsTransfer
        self.privateSessionModel = privateSessionModel
        self.onSelection = onSelection
    }
    @AppStorage(AppStorageKeys.phoneModel) private var selected = "apple"
    @AppStorage(AppStorageKeys.phoneModelFavorites) private var savedFavorites = ""
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var models: [GGUFPhoneModel] = []
    @State private var importing = false
    @State private var working = false
    @State private var notice: String?
    @State private var lookupNotice: String?
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var repositories: [GGUFHub.Repository] = []
    @State private var detail: GGUFHub.Detail?
    @State private var downloadChoice: GGUFHub.File?
    @State private var deletionChoice: GGUFPhoneModel?
    @State private var keyDraft = ""
    @State private var keySaved = false
    @State private var showKey = false
    @State private var lookingUp = false

    private var downloads: GGUFModelDownloads { .shared }
    private var otherTransferActive: Bool {
        ModelDownloader.shared.isDownloading || PhoneModelDownloads.shared.preparingModelID != nil
            || StudioImageDownloads.shared.activeModel != nil
    }
    private var canStartTransfer: Bool {
        canStart && !working && downloads.pending == nil && !otherTransferActive
    }
    private var favorites: Set<String> { PhoneModels.favoriteIDs(from: savedFavorites) }
    private var selectedID: String { PhoneModels.selectionID(for: privateSessionModel ?? selected) }
    private var sortedModels: [GGUFPhoneModel] {
        models.filter { favorites.contains($0.id) } + models.filter { !favorites.contains($0.id) }
    }

    var body: some View {
        Group {
            if let featured { catalogCard(featured) }
            else if let installedRows {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    if let notice { FadedDetailText(notice) }
                    ForEach(installedRows) { model in
                        if model.id != installedRows.first?.id { Divider() }
                        installedRow(model)
                    }
                }
            } else { browser }
        }
        .onAppear { reload(); downloads.activate() }
        .onChange(of: downloads.revision) { reload() }
        .confirmationDialog("Slet model?", isPresented: Binding(
            get: { deletionChoice != nil }, set: { if !$0 { deletionChoice = nil } }
        ), presenting: deletionChoice) { model in
            deletionActions(model)
        } message: { model in
            deletionMessage(model)
        }
    }

    private func catalogCard(_ entry: PhoneModels.Entry) -> some View {
        FadedCard(accent: selectedID == entry.selectionID ? palette.cyan : nil) {
            VStack(alignment: .leading, spacing: 10) {
                if let model = models.first(where: { $0.id == entry.selectionID }) {
                    installedRow(model)
                } else {
                    HStack {
                        Label(entry.name, systemImage: "cpu").font(.headline)
                        Spacer()
                        Button("Favorit", systemImage: favorites.contains(entry.selectionID) ? "star.fill" : "star") { toggleFavorite(entry.selectionID) }
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                            .accessibilityValue(favorites.contains(entry.selectionID) ? "Valgt" : "Ikke valgt")
                    }
                    FadedBadge(downloads.pending?.file == entry.ggufFile && downloads.pending != nil
                        ? "Hentning i gang" : "Ikke hentet", tone: .info)
                    Text(entry.bestFor).font(.subheadline)
                    Text("GGUF · ca. \(ModelDiskStorage.gigabytes(entry.estimatedDownloadBytes)) at hente")
                        .font(.caption).foregroundStyle(palette.secondary)
                    if let file = entry.ggufFile, downloads.pending?.file == file {
                        if showsTransfer { GGUFTransferStatus() }
                        else { FadedDetailText("Se hentningen øverst.") }
                    } else if let file = entry.ggufFile {
                        FadedSecondaryButton("Hent · " + ModelDiskStorage.gigabytes(file.bytes), icon: "arrow.down.circle") { startTransfer(file) }
                            .disabled(!canStartTransfer)
                        if downloads.noticeFile == file, let message = downloads.notice, downloads.pending == nil {
                            FadedDetailText(message)
                        }
                    }
                }
                if let notice { FadedDetailText(notice) }
                if showsModelLink, let source = entry.modelCardURL {
                    DisclosureGroup("Modelinfo") {
                        VStack(alignment: .leading, spacing: 6) {
                            FadedDetailText(entry.description)
                            Link("Modelkort på Hugging Face", destination: source)
                                .font(.footnote).frame(minHeight: 44, alignment: .leading)
                        }.padding(.top, 6)
                    }.font(.subheadline)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private enum CenterAnchor: Hashable { case search }

    private var browser: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.action) {
                    libraryHeader
                    if downloads.pending != nil {
                        FadedCard(accent: palette.cyan) { GGUFTransferStatus() }
                    }
                    if otherTransferActive {
                        FadedDetailText("En anden modelhentning er i gang. Du kan fortsat vælge en model, der er hentet.")
                    }
                    searchSection.id(CenterAnchor.search)
                    if let detail {
                        FadedCard { modelDetail(detail) }.id(detail.repository.id)
                    }
                    catalogResults
                    installedSection
                    if let notice { FadedDetailText(notice).accessibilityAddTraits(.updatesFrequently) }
                }
                .padding(FadedSpacing.edge)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: detail?.repository.id) { _, opened in
                if let opened { reader.scrollTo(opened, anchor: .top) }
            }
            .onChange(of: lookupNotice) { _, message in
                if message != nil { reader.scrollTo(CenterAnchor.search, anchor: .top) }
            }
        }
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .tint(palette.isDark ? palette.cyan : palette.text)
        .navigationTitle("Hugging Face")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let first = urls.first { importFile(first) }
        }
        .confirmationDialog("Hent model?", isPresented: Binding(
            get: { downloadChoice != nil }, set: { if !$0 { downloadChoice = nil } }
        ), presenting: downloadChoice) { file in
            Button("Hent modellen") { startTransfer(file) }
                .disabled(!canStartTransfer || !PhoneModels.hasDownloadSpace(bytes: file.requiredStorage))
        } message: { file in
            Text("\(file.name) fylder \(ModelDiskStorage.gigabytes(file.bytes)). Kræver ca. \(ModelDiskStorage.gigabytes(file.requiredStorage)) ledig plads i alt før start. Beregnet RAM-behov ved start: ca. \(ModelDiskStorage.gigabytes(Int64(PhoneMemoryBudget.ggufRequiredMiB(bytes: file.bytes, filename: file.name)) * 1_048_576)).")
        }
        .onAppear { keySaved = GGUFHubKey.load() != nil }
        .sheet(isPresented: $showKey, onDismiss: { keyDraft = "" }) { keySheet }
    }

    private var libraryHeader: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 10) {
            Text("Modeller til iPhone").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            layout {
                MusicPictureButton(title: "Senest opdateret", art: .office, symbol: "clock") {
                    searchRecent()
                }.disabled(lookingUp).accessibilityHint("Søg efter nye tekstmodeller på Hugging Face")
                MusicPictureButton(title: "Vælg GGUF-fil", art: .sketch, symbol: "folder") {
                    importing = true
                }.disabled(!canStartTransfer).accessibilityHint("Importér en model fra Filer")
            }
            Text("Hentede modeller virker uden PC.").font(.caption).foregroundStyle(palette.secondary)
        }
    }

    private var installedSection: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("På din iPhone")
                if sortedModels.isEmpty {
                    FadedDetailText("Ingen GGUF-modeller hentet endnu.")
                }
                if working { ProgressView("Arbejder med modelfilen…") }
                ForEach(sortedModels) { model in installedRow(model) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func installedRow(_ model: GGUFPhoneModel) -> some View {
        let estimated = Int64(model.memoryEstimateMiB) * 1_048_576
        let isSelected = selectedID == model.id
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.name).font(FadedTypography.action).textSelection(.enabled)
                    if isSelected {
                        Label(privateSessionModel == nil ? "Standardmodel" : "Model til denne session",
                              systemImage: "checkmark.circle.fill").font(.caption)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button(favorites.contains(model.id) ? "Fjern favorit" : "Gør til favorit",
                       systemImage: favorites.contains(model.id) ? "star.fill" : "star") { toggleFavorite(model.id) }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            TimelineView(.periodic(from: .now, by: 4)) { _ in
                let fit = PhoneMemoryBudget.assess(model).fit
                Group {
                    if LocalCompute.isRunning { FadedBadge("En AI-opgave kører", tone: .info) }
                    else if fit == .unavailable { FadedBadge("For lidt RAM lige nu", tone: .warning) }
                    else if fit == .tight { FadedBadge("Tæt på RAM-grænsen", tone: .warning) }
                    else { FadedBadge("Klar ved denne måling", tone: .success) }
                }
            }
            if let entry = PhoneModels.catalog.first(where: { $0.selectionID == model.id }) {
                Text(entry.bestFor).font(.subheadline)
            }
            if privateSessionModel == nil, let summary = PhoneSpecialistRouter.testSummary(for: model) {
                FadedDetailText(summary)
            }
            if privateSessionModel == nil && model.supportsAdaptiveAgent {
                PhoneModelMeasurement(modelID: model.id, locked: !canStart)
            }
            FadedDetailText("\(ModelDiskStorage.gigabytes(model.bytes)) lager · ca. \(ModelDiskStorage.gigabytes(estimated)) RAM")
            if !isSelected || onSelection != nil {
                FadedSecondaryButton(onSelection == nil ? "Sæt som standard" : "Brug her", icon: "checkmark") {
                    if let onSelection { onSelection(model.id) }
                    else { selected = model.id }
                }
            }
            FadedSecondaryButton("Slet model", icon: "trash", role: .destructive) { deletionChoice = model }
                .disabled(!canStartTransfer)
                .accessibilityLabel("Slet \(model.name)")
        }.padding(.vertical, 8)
    }

    private var searchSection: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Søg eller indsæt et link")
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) { searchField; searchButton }
                } else {
                    HStack(spacing: 8) { searchField; searchButton }
                }
                DisclosureGroup("Forslag til tekstmodeller") {
                    VStack(spacing: 10) {
                        if GGUFPhoneModel.installed(GGUFHub.liquidFolder) == nil {
                            FadedSecondaryButton("LFM2.5 8B-A1B · 5,16 GB", icon: "arrow.down.circle") {
                                downloadChoice = GGUFHub.liquid8
                            }.disabled(lookingUp || !canStartTransfer)
                        }
                        if GGUFPhoneModel.installed(GGUFHub.gemmaFolder) == nil {
                            FadedSecondaryButton("Gemma 4 E4B · 4,98 GB", icon: "arrow.down.circle") {
                                downloadChoice = GGUFHub.gemma4E4
                            }.disabled(lookingUp || !canStartTransfer)
                        }
                        Text("Begge er testmodeller til tekst på iPhone. De bruger GGUF med CPU og grafik.")
                            .font(.footnote).foregroundStyle(.secondary)
                        FadedSecondaryButton("Se Qwen3 1.7B", icon: "cpu") { openModelCard("Qwen/Qwen3-1.7B-GGUF") }
                            .disabled(lookingUp)
                        if OfflineAgentModels.installedChat == nil {
                            FadedSecondaryButton("Qwen3 4B · samtale · 2,5 GB", icon: "arrow.down.circle") { downloadChoice = OfflineAgentModels.chat }
                                .disabled(lookingUp || !canStartTransfer)
                        }
                        if GGUFPhoneModel.installed(id: Qwen35HauhauCS.phoneID) == nil {
                            FadedSecondaryButton("Qwen3.5 9B · HauhauCS · 5,63 GB", icon: "arrow.down.circle") {
                                downloadChoice = GGUFHub.qwenHauhau
                            }.disabled(lookingUp || !canStartTransfer)
                        }
                        if GGUFPhoneModel.installed(id: Dolphin8B.phoneID) == nil {
                            FadedSecondaryButton("Dolphin 3.0 Llama 3.1 8B · 4,02 GB", icon: "arrow.down.circle") {
                                downloadChoice = GGUFHub.dolphin8B
                            }.disabled(lookingUp || !canStartTransfer)
                        }
                    }.padding(.top, 8)
                }
                DisclosureGroup("Adgang til lukkede modeller") {
                    Button("Hugging Face-adgang", systemImage: "key") { showKey = true }
                        .frame(minHeight: 44)
                }.font(.subheadline)
                if lookingUp { ProgressView("Henter modelinfo…") }
                if let lookupNotice { FadedDetailText(lookupNotice).accessibilityAddTraits(.updatesFrequently) }
                if downloads.pending == nil, let message = downloads.notice { FadedDetailText(message) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var catalogResults: some View {
        let remaining = repositories.filter { $0.id != detail?.repository.id }
        if !remaining.isEmpty {
            FadedCard {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    ForEach(remaining) { repo in
                        Button { openModelCard(repo.id) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(repo.id, systemImage: "cpu")
                                FadedDetailText(repo.purpose)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(lookingUp)
                    }
                }
            }
        }
    }

    private var searchField: some View {
        TextField("Søg eller indsæt et modelkortlink", text: $query)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .submitLabel(.search).onSubmit(search)
            .focused($searchFocused)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(palette.raised.opacity(0.7), in: .rect(cornerRadius: 12))
    }

    private var searchButton: some View {
        Button("Søg", systemImage: "magnifyingglass", action: search)
            .buttonStyle(.bordered).frame(minHeight: 44)
            .disabled(lookingUp || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func modelDetail(_ detail: GGUFHub.Detail) -> some View {
        let repository = detail.repository
        return VStack(alignment: .leading, spacing: FadedSpacing.s) {
            Text(repository.id).font(.headline).textSelection(.enabled).accessibilityAddTraits(.isHeader)
            LabeledContent("Angivet formål", value: repository.purpose)
            if let license = repository.license {
                LabeledContent("Licens", value: license)
            }
            if let modifiedOn = repository.modifiedOn {
                LabeledContent("Opdateret hos Hugging Face", value: modifiedOn.formatted(date: .abbreviated, time: .omitted))
            }
            if let source = repository.cardURL {
                Link("Åbn udgiverens modelkort", destination: source)
                    .frame(minHeight: 44, alignment: .leading)
            }
            if repository.requiresAccess {
                FadedBadge("Kræver adgang hos Hugging Face", tone: .info)
                if !keySaved {
                    Button("Tilføj en læsenøgle", systemImage: "key") { showKey = true }.frame(minHeight: 44)
                }
            }
            if detail.files.isEmpty {
                FadedDetailText(repository.canTryTextGGUF
                                ? "Der er ingen komplette GGUF-filer med størrelse og kontrolsum, som FadedAI kan hente."
                                : "Den lokale tekstmotor understøtter ikke denne modeltype.")
            } else {
                if repository.offersTextOnly {
                    FadedDetailText("Tekstvægtene kan prøves i chat. Billedanalyse med disse filer er ikke understøttet.")
                }
                TimelineView(.periodic(from: .now, by: 4)) { _ in
                    let available = LocalCompute.headroom
                    let physical = ProcessInfo.processInfo.physicalMemory
                    let volume = try? URL.documentsDirectory.resourceValues(forKeys: [
                        .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
                    ])
                    let free = volume?.volumeAvailableCapacityForImportantUsage ?? volume?.volumeAvailableCapacity.map { Int64($0) }
                    VStack(alignment: .leading, spacing: FadedSpacing.m) {
                        if available > 0 {
                            FadedDetailText("RAM til appen lige nu: \(ModelDiskStorage.gigabytes(Int64(available))).")
                        }
                        if let free {
                            FadedDetailText("Ledig lagerplads for appen: \(ModelDiskStorage.gigabytes(max(0, free))).")
                        } else {
                            FadedDetailText("Ledig lagerplads kunne ikke måles.")
                        }
                        ForEach(detail.files) { file in
                            fileChoice(file, ramAvailable: available, ramPhysical: physical, storageAvailable: free)
                        }
                    }
                }
            }
        }
        .font(.subheadline)
    }

    private func fileChoice(_ file: GGUFHub.File, ramAvailable: UInt64, ramPhysical: UInt64,
                            storageAvailable: Int64?) -> some View {
        let memory = PhoneMemoryBudget.ggufRequiredMiB(bytes: file.bytes, filename: file.name) * 1_048_576
        let fit = PhoneMemoryBudget.assess(required: memory, physical: ramPhysical, available: ramAvailable)
        let hasSpace = (storageAvailable ?? 0) >= file.requiredStorage
        let installed = file.catalogFolder.map { folder in models.contains(where: { $0.uuid == folder }) } ?? false
        let selectable = canStartTransfer && hasSpace && !installed
        return VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            Text(file.name).fontWeight(.semibold)
            FadedDetailText("\(ModelDiskStorage.gigabytes(file.bytes)) at hente · ca. \(ModelDiskStorage.gigabytes(Int64(memory))) RAM")
            FadedDetailText(fit.explanation)
            if storageAvailable != nil, !hasSpace { FadedBadge("For lidt lagerplads", tone: .warning) }
            if installed {
                FadedBadge("På din iPhone", tone: .success)
            } else {
                FadedSecondaryButton("Hent denne fil", icon: "arrow.down.circle") { downloadChoice = file }
                    .disabled(!selectable)
                    .accessibilityLabel("Hent \(file.name)")
            }
        }
        .padding(FadedSpacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.raised.opacity(0.55), in: .rect(cornerRadius: FadedRadius.medium))
    }

    private var keySheet: some View {
        NavigationStack {
            Form {
                SecureField("Læsenøgle fra Hugging Face", text: $keyDraft)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Link("Opret eller find en læsenøgle", destination: URL(string: "https://huggingface.co/settings/tokens")!)
                Button("Gem nøglen") {
                    do {
                        try GGUFHubKey.save(keyDraft)
                        keySaved = true
                        showKey = false
                    } catch {
                        notice = "Nøglen kunne ikke gemmes. Brug en Hugging Face-nøgle, der begynder med hf_."
                        showKey = false
                    }
                }
                .disabled(keyDraft.isEmpty)
                if keySaved {
                    Button("Fjern nøglen", role: .destructive) {
                        GGUFHubKey.remove()
                        keySaved = false
                        showKey = false
                    }
                }
            }.musePageSurface()
            .navigationTitle("Hugging Face-adgang")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { showKey = false } }
        }
    }

    private func reload() {
        guard installedRows == nil else { return }
        models = GGUFPhoneModel.installed
        if let featured, featured.id != featured.selectionID, favorites.contains(featured.id) {
            savedFavorites = favorites.subtracting([featured.id]).union([featured.selectionID]).sorted().joined(separator: "|")
        }
    }

    private func search() {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lookingUp, !value.isEmpty else { return }
        if value.contains("/") {
            repositories = []
            openModelCard(value)
        } else {
            searchCatalog(String(value.prefix(120)))
        }
    }

    private func searchRecent() {
        searchCatalog("", recent: true)
    }

    private func searchCatalog(_ query: String, recent: Bool = false) {
        guard !lookingUp else { return }
        lookingUp = true
        lookupNotice = nil
        detail = nil
        repositories = []
        searchFocused = false
        Task {
            defer { lookingUp = false }
            do {
                repositories = try await GGUFHub.search(query, recent: recent)
                if repositories.isEmpty { lookupNotice = "Ingen modeller matchede søgningen." }
            } catch { lookupNotice = (error as? GGUFHub.Failure)?.message ?? GGUFHub.Failure.request.message }
        }
    }

    private func openModelCard(_ input: String) {
        guard !lookingUp else { return }
        lookingUp = true
        detail = nil
        lookupNotice = nil
        searchFocused = false
        Task {
            defer { lookingUp = false }
            do {
                let repository = try GGUFHub.modelCardRepository(input)
                detail = try await GGUFHub.model(in: repository)
            } catch { lookupNotice = (error as? GGUFHub.Failure)?.message ?? GGUFHub.Failure.request.message }
        }
    }

    private func startTransfer(_ file: GGUFHub.File) {
        guard canStartTransfer else { return }
        downloads.start(file)
    }

    private func importFile(_ url: URL) {
        guard canStartTransfer else { return }
        working = true
        notice = nil
        Task {
            defer { working = false }
            do {
                try await Task.detached(priority: .userInitiated) { try GGUFPhoneModel.importFile(url) }.value
                downloads.notifyCatalogChange()
                notice = "Modellen er importeret."
            } catch APIError.storage {
                notice = "Der er for lidt ledig plads. Frigør plads til modelfilen, og prøv igen."
            } catch {
                notice = "Modellen kunne ikke åbnes. Vælg én komplet GGUF-tekstmodel."
            }
        }
    }

    private func toggleFavorite(_ id: String) {
        var updated = favorites
        if !updated.insert(id).inserted { updated.remove(id) }
        savedFavorites = updated.sorted().joined(separator: "|")
    }

    private func agents(using id: String) -> [VillageBot] {
        VillageBot.list(from: MigratedAppData.shared.villageBots).filter {
            let assigned = UserDefaults.standard.string(forKey: PhoneModels.agentModelKey($0.id))
            return assigned.map { PhoneModels.selectionID(for: $0) } == id
        }
    }

    @ViewBuilder private func deletionActions(_ model: GGUFPhoneModel) -> some View {
        if PhoneModels.selectionID(for: selected) == model.id || !agents(using: model.id).isEmpty {
            let replacements = PhoneModels.textOptions.filter { $0.id != model.id && PhoneModels.isReady($0.id) }
            if replacements.isEmpty {
                Button("Slet og fjern modelvalget", role: .destructive) { remove(model, replacement: nil) }
            } else {
                ForEach(replacements.prefix(8), id: \.id) { entry in
                    Button("Slet og skift til \(entry.name)", role: .destructive) { remove(model, replacement: entry.id) }
                }
            }
        } else {
            Button("Slet modellen", role: .destructive) { remove(model, replacement: nil) }
        }
    }

    private func deletionMessage(_ model: GGUFPhoneModel) -> Text {
        let names = agents(using: model.id).map(\.name).joined(separator: ", ")
        let affected = names.isEmpty ? "" : " Bruges også af \(names)."
        return Text("Fjerner \(model.name), dens faste roller, lokale læring og seneste måling fra FadedAI. Samtaler og originalen i Filer bevares.\(affected)")
    }

    private func remove(_ model: GGUFPhoneModel, replacement: String?) {
        guard canStartTransfer else { return }
        guard !LocalCompute.isRunning else {
            notice = "Vent til den lokale AI-opgave er færdig, før du sletter modellen."
            return
        }
        working = true
        notice = nil
        Task {
            defer { working = false }
            do {
                try await LocalCompute.run(minimumMiB: 0) {
                    guard downloads.pending == nil, !otherTransferActive,
                          let current = GGUFPhoneModel.installed(id: model.id),
                          current.url == model.url, current.bytes == model.bytes else { throw LocalComputeError.busy }
                    GGUFPhoneRuntime.releaseIdleWeights()
                    try FileManager.default.removeItem(at: current.url.deletingLastPathComponent())
                    PhoneSpecialistRouter.forgetModel(model.id)
                    GGUFPhoneRuntime.forgetProfile(for: model.id)
                    if PhoneModels.selectionID(for: selected) == model.id { selected = replacement ?? "apple" }
                    for bot in agents(using: model.id) {
                        UserDefaults.standard.set(replacement, forKey: PhoneModels.agentModelKey(bot.id))
                    }
                    if favorites.contains(model.id) { toggleFavorite(model.id) }
                }
                downloads.notifyCatalogChange()
            } catch {
                notice = "Modellen kunne ikke slettes. Prøv igen, når enheden er klar."
            }
        }
    }
}

@MainActor struct GGUFTransferStatus: View {
    private var downloads: GGUFModelDownloads { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let entry = downloads.pending {
                if downloads.interrupted {
                    Text("Afbrudt hentning · \(entry.file.name)").font(.subheadline)
                    Button("Fortsæt download", systemImage: "arrow.clockwise") { downloads.resume() }
                        .disabled(downloads.isPausing)
                        .frame(minHeight: 44)
                } else if let progress = downloads.progress {
                    ProgressView(entry.file.name, value: progress)
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                } else { ProgressView("Klargør \(entry.file.name)…") }
                Button("Stop download", role: .cancel) { downloads.cancel() }.frame(minHeight: 44)
                if !downloads.interrupted {
                    Button(downloads.isPausing ? "Sætter på pause…" : "Pause download", systemImage: "pause.circle") { downloads.pause() }.frame(minHeight: 44).disabled(downloads.isPausing)
                }
            }
            if let message = downloads.notice { FadedDetailText(message) }
        }
    }
}

// Keep the two measurement surfaces in sync without invalidating the whole model centre.
@MainActor struct PhoneModelMeasurement: View {
    let modelID: String
    let locked: Bool
    @State private var sample: GGUFPhoneRuntime.Profile?
    @State private var expanded = false

    private func refresh() { sample = GGUFPhoneRuntime.lastProfile(for: modelID) }
    var body: some View {
        Group {
            if let sample {
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(sample.measuredAt.formatted(date: .abbreviated, time: .standard))
                        if let peak = sample.sampledPeakMiB {
                            Text("Hele appen · op til \(peak) MiB ved målingerne")
                        }
                        Text("Mindste målte råderum · \(sample.minimumHeadroomMiB) MiB")
                        Text("Kontekst \(sample.contextTokens) · batch \(sample.batchTokens)")
                        Text("Anmodet · \(sample.gpuLayerRequest) GPU-lag · KV \(sample.q8Requested ? "Q8" : "standard")")
                        Text(sample.reusedWeights ? "Genbrugte den indlæste model" : "Modellen blev indlæst")
                        if sample.retried { Text("Genforsøg før første svar") }
                        Button("Slet måling", role: .destructive) {
                            GGUFPhoneRuntime.forgetProfile(for: modelID)
                            expanded = false
                            refresh()
                        }.disabled(locked || LocalCompute.isRunning)
                    }.font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Seneste kørsel på iPhone", systemImage: "gauge.with.dots.needle.67percent")
                            .font(.footnote.weight(.medium))
                        let delay = sample.firstVisible ?? sample.firstToken
                        let label = sample.firstVisible == nil ? "første token" : "første tekst"
                        Text("\(sample.tokensPerSecond, specifier: "%.1f") tok/s · \(label) efter \(delay, specifier: "%.2f") s")
                            .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("Ingen gemt måling på denne iPhone").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onAppear { refresh() }
        .onChange(of: modelID) { _, _ in refresh() }
        .onChange(of: locked) { _, busy in if !busy { refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            if !locked && sample?.measuredAt != GGUFPhoneRuntime.lastProfile(for: modelID)?.measuredAt { refresh() }
        }
    }
}
