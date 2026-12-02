// Model selection, storage and benchmarks in Settings.
import CoreMLLLM
import Foundation
import MediaGenerationKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor struct PhoneModelsView: View {
    let allowsImageDownloads: Bool
    let onSelection: ((String) -> Void)?
    let privateSessionModel: String?
    init(allowsImageDownloads: Bool = true, initialImages: Bool = false, privateSessionModel: String? = nil,
         onSelection: ((String) -> Void)? = nil) {
        self.allowsImageDownloads = allowsImageDownloads
        self.privateSessionModel = privateSessionModel
        self.onSelection = onSelection
        _page = State(initialValue: allowsImageDownloads && initialImages ? .images : .models)
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @AppStorage(AppStorageKeys.phoneModel) private var selected = "apple"
    @AppStorage(AppStorageKeys.phoneModelLiteBattery) private var liteBattery = false
    @AppStorage(AppStorageKeys.phoneModelFavorites) private var favoriteModels = ""
    @State private var downloadConfirmation: PhoneModels.Entry?
    @State private var requestedDownloadID: String?
    @State private var importing = false
    @State private var working = false
    @State private var notice: String?
    @State private var downloadSuccess: String?
    @State private var storage: ModelDiskStorage.Snapshot?
    @State private var storageRevision = 0
    @State private var benchmarkRun = PhoneBenchmarkRun()
    @State private var benchmarkChoice: String?
    @State private var deleteTarget: DeleteTarget?
    @State private var page: Page = .models
    @State private var catalogFilter: CatalogFilter = .all
    @State private var manageModels = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Page: String, CaseIterable {
        case models = "Modeller"
        case images = "Billeder"
        case storage = "Lagerplads"
        case performance = "Hastighed"
    }
    private enum CatalogFilter: String, CaseIterable {
        case all = "Alle", installed = "På iPhone", favorites = "Favoritter"
    }
    private enum DeleteTarget {
        case text(id: String, name: String)
        case image(ModelDiskStorage.Item)

        var name: String {
            switch self {
            case .text(_, let name): name
            case .image(let item): item.name
            }
        }
    }
    private struct BenchmarkModel: Identifiable {
        let id: String
        let name: String
    }
    private var downloader: ModelDownloader { .shared }
    private var textDownloadBusy: Bool {
        working || benchmarkRun.isRunning || requestedDownloadID != nil || downloader.isDownloading ||
            PhoneModelDownloads.shared.preparingModelID != nil || GGUFModelDownloads.shared.pending != nil
    }
    private var mutationBusy: Bool {
        textDownloadBusy || StudioImageDownloads.shared.activeModel != nil
    }
    private var favorites: Set<String> { PhoneModels.favoriteIDs(from: favoriteModels) }
    private var selectedID: String { PhoneModels.selectionID(for: privateSessionModel ?? selected) }
    private var shownTextModel: String { privateSessionModel == nil ? PhoneModels.effectiveModelID(selectedID) : selectedID }
    private var selectionLabel: String { privateSessionModel == nil ? "Standardmodel" : "Model til denne session" }
    private var activeCoreModel: String? {
        requestedDownloadID ?? PhoneModelDownloads.shared.preparingModelID ?? PhoneModelDownloads.shared.directModelID
            ?? (downloader.isDownloading ? downloader.downloadingModelId : nil)
    }
    private var orderedCatalog: [PhoneModels.Entry] {
        let catalog = PhoneModels.catalog
        let activeGGUF = GGUFModelDownloads.shared.pending?.file.catalogFolder.map { GGUFPhoneModel.prefix + $0.uuidString.lowercased() }
        let active = catalog.first(where: { $0.selectionID == activeGGUF })?.id ?? activeCoreModel
        let installed = Set(catalog.filter { PhoneModels.isReady($0.selectionID) }.map(\.id))
        func priority(_ entry: PhoneModels.Entry) -> Int {
            if entry.id == active { return 0 }
            if entry.selectionID == selectedID { return 1 }
            if installed.contains(entry.id) { return 2 }
            return 3
        }
        return catalog.enumerated().filter { _, entry in
            if entry.id == active { return true }
            switch catalogFilter {
            case .all: return true
            case .installed: return installed.contains(entry.id)
            case .favorites: return favorites.contains(entry.selectionID) || favorites.contains(entry.id)
            }
        }.sorted { lhs, rhs in
            let l = priority(lhs.element), r = priority(rhs.element)
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map(\.element)
    }
    var body: some View {
        NavigationStack { modelDialogs }
    }

    private var modelList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: FadedSpacing.section) {
                if typeSize.isAccessibilitySize { pagePicker.pickerStyle(.menu) }
                else { pagePicker.pickerStyle(.segmented) }
                if let notice {
                    FadedCard(size: .compact) {
                        Label(notice, systemImage: "info.circle").font(.subheadline)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                modelPage
            }
            .padding(16).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .tint(palette.isDark ? palette.cyan : palette.text)
        .navigationTitle("iPhone AI")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Luk") { dismiss() }.disabled(working) }
        .interactiveDismissDisabled(working)
    }

    private var modelLifecycle: some View {
        modelList
            .onAppear { GGUFModelDownloads.shared.activate() }
            .onDisappear { benchmarkRun.stop() }
            .onChange(of: page) { _, newPage in if newPage != .performance { benchmarkRun.stop() } }
            .task(id: storageRevision) { await refreshStorage() }
            .onChange(of: downloader.isDownloading) { _, isDownloading in
                if !isDownloading { storageRevision += 1 }
            }
            .onChange(of: PhoneModelDownloads.shared.preparingModelID) { _, id in
                if id == nil { storageRevision += 1 }
            }
            .onChange(of: StudioImageDownloads.shared.activeModel) { _, model in
                if model == nil { storageRevision += 1 }
            }
            .onChange(of: GGUFModelDownloads.shared.revision) { _, _ in
                storageRevision += 1
            }
            .safeAreaInset(edge: .bottom) {
                if let downloadSuccess {
                    FadedToast(downloadSuccess, tone: .success).padding(.horizontal, FadedSpacing.edge)
                }
            }
            .task(id: downloadSuccess) {
                guard downloadSuccess != nil else { return }
                do { try await Task.sleep(for: .seconds(4)) }
                catch { return }
                downloadSuccess = nil
            }
    }

    private var modelDialogs: some View {
        modelLifecycle
            .confirmationDialog("Hent stor model?", isPresented: Binding(
                get: { downloadConfirmation != nil }, set: { if !$0 { downloadConfirmation = nil } }
            ), presenting: downloadConfirmation) { entry in
                Button("Hent modellen") { download(entry) }
            } message: { entry in
                Text("\(entry.name) mangler ca. \(ByteCountFormatter.string(fromByteCount: entry.downloadBudget().remaining, countStyle: .file)).")
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { importModel(url) }
            }
            .confirmationDialog("Slet lokale modeldata?", isPresented: Binding(
                get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }
            ), presenting: deleteTarget) { target in
                Button("Slet \(target.name)", role: .destructive) { remove(target) }
            } message: { _ in Text("Du kan hente eller importere filen igen.") }
    }

    @ViewBuilder private var modelPage: some View {
        switch page {
        case .models:
            phoneAIHero
            if allowsImageDownloads, let image = StudioImageDownloads.shared.activeModel {
                FadedSecondaryButton("Vis billedhentning · \(image.title)", icon: "photo") { page = .images }
            }
            transferStatus
            catalogFilterPicker
            if privateSessionModel == nil, showSpecial("apple", ready: PhoneModels.appleAvailable),
               PhoneModels.appleAvailable || selectedID == "apple" { appleCard }
            if showSpecial(DolphinPhoneRuntime.modelID, ready: DolphinPhoneRuntime.isInstalled) { sharedDolphinCard }
            catalogSection
            if privateSessionModel == nil, showSpecial("apple", ready: PhoneModels.appleAvailable),
               !PhoneModels.appleAvailable && selectedID != "apple" { appleCard }
            if PhoneModels.isReady("imported") && showSpecial("imported", ready: true) {
                importSection
            }
            otherInstalledModels
            extraModelsLink
            if !PhoneModels.isReady("imported") || !showSpecial("imported", ready: true) || (onSelection == nil && allowsImageDownloads) {
                FadedCard(size: .compact) {
                    DisclosureGroup("Administrér modeller", isExpanded: $manageModels) {
                        VStack(alignment: .leading, spacing: FadedSpacing.m) {
                            if !PhoneModels.isReady("imported") || !showSpecial("imported", ready: true) { importSection }
                            if onSelection == nil && allowsImageDownloads {
                                NavigationLink { PhoneModelServerScreen() } label: {
                                    Label("Del iPhone-modellen på Wi-Fi", systemImage: "network")
                                        .frame(minHeight: 44, alignment: .leading)
                                }
                            }
                        }.padding(.top, FadedSpacing.s)
                    }
                }
            }
        case .images:
            if activeCoreModel != nil || GGUFModelDownloads.shared.pending != nil {
                FadedSecondaryButton("Se teksthentningen", icon: "arrow.down.circle") { page = .models }
                FadedDetailText("Afslut eller stop teksthentningen, før du henter eller afprøver en billedmodel.")
            }
            StudioImageDownloadsView(canStart: !mutationBusy)
        case .storage:
            storageSection
            extraModelsLink
            if storage?.text.isEmpty == true && GGUFPhoneModel.installed.isEmpty {
                FadedEmptyState(icon: "arrow.down.circle", title: "Ingen gemte tekstmodeller",
                                detail: "Hent en model nu, så du kan chatte uden internet.",
                                actionTitle: "Se telefonmodeller") { page = .models }
            }
            imageFilesSection
        case .performance:
            benchmarkSection
        }
    }

    private var phoneAIHero: some View {
        TimelineView(.periodic(from: .now, by: 4)) { _ in
            let effective = shownTextModel
            let installed = PhoneModels.isReady(effective)
            let available = LocalCompute.headroom / 1_048_576
            let required = PhoneModels.minimumMemory(for: effective)
            VStack(alignment: .leading, spacing: 15) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "cpu")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(palette.isDark ? palette.cyan : palette.text)
                        .frame(width: 50, height: 50)
                        .background(palette.cyan.opacity(0.13), in: .rect(cornerRadius: 16))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("AI på din iPhone").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Text(privateSessionModel != nil ? "Vælg en model til Privat chat"
                             : onSelection == nil ? "Én model til chat og agenter" : "Vælg en model til denne opgave")
                            .font(.subheadline).foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(selectionLabel).font(.caption).foregroundStyle(palette.secondary)
                    Text(PhoneModels.textModelName(selectedID)).font(.headline)
                    if effective != selectedID {
                        Text("Midlertidigt i brug: \(PhoneModels.textModelName(effective)) · lavt batteri")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                    readinessBadge(id: effective, installed: installed)
                }
                if typeSize.isAccessibilitySize {
                    VStack(spacing: 8) {
                        ramMetric(available: available, required: installed ? required : nil)
                        diskMetric
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        ramMetric(available: available, required: installed ? required : nil)
                        diskMetric
                    }
                }
                if installed && required > available {
                    Text("Vælg en lettere model eller frigiv RAM under Ressourcer. Dine downloads beholdes.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                if installed {
                    Button("Se ressourcer", systemImage: "gauge.with.dots.needle.67percent") { page = .performance }
                        .font(.subheadline).frame(minHeight: 44, alignment: .leading)
                }
                if !installed {
                    Text("Vælg eller hent en tekstmodel nedenfor. Når den er klar, kan den bruges uden net.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: FadedRadius.hero).fill(palette.card)
                RoundedRectangle(cornerRadius: FadedRadius.hero)
                    .fill(LinearGradient(colors: [palette.cyan.opacity(0.16), palette.card.opacity(0.3), FadedBrand.blue.opacity(0.08)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                RoundedRectangle(cornerRadius: FadedRadius.hero).strokeBorder(palette.cyan.opacity(0.28))
            }
        }
    }

    private func ramMetric(available: UInt64, required: UInt64?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("RAM lige nu", systemImage: "memorychip").font(.caption.weight(.semibold))
            Text("\(available) MiB fri").font(.subheadline.monospacedDigit().weight(.medium))
            if let required {
                Text("Modellen kræver ca. \(required) MiB").font(.caption2).foregroundStyle(palette.secondary)
            }
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.raised.opacity(0.72), in: .rect(cornerRadius: 12))
            .accessibilityElement(children: .combine)
    }

    private var diskMetric: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("Lager til modeller", systemImage: "internaldrive").font(.caption.weight(.semibold))
            Text(storage.map { ModelDiskStorage.gigabytes($0.total) } ?? "Måler…")
                .font(.subheadline.monospacedDigit().weight(.medium))
            Text("Gemte modeller og LoRA").font(.caption2).foregroundStyle(palette.secondary)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.raised.opacity(0.72), in: .rect(cornerRadius: 12))
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var transferStatus: some View {
        if GGUFModelDownloads.shared.pending != nil {
            FadedCard(accent: palette.cyan) {
                VStack(alignment: .leading, spacing: 8) {
                    FadedSectionLabel("Modelhentning")
                    GGUFTransferStatus()
                }
            }
        }
        if let model = activeCoreModel {
            let direct = PhoneModelDownloads.shared.directModelID == model
            FadedCard(accent: palette.cyan) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(PhoneModels.textModelName(model), systemImage: "arrow.down.circle")
                        .font(.headline)
                    if direct || (downloader.isDownloading && downloader.downloadingModelId == model) {
                        downloadProgress(direct: direct)
                    } else {
                        ProgressView("Klargør hentning…")
                        Button("Annuller hentning", systemImage: "xmark.circle") { PhoneModelDownloads.shared.cancel() }
                            .frame(minHeight: 44)
                    }
                }
            }
        }
    }

    private func readinessBadge(id: String, installed: Bool) -> FadedBadge {
        guard installed else {
            return FadedBadge(id == "apple" ? "Apple-modellen er utilgængelig" : "Modelfiler mangler", tone: .info)
        }
        let needed = PhoneModels.minimumMemory(for: id)
        if LocalCompute.isRunning { return FadedBadge("En AI-opgave kører", tone: .info) }
        if !LocalComputeQueue.fits(requiredMiB: needed, availableBytes: LocalCompute.headroom) {
            return FadedBadge("For lidt RAM lige nu", tone: .warning)
        }
        return FadedBadge("Klar ved denne måling", tone: .success)
    }

    private func liveReadinessBadge(id: String, installed: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: 4)) { _ in readinessBadge(id: id, installed: installed) }
    }

    private var ggufSelection: (@MainActor (String) -> Void)? {
        guard onSelection != nil else { return nil }
        return { id in self.select(id) }
    }

    private var extraModelsLink: some View {
        NavigationLink {
            GGUFModelsView(privateSessionModel: privateSessionModel, onSelection: ggufSelection)
        } label: {
            Label("Find eller importér flere modeller", systemImage: "magnifyingglass")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(FadedButtonStyle(kind: .secondary))
        .disabled(working)
    }

    @ViewBuilder private var sharedDolphinCard: some View {
        if DolphinPhoneRuntime.isInstalled {
            FadedCard(accent: selectedID == DolphinPhoneRuntime.modelID ? palette.cyan : nil) {
                VStack(alignment: .leading, spacing: 10) {
                    modelHeader(DolphinPhoneRuntime.modelName, icon: "cpu", id: DolphinPhoneRuntime.modelID, ready: true)
                    liveReadinessBadge(id: DolphinPhoneRuntime.modelID, installed: true)
                    FadedDetailText("Den hentede model kan deles mellem almindelig chat, agenter og Privat chat.")
                    if selectedID != DolphinPhoneRuntime.modelID || onSelection != nil {
                        FadedSecondaryButton(selectionTitle, icon: "checkmark") { select(DolphinPhoneRuntime.modelID) }
                    }
                }
            }
        }
    }
    private var pagePicker: some View {
        Picker("Sektion", selection: $page) {
            ForEach(Page.allCases.filter { allowsImageDownloads || $0 != .images }, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private var catalogFilterPicker: some View {
        let picker = Picker("Vis modeller", selection: $catalogFilter) {
            ForEach(CatalogFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        return Group {
            if typeSize.isAccessibilitySize { picker.pickerStyle(.menu) }
            else { picker.pickerStyle(.segmented) }
        }.accessibilityLabel("Vis modeller")
    }

    private func showSpecial(_ id: String, ready: Bool) -> Bool {
        switch catalogFilter {
        case .all: true
        case .installed: ready
        case .favorites: favorites.contains(id)
        }
    }

    @ViewBuilder private var otherInstalledModels: some View {
        let bundledIDs = Set(PhoneModels.catalog.map(\.selectionID))
        let otherModels = GGUFPhoneModel.installed.filter { !bundledIDs.contains($0.id) && showSpecial($0.id, ready: true) }
        if !otherModels.isEmpty {
            FadedCard(size: .compact) {
                VStack(alignment: .leading, spacing: 6) {
                    FadedSectionLabel("Andre hentede modeller")
                    ForEach(otherModels) { model in
                        Button { select(model.id) } label: {
                            Label(model.name, systemImage: selectedID == model.id ? "checkmark.circle.fill" : "cpu")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(selectedID == model.id ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var selectionTitle: String { onSelection == nil ? "Sæt som standard" : "Brug her" }

    private var appleCard: some View {
        let ready = PhoneModels.appleAvailable
        return FadedCard(accent: selectedID == "apple" ? palette.cyan : nil) {
            VStack(alignment: .leading, spacing: 10) {
                modelHeader("Apple Foundation Models", icon: "sparkles", id: "apple", ready: ready)
                liveReadinessBadge(id: "apple", installed: ready)
                if !ready {
                    Text("Kræver iOS 26 og en aktiv, kompatibel Apple Intelligence-model.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                if ready && (selectedID != "apple" || onSelection != nil) {
                    FadedSecondaryButton(selectionTitle, icon: "checkmark") { select("apple") }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var storageSection: some View {
        FadedCard(accent: palette.cyan) {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Lagerplads")
                if let storage {
                    Text("Modeller og LoRA: \(ModelDiskStorage.gigabytes(storage.total))").font(.headline)
                    if let used = storage.used, let capacity = storage.capacity, capacity > 0 {
                        FadedProgress(value: Double(used) / Double(capacity))
                        Text("\(ModelDiskStorage.gigabytes(max(0, capacity - used))) ledig af \(ModelDiskStorage.gigabytes(capacity)).")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                } else {
                    LoadingSkeleton(label: "Måler modelplads…")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var catalogSection: some View {
        let entries = orderedCatalog
        let showEmpty = catalogFilter != .all && entries.isEmpty
            && !(PhoneModels.isReady("imported") && showSpecial("imported", ready: true))
            && !(privateSessionModel == nil && showSpecial("apple", ready: PhoneModels.appleAvailable))
            && !(DolphinPhoneRuntime.isInstalled && showSpecial(DolphinPhoneRuntime.modelID, ready: true))
            && !GGUFPhoneModel.installed.contains(where: { showSpecial($0.id, ready: true) })
        return VStack(alignment: .leading, spacing: 10) {
            if catalogFilter == .all {
                FadedSectionHeader("Tekstmodeller", detail: "Hent en model én gang og brug den på tværs af chat og agenter.")
            } else if showEmpty {
                FadedEmptyState(icon: catalogFilter == .favorites ? "star" : "arrow.down.circle",
                    title: catalogFilter == .favorites ? "Ingen favoritter" : "Ingen hentede tekstmodeller",
                    detail: catalogFilter == .favorites ? "Brug stjernen ved en model for at finde den hurtigt." : "Hent en model til offline chat.",
                    actionTitle: "Se alle modeller") { catalogFilter = .all }
            }
            if let restored = PhoneModelDownloads.shared.restorationNotice { FadedDetailText(restored) }
            ForEach(entries) { entry in catalogRow(entry) }
        }
    }

    @ViewBuilder private func catalogRow(_ entry: PhoneModels.Entry) -> some View {
        if entry.packageFormat == .gguf {
            GGUFModelsView(featured: entry, canStart: !mutationBusy, showsModelLink: allowsImageDownloads,
                           showsTransfer: false, privateSessionModel: privateSessionModel, onSelection: ggufSelection)
        } else {
            modelCard(entry)
        }
    }

    private func modelCard(_ entry: PhoneModels.Entry) -> some View {
        let direct = PhoneModelDownloads.shared.directModelID == entry.id
        let downloading = direct || (downloader.downloadingModelId == entry.id && downloader.isDownloading)
        let preparing = !downloading && (requestedDownloadID == entry.id || PhoneModelDownloads.shared.preparingModelID == entry.id)
        let supported = PhoneModels.supportsLocalInference(entry.id)
        let ready = PhoneModels.isReady(entry.id)
        let onDisk = storage?.text[entry.id]
        let paused = downloading && !direct && downloader.isPaused
        let status = paused ? FadedBadge("På pause", tone: .warning) : catalogStatus(downloading, preparing, supported, onDisk != nil)
        return FadedCard(accent: selectedID == entry.id && ready ? palette.cyan : nil) {
            VStack(alignment: .leading, spacing: 10) {
                modelHeader(entry.name, icon: "cpu", id: entry.id, ready: ready)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        if ready { liveReadinessBadge(id: entry.id, installed: true) }
                        else { status }
                        if !ready && entry.recommendsPC { FadedBadge("Stor hentning", tone: .info) }
                    }
                    VStack(alignment: .leading) {
                        if ready { liveReadinessBadge(id: entry.id, installed: true) }
                        else { status }
                        if !ready && entry.recommendsPC { FadedBadge("Stor hentning", tone: .info) }
                    }
                }
                Text("Bedst til: \(entry.bestFor)").font(.subheadline)
                if ready {
                    Text("\(entry.packageFormat.rawValue) · ca. \(PhoneModels.minimumMemory(for: entry.id)) MiB RAM")
                        .font(.caption).foregroundStyle(palette.secondary)
                } else {
                    Text("\(entry.packageFormat.rawValue) · ca. \(ModelDiskStorage.gigabytes(entry.estimatedDownloadBytes)) at hente")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                if downloading || preparing {
                    FadedDetailText("Se hentningen øverst.")
                } else if let reason = entry.unavailableReason {
                    FadedDetailText(reason)
                } else if ready && (selectedID != entry.id || onSelection != nil) {
                    FadedSecondaryButton(selectionTitle, icon: "checkmark") { select(entry.id) }
                } else if !ready, supported {
                    let resumable = QwenPhoneRuntime.Variant(modelID: entry.id) != nil
                    let action = onDisk == nil ? "Hent modellen" : (resumable ? "Hent manglende filer" : "Reparér modellen")
                    FadedSecondaryButton(action, icon: "arrow.down.circle") {
                        if entry.downloadBudget().remaining > PhoneModels.Entry.largeDownloadBytes { downloadConfirmation = entry }
                        else { download(entry) }
                    }.disabled(mutationBusy)
                }
                if onDisk != nil || (allowsImageDownloads && entry.modelCardURL != nil) {
                    DisclosureGroup("Modelinfo og lager") {
                        VStack(alignment: .leading, spacing: 6) {
                            FadedDetailText(entry.description)
                            if let bytes = onDisk { storageActions(entry.name, id: entry.id, bytes: bytes) }
                            if allowsImageDownloads, let source = entry.modelCardURL {
                                Link("Modelkort på Hugging Face", destination: source)
                                    .font(.footnote).frame(minHeight: 44, alignment: .leading)
                            }
                        }.padding(.top, 6)
                    }.font(.subheadline)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func catalogStatus(_ downloading: Bool, _ preparing: Bool, _ supported: Bool, _ partial: Bool) -> FadedBadge {
        if downloading { return FadedBadge("Henter", tone: .info) }
        if preparing { return FadedBadge("Klargør", tone: .info) }
        if !supported { return FadedBadge("Utilgængelig", tone: .warning) }
        if partial { return FadedBadge("Ufuldstændig", tone: .warning) }
        return FadedBadge("Ikke hentet", tone: .info)
    }

    private func downloadProgress(direct: Bool) -> some View {
        let progress = min(1, max(0, direct ? PhoneModelDownloads.shared.directProgress : downloader.progress))
        return VStack(alignment: .leading, spacing: 8) {
            FadedProgress(value: progress)
                .accessibilityLabel("Hentning")
                .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
            Text((!direct && downloader.isPaused ? "På pause · " : "Henter modellen · ") + progress.formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
            Text(direct ? "Hold appen åben. Færdige filer genbruges, hvis du afbryder." :
                    downloader.isPaused ? "Fortsæt hentningen, eller annuller for at hente en anden model." :
                    "Download fortsætter normalt i baggrunden, når iOS tillader det.")
                .font(.caption).foregroundStyle(palette.secondary)
            if !direct && downloader.isPaused {
                FadedSecondaryButton("Fortsæt download", icon: "play.fill") { downloader.resumeDownload() }
            }
            FadedSecondaryButton("Annuller download", icon: "xmark", role: .destructive) {
                PhoneModelDownloads.shared.cancel()
                storageRevision += 1
            }
        }
    }

    private func modelHeader(_ title: String, icon: String, id: String, ready: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(palette.cyan)
                .frame(width: 40, height: 40).background(palette.raised, in: .rect(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if selectedID == id && ready {
                    Label(selectionLabel, systemImage: "checkmark.circle.fill").font(.caption)
                        .foregroundStyle(palette.isDark ? palette.lime : palette.text)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            favoriteButton(id)
        }
    }

    private func modelStatus(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(palette.isDark ? color : palette.text)
        }
        .padding(.horizontal, 8).padding(.vertical, 4).background(palette.raised, in: .capsule)
    }

    private func storageActions(_ name: String, id: String, bytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("På telefonen: \(ModelDiskStorage.gigabytes(bytes))").font(.caption).foregroundStyle(palette.secondary)
            FadedSecondaryButton("Slet model", icon: "trash", role: .destructive) {
                deleteTarget = .text(id: id, name: name)
            }.disabled(mutationBusy).accessibilityLabel("Slet \(name)")
        }
    }

    private var importSection: some View {
        let installed = PhoneModels.isReady("imported")
        let hasFiles = FileManager.default.fileExists(atPath: PhoneModels.importedFolder.path)
        return FadedCard(accent: selectedID == "imported" && installed ? palette.cyan : nil) {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Importér fra Filer")
                Text("Gem modellen via AirDrop eller en filserver i Filer. Pak ZIP-filen ud, og vælg hele Core ML-modelmappen.")
                    .font(.caption).foregroundStyle(palette.secondary)
                FadedPrimaryButton("Vælg modelmappe", icon: "folder") { importing = true }.disabled(mutationBusy)
                if working { ProgressView("Arbejder…") }
                if hasFiles {
                    modelHeader("Importeret model", icon: "tray.and.arrow.down", id: "imported", ready: installed)
                    if installed { liveReadinessBadge(id: "imported", installed: true) }
                    else { modelStatus("Ufuldstændig eller inkompatibel", color: palette.secondary) }
                    if installed && (selectedID != "imported" || onSelection != nil) {
                        FadedSecondaryButton(selectionTitle, icon: "checkmark") { select("imported") }
                    }
                    if let bytes = storage?.text["imported"] {
                        storageActions("Importeret model", id: "imported", bytes: bytes)
                    } else {
                        FadedSecondaryButton("Slet importeret model", icon: "trash", role: .destructive) {
                            deleteTarget = .text(id: "imported", name: "Importeret model")
                        }.disabled(mutationBusy)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var imageFilesSection: some View {
        if let files = storage?.files, !files.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Billedmodelfiler og LoRA")
                Text("Billedmodeller kan dele filer. Når du sletter en delt fil, kan den skulle hentes igen for andre modeller.")
                    .font(.caption).foregroundStyle(palette.secondary)
                ForEach(files, content: imageFileCard)
            }
        }
    }

    private func imageFileCard(_ file: ModelDiskStorage.Item) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                Label(file.name, systemImage: "photo.on.rectangle").font(.headline)
                Text("\(file.kind) · \(ModelDiskStorage.gigabytes(file.bytes))").font(.caption).foregroundStyle(palette.secondary)
                FadedSecondaryButton("Slet fil", icon: "trash", role: .destructive) { deleteTarget = .image(file) }
                    .accessibilityLabel("Slet \(file.name)").disabled(mutationBusy)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var benchmarkSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            PhoneResourceStatusView(selectedModel: shownTextModel)
            benchmarkCard
            FadedCard {
                VStack(alignment: .leading, spacing: 8) {
                    FadedSectionLabel("Batteri")
                    Toggle("Skift automatisk til lille model ved under 20 % batteri", isOn: $liteBattery)
                    if liteBattery && PhoneModels.installedDirectory(ModelDownloader.ModelInfo.lfm2_5_350m.id) == nil {
                        Text("Hent LFM2.5 350M for at bruge batteritilstanden.")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var benchmarkCard: some View {
        let available = benchmarkModels
        let id = benchmarkModelID
        return VStack(alignment: .leading, spacing: 12) {
            FadedSectionHeader("Hastighedstest", detail: "Hver model får samme korte opgave på engelsk. Tiden inkluderer indlæsning.")
            if !available.isEmpty {
                Picker("Model til testen", selection: Binding(
                    get: { benchmarkModelID ?? "" },
                    set: { benchmarkChoice = $0 }
                )) {
                    ForEach(available) { model in Text(model.name).tag(model.id) }
                }
                .disabled(benchmarkBusy)
            }
            if benchmarkRun.isRunning {
                FadedSecondaryButton("Stop måling", icon: "stop.fill") { benchmarkRun.stop() }
            } else {
                FadedPrimaryButton("Start hastighedstest", icon: "speedometer", action: benchmark)
                    .disabled(benchmarkBusy || id == nil)
            }
            if id == nil {
                Text("Hent en tekstmodel, eller slå Apple Intelligence til, før du kører testen.")
                    .font(.caption).foregroundStyle(palette.secondary)
                Button("Se telefonmodeller", systemImage: "iphone") { page = .models }.frame(minHeight: 44)
            }
            if benchmarkRun.modelID == id, let benchmarkNotice = benchmarkRun.notice {
                Text(benchmarkNotice).font(.caption).foregroundStyle(palette.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if benchmarkRun.modelID == id, let benchmarkResult = benchmarkRun.result {
                Text(benchmarkResult).font(.system(.headline, design: .monospaced)).foregroundStyle(palette.text)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(FadedSpacing.edge)
        .background(LinearGradient(colors: [palette.lime.opacity(0.19), palette.card, palette.purple.opacity(0.15)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(palette.lime.opacity(0.28)) }
    }

    private var benchmarkModels: [BenchmarkModel] {
        PhoneModels.textOptions.filter { (privateSessionModel == nil || $0.id != "apple") && PhoneModels.isReady($0.id) }
            .map { BenchmarkModel(id: $0.id, name: $0.name) }
    }

    private var benchmarkModelID: String? {
        let ids = benchmarkModels.map(\.id)
        if let benchmarkChoice, ids.contains(benchmarkChoice) { return benchmarkChoice }
        return ids.contains(selectedID) ? selectedID : ids.first
    }

    private var benchmarkBusy: Bool {
        working || importing || benchmarkRun.isRunning
    }
    private func select(_ id: String) {
        let choice = PhoneModels.selectionID(for: id)
        guard (privateSessionModel == nil || choice != "apple"), PhoneModels.isReady(choice) else { return }
        if let onSelection { onSelection(choice) }
        else { selected = choice }
    }

    private func favoriteButton(_ id: String) -> some View {
        Button {
            var updated = favorites
            if !updated.insert(id).inserted { updated.remove(id) }
            favoriteModels = updated.sorted().joined(separator: "|")
        } label: {
            Image(systemName: favorites.contains(id) ? "star.fill" : "star").frame(minWidth: 44, minHeight: 44)
        }.buttonStyle(.borderless)
         .accessibilityLabel(favorites.contains(id) ? "Fjern favoritmodel" : "Gør til favoritmodel")
    }

    private func download(_ entry: PhoneModels.Entry) {
        guard let model = entry.model, PhoneModels.supportsLocalInference(model.id), !mutationBusy,
              !PhoneModels.isReady(model.id) else { return }
        let budget = entry.downloadBudget()
        guard PhoneModels.hasDownloadSpace(bytes: budget.free) else {
            notice = "Du skal bruge ca. \(ByteCountFormatter.string(fromByteCount: budget.free, countStyle: .file)) ledig plads til de resterende filer og installationen."
            return
        }
        requestedDownloadID = model.id
        notice = nil
        downloadSuccess = nil
        Task {
            defer { requestedDownloadID = nil; storageRevision += 1 }
            do {
                try await PhoneModelDownloads.shared.download(model)
                downloadSuccess = "\(entry.name) er hentet. Du kan vælge den nu."
            } catch is CancellationError { AppDiagnostics.record(CancellationError()); notice = "Download annulleret." }
            catch { AppDiagnostics.record(error); notice = PhoneModelDownloads.failureMessage(for: error) }
        }
    }

    private func importModel(_ url: URL) {
        working = true
        notice = nil
        Task {
            defer { working = false; storageRevision += 1 }
            do {
                try await LocalCompute.run(minimumMiB: 0) {
                    try await Task.detached(priority: .userInitiated) { try PhoneModels.importFolder(url) }.value
                }
                select("imported")
                notice = "Modellen er importeret og valgt."
            } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
                AppDiagnostics.record(error)
                notice = "Der er ikke nok ledig plads til at importere modellen."
            } catch {
                AppDiagnostics.record(error)
                notice = "Importen mislykkedes. Vælg en udpakket Core ML-modelmappe med konfiguration og tokenizer."
            }
        }
    }

    private func refreshStorage() async {
        let folders = PhoneModels.modelFoldersOnDisk()
        let roots = ModelDiskStorage.allowedImageRoots(MediaGenerationEnvironment.default.externalUrls)
        let snapshot = await Task.detached(priority: .utility) { ModelDiskStorage.scan(textFolders: folders, imageRoots: roots) }.value
        if !Task.isCancelled { storage = snapshot }
    }

    private func remove(_ target: DeleteTarget) {
        guard !mutationBusy else { return }
        working = true
        notice = nil
        Task {
            defer { working = false; storageRevision += 1 }
            do {
                try await LocalCompute.run(minimumMiB: 0) {
                    switch target {
                    case .text(let id, _):
                        if id == "imported" {
                            try FileManager.default.removeItem(at: PhoneModels.importedFolder)
                        } else if let model = PhoneModels.catalog.first(where: { $0.id == id })?.model {
                            try downloader.delete(model)
                        }
                        if selected == id { selected = "apple" }
                    case .image(let file):
                        try ModelDiskStorage.delete(file, within: ModelDiskStorage.allowedImageRoots(MediaGenerationEnvironment.default.externalUrls))
                    }
                }
                notice = "Modelfilen er slettet."
            } catch LocalComputeError.busy { AppDiagnostics.record(LocalComputeError.busy); notice = "Vent til den lokale AI-opgave er færdig." }
            catch { AppDiagnostics.record(error); notice = "Modelfilen kunne ikke slettes." }
        }
    }

    private func benchmark() {
        guard !benchmarkBusy, let id = benchmarkModelID else { return }
        benchmarkChoice = id
        benchmarkRun.start(modelID: id)
    }
}
