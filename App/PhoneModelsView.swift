// Model selection, storage and benchmarks in Settings.
import CoreMLLLM
import Foundation
import MediaGenerationKit
import SwiftUI
import UniformTypeIdentifiers

struct PhoneModelsView: View {
    let allowsImageDownloads: Bool
    let onSelection: ((String) -> Void)?
    init(allowsImageDownloads: Bool = true, initialImages: Bool = false, onSelection: ((String) -> Void)? = nil) {
        self.allowsImageDownloads = allowsImageDownloads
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
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Page: String, CaseIterable {
        case models = "Modeller"
        case images = "Billeder"
        case storage = "Lagerplads"
        case performance = "Hastighed"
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
    private var favorites: Set<String> { Set(favoriteModels.split(separator: "|").map(String.init)) }
    private var orderedCatalog: [PhoneModels.Entry] {
        let coreModel = requestedDownloadID ?? PhoneModelDownloads.shared.preparingModelID ?? (downloader.isDownloading ? downloader.downloadingModelId : nil)
        let catalog = PhoneModels.catalog
        let activeGGUF = GGUFModelDownloads.shared.pending?.file.catalogFolder.map { GGUFPhoneModel.prefix + $0.uuidString.lowercased() }
        let active = catalog.first(where: { $0.selectionID == activeGGUF })?.id ?? coreModel
        let others = catalog.filter { $0.id != active }
        return catalog.filter { $0.id == active } + others.filter { favorites.contains($0.selectionID) } + others.filter { !favorites.contains($0.selectionID) }
    }
    var body: some View {
        NavigationStack { modelDialogs }
    }

    private var modelList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: FadedSpacing.section) {
                if typeSize.isAccessibilitySize { pagePicker.pickerStyle(.menu) }
                else { pagePicker.pickerStyle(.segmented) }
                if let notice { FadedDetailText(notice).accessibilityAddTraits(.updatesFrequently) }
                modelPage
            }
            .padding(16).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .tint(palette.isDark ? palette.lime : palette.text)
        .navigationTitle("Lokale modeller")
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
            if allowsImageDownloads, let image = StudioImageDownloads.shared.activeModel {
                FadedSecondaryButton("Vis billedhentning · \(image.title)", icon: "photo") { page = .images }
            }
            FadedDetailText("Hent én gang. De samme modelfiler bruges i chat, af agenterne og i deres arbejdsrum. Hver agent beholder sine egne instruktioner og filer.")
            DisclosureGroup("Kan den valgte model køre lige nu?") { PhoneResourceStatusView(selectedModel: selected) }
            sharedDolphinCard
            catalogSection
            extraModelsLink
            NavigationLink("Del iPhone-modellen på Wi-Fi") { PhoneModelServerScreen() }
            appleCard
            favoriteSection
            importSection
        case .images:
            StudioImageDownloadsView(canStart: !working && !benchmarkRun.isRunning && StudioImageDownloads.shared.activeModel == nil)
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

    private var extraModelsLink: some View {
        NavigationLink {
            GGUFModelsView()
        } label: {
            Label("Ekstra iPhone-modeller", systemImage: "arrow.down.circle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(FadedButtonStyle(kind: .secondary))
        .disabled(working)
    }

    @ViewBuilder private var sharedDolphinCard: some View {
        if DolphinPhoneRuntime.isInstalled {
            FadedCard(accent: selected == DolphinPhoneRuntime.modelID ? palette.lime : nil) {
                VStack(alignment: .leading, spacing: 10) {
                    FadedSectionLabel(DolphinPhoneRuntime.modelName)
                    FadedBadge("Allerede hentet · klar på tværs af appen", tone: .success)
                    FadedDetailText("Din eksisterende Dolphin-download kan også bruges til almindelig chat og agentopgaver. Den fylder kun én gang på telefonen.")
                    if selected != DolphinPhoneRuntime.modelID {
                        FadedSecondaryButton("Brug modellen", icon: "checkmark") { select(DolphinPhoneRuntime.modelID) }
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

    @ViewBuilder private var favoriteSection: some View {
        let installed = orderedCatalog.filter { favorites.contains($0.id) && PhoneModels.installedDirectory($0.id) != nil }
        let gguf = GGUFPhoneModel.installed.filter { favorites.contains($0.id) }
        let showApple = favorites.contains("apple")
        let showImported = favorites.contains("imported") && PhoneModels.installedDirectory("imported") != nil
        if showApple || showImported || !installed.isEmpty || !gguf.isEmpty {
            FadedCard {
                VStack(alignment: .leading, spacing: 6) {
                    FadedSectionLabel("Favoritter")
                    if showApple { favoriteRow("Apple Foundation Models", id: "apple") }
                    ForEach(installed) { entry in
                        favoriteRow(entry.name, id: entry.id)
                    }
                    if showImported { favoriteRow("Importeret model", id: "imported") }
                    ForEach(gguf) { model in favoriteRow(model.name, id: model.id) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func favoriteRow(_ title: String, id: String) -> some View {
        Button { select(id) } label: {
            Label(title, systemImage: selected == id ? "checkmark.circle.fill" : "circle")
                .frame(minHeight: 44).accessibilityValue(selected == id ? "Valgt" : "Ikke valgt")
        }.buttonStyle(.plain).disabled(!PhoneModels.isReady(id))
    }

    private var appleCard: some View {
        let ready = PhoneModels.appleAvailable
        return FadedCard(accent: selected == "apple" ? palette.lime : nil) {
            VStack(alignment: .leading, spacing: 10) {
                modelHeader("Apple Foundation Models", icon: "sparkles", id: "apple", ready: ready)
                modelStatus(ready ? "Klar" : "Ikke tilgængelig", color: ready ? palette.green : palette.secondary)
                if !ready {
                    Text("Kræver iOS 26 og en aktiv, kompatibel Apple Intelligence-model.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                if ready && selected != "apple" {
                    FadedSecondaryButton("Brug modellen", icon: "checkmark") { select("apple") }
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
        VStack(alignment: .leading, spacing: 10) {
            let supported = PhoneModels.catalog.filter { $0.packageFormat == .gguf || PhoneModels.supportsLocalInference($0.id) }.count
            FadedSectionHeader("Tekstmodeller til iPhone",
                               detail: "\(supported) modeller kan hentes og bruges offline.")
            if let pending = GGUFModelDownloads.shared.pending, pending.file.catalogFolder == nil {
                GGUFTransferStatus()
            } else if let active = requestedDownloadID ?? PhoneModelDownloads.shared.preparingModelID ?? (downloader.isDownloading ? downloader.downloadingModelId : nil) {
                FadedDetailText("Hentningen af \(PhoneModels.textModelName(active)) ligger øverst. Du kan stoppe den dér og hente en anden model.")
            }
            if let restored = PhoneModelDownloads.shared.restorationNotice { FadedDetailText(restored) }
            ForEach(orderedCatalog) { entry in
                if entry.packageFormat == .gguf {
                    GGUFModelsView(featured: entry, canStart: !textDownloadBusy, showsModelLink: allowsImageDownloads)
                } else { modelCard(entry) }
            }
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
        let status = paused ? FadedBadge("På pause", tone: .warning) : catalogStatus(downloading, preparing, ready, supported, onDisk != nil)
        return FadedCard(accent: selected == entry.id && ready ? palette.lime : nil) {
            VStack(alignment: .leading, spacing: 10) {
                modelHeader(entry.name, icon: "cpu", id: entry.id, ready: ready)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        status
                        if entry.recommendsPC { FadedBadge("PC anbefales", tone: .warning) }
                    }
                    VStack(alignment: .leading) {
                        status
                        if entry.recommendsPC { FadedBadge("PC anbefales", tone: .warning) }
                    }
                }
                FadedDetailText("\(entry.packageFormat.rawValue) · ca. \(ModelDiskStorage.gigabytes(entry.estimatedDownloadBytes)) at hente.\n\(entry.description)")
                Text("Bedst til: \(entry.bestFor)").font(.subheadline)
                if downloading {
                    downloadProgress(direct: direct)
                } else if preparing {
                    ProgressView("Klargør download…")
                    FadedSecondaryButton("Annuller download", icon: "xmark", role: .destructive) { PhoneModelDownloads.shared.cancel() }
                } else if let reason = entry.unavailableReason {
                    FadedDetailText(reason)
                } else if ready && selected != entry.id {
                    FadedSecondaryButton("Brug modellen", icon: "checkmark") { select(entry.id) }
                } else if !ready, supported {
                    let action = onDisk == nil ? "Hent og vælg" : (entry.id == QwenPhoneRuntime.Variant.vision.modelID ? "Fortsæt hentning" : "Reparér og vælg")
                    FadedSecondaryButton(action, icon: "arrow.down.circle") {
                        if entry.downloadBudget().remaining > PhoneModels.Entry.largeDownloadBytes { downloadConfirmation = entry }
                        else { download(entry) }
                    }.disabled(textDownloadBusy)
                }
                if let bytes = onDisk {
                    storageActions(entry.name, id: entry.id, bytes: bytes)
                }
                if allowsImageDownloads, let source = entry.modelCardURL {
                    Link("Modelkort på Hugging Face", destination: source)
                        .font(.footnote).frame(minHeight: 44, alignment: .leading)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func catalogStatus(_ downloading: Bool, _ preparing: Bool, _ ready: Bool, _ supported: Bool, _ partial: Bool) -> FadedBadge {
        if downloading { return FadedBadge("Henter", tone: .info) }
        if preparing { return FadedBadge("Klargør", tone: .info) }
        if ready { return FadedBadge("Gemt på telefonen", tone: .success) }
        if !supported { return FadedBadge("Utilgængelig", tone: .warning) }
        if partial { return FadedBadge("Ufuldstændig", tone: .warning) }
        return FadedBadge("Ikke hentet", tone: .info)
    }

    private func downloadProgress(direct: Bool) -> some View {
        let progress = min(1, max(0, direct ? PhoneModelDownloads.shared.directProgress : downloader.progress))
        return VStack(alignment: .leading, spacing: 8) {
            FadedProgress(value: progress)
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
                if selected == id && ready {
                    Label("Valgt", systemImage: "checkmark.circle.fill").font(.caption)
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
        return FadedCard(accent: selected == "imported" && installed ? palette.lime : nil) {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Importér fra Filer")
                Text("Gem modellen via AirDrop eller en filserver i Filer. Pak ZIP-filen ud, og vælg hele Core ML-modelmappen.")
                    .font(.caption).foregroundStyle(palette.secondary)
                FadedPrimaryButton("Vælg modelmappe", icon: "folder") { importing = true }.disabled(mutationBusy)
                if working { ProgressView("Arbejder…") }
                if hasFiles {
                    modelHeader("Importeret model", icon: "tray.and.arrow.down", id: "imported", ready: installed)
                    modelStatus(installed ? "Klar" : "Ufuldstændig eller inkompatibel", color: installed ? palette.green : palette.secondary)
                    if installed && selected != "imported" {
                        FadedSecondaryButton("Brug importeret model", icon: "checkmark") { select("imported") }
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
        PhoneModels.textOptions.filter { PhoneModels.isReady($0.id) }
            .map { BenchmarkModel(id: $0.id, name: $0.name) }
    }

    private var benchmarkModelID: String? {
        let ids = benchmarkModels.map(\.id)
        if let benchmarkChoice, ids.contains(benchmarkChoice) { return benchmarkChoice }
        return ids.contains(selected) ? selected : ids.first
    }

    private var benchmarkBusy: Bool {
        working || importing || benchmarkRun.isRunning
    }
    private func select(_ id: String) {
        guard PhoneModels.isReady(id) else { return }
        selected = PhoneModels.selectionID(for: id)
        onSelection?(selected)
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
        guard let model = entry.model, PhoneModels.supportsLocalInference(model.id), !textDownloadBusy else { return }
        if PhoneModels.isReady(model.id) { select(model.id); return }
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
                downloadSuccess = "\(entry.name) er hentet og klar."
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
                selected = "imported"
                onSelection?(selected)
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
