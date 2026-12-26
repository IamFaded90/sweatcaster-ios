import FadedAISpeakerRuntime
import CoreMLLLM
import Foundation
import MediaGenerationKit
import OfflineVideoRuntime
import SwiftUI

// Plan 6, pakke 3 — ét samlet downloadcenter.
//
// Filen tilføjer KUN en ny visning. Alle hentninger, afbrydelser,
// genoptagelser og sletninger går gennem de lag, der allerede findes
// (AgentVoiceDownload, StudioImageDownloads, GGUFModelDownloads,
// PhoneModelDownloads/ModelDownloader, PhoneVideoStudio,
// PhoneSongStudio, MusicLibrary m.fl.). Der er ingen nye datalagre:
// rækkerne nedenfor er øjebliksbilleder bygget af lagenes egne
// tilstande, hver gang visningen tegnes.
//
// Ærlighedsregler, som komponenten håndhæver:
// - "Fortsæt" (ægte genoptagelse) vises kun, hvor laget har en reel
//   resume-funktion: GGUFModelDownloads.resume(),
//   StudioImageDownloads.resume() og ModelDownloader.resumeDownload().
//   Andre steder genbruger et nyt "Hent"-tryk de færdige filer, og
//   knappen hedder derfor "Fortsæt hentning" som i de eksisterende
//   visninger — det er ikke en resume-API.
// - Delte grundfiler beskyttes: hvor et lager melder filer som delte
//   (PhoneVideoModelStorage.Inventory.retained), erstattes
//   slet-knappen af årsagen på dansk, eller dialogen oplyser, hvad
//   der bevares.
// - Eksterne/systemstyrede filer (Apples model, løse filer i den
//   delte billedmappe) får ingen slet-handling.
// - Størrelsen står altid på rækken og igen i slettedialogen, FØR
//   der slettes. Hvor laget ikke oplyser en størrelse, står det
//   direkte i stedet for et gæt.

// MARK: - Fælles rækkemodel

/// Én række i downloadcenteret. Alle familier bruger samme model og
/// samme visningskomponent (`Plan6DownloadRow`); kun handlingerne,
/// som de eksisterende lag stiller til rådighed, varierer.
struct Plan6DownloadItem: Identifiable {
    let id: String
    var title: String
    var detail: String = ""
    /// Kendt størrelse i bytes. `nil` betyder: laget oplyser den ikke.
    var sizeBytes: Int64? = nil
    var approximateSize = false
    var sizeNote: String? = nil
    var statusText: String
    var statusTone: FadedStatusTone = .info
    /// Fremdrift 0...1, når laget måler den. `nil` + `isActive` giver
    /// en ubestemt fremdriftsindikator i stedet for et opdigtet tal.
    var progress: Double? = nil
    var isActive = false
    var notice: String? = nil
    /// Fejlteksten skyldes fuldt lager: rækken får en
    /// "Frigør plads"-handling, der peger på oversigten øverst.
    var storageError = false

    var downloadTitle: String? = nil
    var onDownload: (() -> Void)? = nil
    /// Vises, når der ingen hent-knap er, men brugeren skal vide hvorfor.
    var downloadNote: String? = nil
    var cancelTitle: String? = nil
    var onCancel: (() -> Void)? = nil
    var pauseTitle: String? = nil
    var onPause: (() -> Void)? = nil
    /// Kun sat, hvor laget har en ægte genoptagelsesfunktion.
    var resumeTitle: String? = nil
    var onResume: (() -> Void)? = nil
    var onRetry: (() -> Void)? = nil

    var onDelete: (() -> Void)? = nil
    /// Ekstra konsekvens, der vises i slettedialogen (fx berørte agenter).
    var deleteWarning: String? = nil
    /// Sat i stedet for slet-knap: pakken/filerne er beskyttet, og
    /// teksten er årsagen på dansk.
    var protectionReason: String? = nil
    /// Sat i stedet for slet-knap, når der ingen slet-handling må
    /// tilbydes (ekstern fil eller manglende delt slette-API).
    var noDeleteReason: String? = nil

    /// En grundpakke mangler: vises som handlingsanvisning med en
    /// knap, der henter grundpakken først.
    var missingBaseTitle: String? = nil
    var onDownloadBase: (() -> Void)? = nil

    var sizeText: String? {
        guard let sizeBytes else { return nil }
        let text = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        return approximateSize ? "ca. " + text : text
    }
}

struct Plan6DownloadGroupData: Identifiable {
    let id: String
    var title: String
    var detail: String = ""
    var notice: String? = nil
    var items: [Plan6DownloadItem]

    var knownBytes: Int64 { items.compactMap(\.sizeBytes).reduce(0, +) }
    var unknownSizes: Int { items.filter { $0.sizeBytes == nil }.count }
    var summaryText: String {
        var text = items.count == 1 ? "1 pakke" : "\(items.count) pakker"
        if knownBytes > 0 {
            text += " · " + ByteCountFormatter.string(fromByteCount: knownBytes, countStyle: .file)
            if unknownSizes > 0 { text += " kendt plads" }
        }
        if unknownSizes > 0 && knownBytes == 0 { text += " · størrelse ikke oplyst" }
        return text
    }
}

// MARK: - Den ene rækkekomponent

struct Plan6DownloadRow: View {
    let item: Plan6DownloadItem
    let onFreeSpace: () -> Void
    @State private var confirmingDelete = false
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                HStack(alignment: .top, spacing: FadedSpacing.s) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.headline)
                        if !item.detail.isEmpty { FadedDetailText(item.detail) }
                    }
                    Spacer(minLength: 0)
                    FadedBadge(item.statusText, tone: item.statusTone)
                }
                if let size = item.sizeText {
                    Text(item.statusTone == .success ? "På iPhone: \(size)" : "Størrelse: \(size)")
                        .font(.caption).foregroundStyle(palette.secondary)
                } else if let sizeNote = item.sizeNote {
                    Text(sizeNote).font(.caption).foregroundStyle(palette.secondary)
                }
                if item.isActive {
                    if let progress = item.progress {
                        FadedProgress(value: progress)
                        Text("Henter · \(progress.formatted(.percent.precision(.fractionLength(0))))")
                            .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                    } else {
                        ProgressView().accessibilityLabel("Henter \(item.title)")
                        Text("Henter …").font(.caption).foregroundStyle(palette.secondary)
                    }
                }
                if let notice = item.notice {
                    FadedDetailText(notice).accessibilityAddTraits(.updatesFrequently)
                }
                if item.storageError {
                    FadedSecondaryButton("Frigør plads — se hvad der fylder", icon: "internaldrive") { onFreeSpace() }
                }
                if let missingBaseTitle = item.missingBaseTitle, let onDownloadBase = item.onDownloadBase {
                    FadedDetailText("Grundpakken mangler. Hent den først — denne del kan ikke hentes alene.")
                    FadedSecondaryButton(missingBaseTitle, icon: "arrow.down.circle") { onDownloadBase() }
                }
                actions
                if let protection = item.protectionReason {
                    Label(protection, systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let reason = item.noDeleteReason {
                    FadedDetailText(reason)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Slet \(item.title)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Slet fra iPhone", role: .destructive) { item.onDelete?() }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text(deleteMessage)
        }
    }

    private var deleteMessage: String {
        var text = "Sletter "
        if let size = item.sizeText { text += size + " " }
        text += "fra denne iPhone. Du kan hente pakken igen senere."
        if let warning = item.deleteWarning { text += " " + warning }
        return text
    }

    @ViewBuilder private var actions: some View {
        let hasActions = item.onDownload != nil || item.onResume != nil || item.onRetry != nil
            || item.onPause != nil || item.onCancel != nil || item.onDelete != nil
        if hasActions {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                HStack(spacing: FadedSpacing.s) {
                    if let onResume = item.onResume {
                        FadedSecondaryButton(item.resumeTitle ?? "Fortsæt", icon: "play.fill") { onResume() }
                    } else if let onRetry = item.onRetry {
                        FadedSecondaryButton("Prøv igen", icon: "arrow.clockwise") { onRetry() }
                    } else if let onDownload = item.onDownload {
                        FadedSecondaryButton(item.downloadTitle ?? "Hent", icon: "arrow.down.circle") { onDownload() }
                    }
                    if let onPause = item.onPause {
                        FadedSecondaryButton(item.pauseTitle ?? "Pause", icon: "pause.circle") { onPause() }
                    }
                    if let onCancel = item.onCancel {
                        FadedSecondaryButton(item.cancelTitle ?? "Annullér", icon: "xmark.circle") { onCancel() }
                    }
                }
                if item.onDelete != nil, item.protectionReason == nil {
                    FadedSecondaryButton(deleteButtonTitle, icon: "trash", role: .destructive) { confirmingDelete = true }
                        .accessibilityLabel("Slet \(item.title)")
                }
            }
        } else if let note = item.downloadNote {
            FadedDetailText(note)
        }
    }

    private var deleteButtonTitle: String {
        if let size = item.sizeText { return "Slet · \(size)" }
        return "Slet"
    }
}

// MARK: - Gruppe (sammenfoldelig, med antal og samlet plads)

extension FadedModelRegistry.Use {
    var downloadArt: MuseTool {
        switch self {
        case .chat: .feather
        case .voice: .headphones
        case .dictation: .mic
        case .image: .watercolor
        case .video: .camera
        case .song: .turntable
        case .library: .vinyl
        case .storage: .office
        }
    }

    var downloadSymbol: String {
        switch self {
        case .chat: "bubble.left"
        case .voice: "headphones"
        case .dictation: "mic"
        case .image: "photo"
        case .video: "video"
        case .song: "music.mic"
        case .library: "music.note.list"
        case .storage: "internaldrive"
        }
    }
}

private extension Plan6DownloadGroupData {
    var needsAttention: Bool {
        notice != nil || items.contains { $0.isActive || $0.statusTone == .error || $0.storageError || $0.notice != nil }
    }
}

private struct Plan6DownloadGroupView: View {
    let group: Plan6DownloadGroupData
    let isExpanded: Bool
    let onToggle: (Bool) -> Void
    let onFreeSpace: () -> Void

    var body: some View {
        DisclosureGroup(isExpanded: Binding(get: { isExpanded }, set: { onToggle($0) })) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                if let use = FadedModelRegistry.use(for: group.id) {
                    Label(use.destination, systemImage: "arrow.turn.down.right").font(.subheadline)
                }
                if !group.detail.isEmpty { FadedDetailText(group.detail) }
                if let notice = group.notice { FadedDetailText(notice) }
                ForEach(group.items) { item in
                    Plan6DownloadRow(item: item, onFreeSpace: onFreeSpace)
                }
            }.padding(.top, FadedSpacing.s)
        } label: {
            HStack(spacing: 12) {
                if let use = FadedModelRegistry.use(for: group.id), let image = use.downloadArt.artwork {
                    image.resizable().scaledToFill().frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 13)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.title).font(.subheadline.weight(.semibold))
                    Text(group.summaryText).font(.caption).foregroundStyle(.secondary)
                    if !isExpanded {
                        if let notice = group.notice { FadedDetailText(notice) }
                        ForEach(group.items.filter { $0.isActive || $0.statusTone == .error || $0.storageError || $0.notice != nil }) { item in
                            Text(item.title + " · " + (item.notice ?? item.statusText)).font(.caption)
                            if item.isActive, let progress = item.progress { FadedProgress(value: progress) }
                        }
                    }
                }
            }.frame(minHeight: 54)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Downloadcenteret

@MainActor struct Plan6DownloadCenterView: View {
    @State private var selectedUse: FadedModelRegistry.Use?
    private let summaryOnly: Bool
    @State private var openFamily: FadedModelRegistry.Use?
    @State private var showStorageDetails = false
    init(initialUse: FadedModelRegistry.Use? = nil, summaryOnly: Bool = false) {
        self.summaryOnly = summaryOnly
        _selectedUse = State(initialValue: initialUse)
    }
    @ObservedObject private var voices = AgentVoiceDownload.shared
    @ObservedObject private var cloneVoices = ClonedVoiceManager.shared
    @ObservedObject private var videoStudio = PhoneVideoStudio.shared
    @ObservedObject private var songStudio = PhoneSongStudio.shared
    @ObservedObject private var music = MusicLibrary.shared
    @Environment(\.fadedPalette) private var palette

    private var imageDownloads: StudioImageDownloads { .shared }
    private var ggufDownloads: GGUFModelDownloads { .shared }
    private var phoneDownloads: PhoneModelDownloads { .shared }
    private var coreDownloader: ModelDownloader { .shared }

    @State private var storage: ModelDiskStorage.Snapshot?
    @State private var storageRevision = 0
    @State private var expanded: [String: Bool] = [:]
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @State private var cloneBytes: Int64?

    // Tekstmodeller (CoreML): fejl og beskeder pr. model, som i
    // PhoneModelsView (failedDownloadID/notice dér).
    @State private var coreRequestedID: String?
    @State private var coreFailedID: String?
    @State private var coreNotice: [String: String] = [:]

    // Whisper: der findes ingen delt overførselsstyring (install/remove
    // bor i AgentWhisperCapture i chatten). Centeret ejer derfor sine
    // egne opgaver oven på det statiske AgentWhisper.install — samme
    // mønster som GGUFModelsView bruger til import.
    @State private var whisperTasks: [String: Task<Void, Never>] = [:]
    @State private var whisperNotice: [String: String] = [:]
    @State private var whisperStorageError: Set<String> = []
    @State private var whisperRevision = 0

    // Dolphin (delt model): install er en statisk async-funktion uden
    // egen styring; centeret ejer opgaven ligesom OfflineStudioSession.
    @State private var dolphinTask: Task<Void, Never>?
    @State private var dolphinProgress: Double?
    @State private var dolphinNotice: String?

    @ObservedObject private var packDownloads = SwiftletTransfer.shared
    @State private var packNotice: [String: String] = [:]

    var body: some View {
        if summaryOnly {
            inlineModelFamilies
                .sheet(isPresented: $showStorageDetails) { PhoneStorageView() }
                .onAppear { ggufDownloads.activate(); videoStudio.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: SwiftletPack.didChange)) { _ in storageRevision += 1 }
                .task(id: storageRevision) { await refreshStorage() }
        } else {
            centerPage
        }
    }

    private var inlineModelFamilies: some View {
        let families: [FadedModelRegistry.Use] = [.chat, .image, .song, .video]
        let liveGroups = groups
        return VStack(spacing: 0) {
            ForEach(families, id: \.self) { use in
                let matching = liveGroups.filter { FadedModelRegistry.use(for: $0.id) == use }
                let items = matching.flatMap { $0.items }
                let active = items.filter { $0.isActive }
                let installed = items.filter { $0.statusTone == .success }.count
                Button {
                    withAnimation(reduced || calm ? nil : .easeInOut(duration: 0.18)) {
                        openFamily = openFamily == use ? nil : use
                    }
                } label: {
                    HStack(spacing: 14) {
                        if let image = use.downloadArt.artwork {
                            image.resizable().scaledToFill().frame(width: 96, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(use.rawValue).font(.headline)
                            if let first = active.first {
                                Text(active.count == 1 ? first.title : "\(active.count) aktive hentninger")
                                    .font(.caption).lineLimit(1)
                                if active.count == 1, let progress = first.progress, progress.isFinite, (0...1).contains(progress) {
                                    HStack {
                                        ProgressView(value: progress).tint(palette.cyan)
                                        Text("\(Int((progress * 100).rounded(.down))) %").font(.caption.monospacedDigit())
                                    }
                                } else {
                                    ProgressView().controlSize(.small).accessibilityLabel("Henter")
                                }
                            } else {
                                Text(items.isEmpty ? "Ingen pakker fundet" : "\(installed) af \(items.count) på iPhone")
                                    .font(.caption).foregroundStyle(palette.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }.multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").foregroundStyle(palette.cyan)
                            .rotationEffect(.degrees(openFamily == use ? 180 : 0))
                    }.padding(.vertical, 9).contentShape(Rectangle())
                }.buttonStyle(MusePress()).accessibilityHint(openFamily == use ? "Skjul modeller" : "Vis modeller og hentninger her")
                if openFamily == use {
                    ForEach(matching) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(group.title).font(.subheadline.bold())
                            if let notice = group.notice { FadedDetailText(notice) }
                            ForEach(group.items) { item in
                                Plan6DownloadRow(item: item, onFreeSpace: { showStorageDetails = true })
                            }
                        }.padding(.vertical, 10)
                    }
                }
                if use != .video { Divider() }
            }
        }
    }

    private var centerPage: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FadedSpacing.section) {
                    let visible = groups
                    header(visible).id("plan6-plads")
                    categoryChoices
                    if visible.isEmpty { FadedDetailText("Der er ingen pakker i denne kategori endnu.") }
                    ForEach(visible) { group in
                        Plan6DownloadGroupView(group: group,
                            isExpanded: expanded[group.id] ?? (selectedUse != nil || group.needsAttention),
                            onToggle: { expanded[group.id] = $0 },
                            onFreeSpace: { freeSpace(reader) })
                        .padding(12)
                        .fadedGlassSurface(radius: 18, tint: palette.card, border: palette.border)
                    }
                    FadedDetailText("Hentning ændrer ikke dit valg. Vælg modellen i det studie, hvor du vil bruge den.")
                }
                .padding(FadedSpacing.edge)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .navigationTitle("Downloadcenter")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            ggufDownloads.activate()
            videoStudio.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: SwiftletPack.didChange)) { _ in storageRevision += 1 }
        .task(id: storageRevision) { await refreshStorage() }
        .task { await measureCloneModel() }
    }

    private var categoryChoices: some View {
        let count = textSize.isAccessibilitySize ? 1 : (textSize >= .xLarge ? 2 : 4)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(selectedUse?.rawValue ?? "Alle pakker").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if selectedUse != nil {
                    Button("Vis alle") { selectUse(nil) }.frame(minHeight: 44)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: count), spacing: 10) {
                ForEach(FadedModelRegistry.Use.allCases, id: \.self) { use in
                    let active = selectedUse == use
                    Button { selectUse(active ? nil : use) } label: {
                        VStack(spacing: 6) {
                            palette.card.overlay {
                                if let image = use.downloadArt.artwork {
                                    image.resizable().scaledToFill()
                                } else { Image(systemName: use.downloadSymbol) }
                            }
                            .frame(height: count == 4 ? 64 : 84)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(active ? palette.cyan : palette.border, lineWidth: active ? 2 : 1) }
                            .overlay(alignment: .topTrailing) {
                                if active {
                                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(.black, palette.cyan).padding(5)
                                }
                            }.accessibilityHidden(true)
                            Text(use.rawValue).font(.caption.weight(.semibold))
                                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxHeight: .infinity, alignment: .top).contentShape(Rectangle())
                    }.buttonStyle(MusePress()).accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }

    private func selectUse(_ use: FadedModelRegistry.Use?) {
        withAnimation(reduced || calm ? nil : .easeInOut(duration: 0.18)) {
            selectedUse = use
            expanded.removeAll()
        }
    }

    private func freeSpace(_ reader: ScrollViewProxy) {
        selectedUse = nil
        expanded.removeAll()
        storageRevision += 1
        withAnimation(reduced || calm ? nil : .easeInOut(duration: 0.18)) { reader.scrollTo("plan6-plads", anchor: .top) }
    }

    // MARK: Oversigt over plads (mål med lagets eget lager-API)

    private func header(_ visible: [Plan6DownloadGroupData]) -> some View {
        FadedCard(accent: palette.cyan) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                Label("Plads på iPhone", systemImage: "internaldrive").font(.headline)
                if let storage {
                    if let used = storage.used, let capacity = storage.capacity, capacity > 0 {
                        FadedProgress(value: Double(used) / Double(capacity))
                        Text("\(ModelDiskStorage.gigabytes(max(0, capacity - used))) ledig af \(ModelDiskStorage.gigabytes(capacity)) på telefonen.")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                } else {
                    ProgressView("Måler lagerplads …")
                }
                DisclosureGroup("Se størrelser") {
                    VStack(alignment: .leading, spacing: 6) {
                        if let storage { FadedDetailText("Modeller og billedfiler · \(ModelDiskStorage.gigabytes(storage.total))") }
                        let total = visible.reduce(Int64(0)) { $0 + $1.knownBytes }
                        if total > 0 { FadedDetailText("Kendte pakkestørrelser i listen · \(size(total))") }
                        FadedDetailText("Mangler du plads? Åbn en gruppe nedenfor, og slet en pakke, du ikke bruger.")
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func refreshStorage() async {
        let folders = PhoneModels.modelFoldersOnDisk()
        let roots = ModelDiskStorage.allowedImageRoots(MediaGenerationEnvironment.default.externalUrls)
        let snapshot = await Task.detached(priority: .utility) {
            ModelDiskStorage.scan(textFolders: folders, imageRoots: roots)
        }.value
        if !Task.isCancelled { storage = snapshot }
    }

    private func measureCloneModel() async {
        let base = ClonedVoiceManager.base
        let snapshot = await Task.detached(priority: .utility) {
            PhoneStorage.scan(roots: [base])
        }.value
        if !Task.isCancelled, snapshot.files > 0 { cloneBytes = snapshot.total }
    }

    // MARK: Tværgående travlhed

    /// En anden families overførsel er i gang. Flere lag afviser selv
    /// samtidige hentninger; her spejles samme regel som i
    /// GGUFModelsView/PhoneModelsView, så knapper ikke lover noget,
    /// laget alligevel afviser.
    private var foreignTransferActive: Bool {
        coreDownloader.isDownloading || phoneDownloads.preparingModelID != nil
            || ggufDownloads.pending != nil || imageDownloads.activeModel != nil
            || SwiftletPack.importing
    }

    private var groups: [Plan6DownloadGroupData] {
        [danishVoicesGroup, englishVoicesGroup, whisperGroup, textModelsGroup,
         ggufGroup, moeGroup, imageGroup, videoGroup, songGroup, musicGroup,
         importAndSystemGroup].filter {
            !$0.items.isEmpty && (selectedUse == nil || FadedModelRegistry.use(for: $0.id) == selectedUse)
         }
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - Stemmer: danske

    private var danishVoicesGroup: Plan6DownloadGroupData {
        var items: [Plan6DownloadItem] = [supertonicItem]
        let danish = NativeVoicePack.allCases.filter { $0 == .plapre || $0 == .supertonic }
        items += danish.map(nativePackItem)
        items.append(cloneModelItem)
        return Plan6DownloadGroupData(id: "stemmer-da", title: "Danske stemmer",
                                      detail: "Stemmer, der kan læse dansk op på iPhone.",
                                      notice: voices.nativeNotice, items: items)
    }

    private var supertonicItem: Plan6DownloadItem {
        var item = Plan6DownloadItem(id: "stemme-supertonic-original", title: "Supertonic 3 · original",
                                     detail: "10 stemmer · dansk og engelsk.",
                                     sizeBytes: 401_000_000, approximateSize: true,
                                     statusText: "Ikke hentet")
        // VoicePackFiles.total er privat i AgentVoiceDownload.swift;
        // 401 MB er lagets egen angivelse i AgentVoicePackSection.
        if voices.installed {
            item.statusText = "På iPhone"; item.statusTone = .success
        } else if let progress = voices.progress {
            item.statusText = "Henter"; item.statusTone = .info
            item.progress = progress; item.isActive = true
            item.cancelTitle = "Sæt på pause"
            item.onCancel = { voices.cancel() }
        } else if voices.partial {
            item.statusText = "Delvis hentet"; item.statusTone = .warning
            item.downloadTitle = "Fortsæt hentning"
            item.onDownload = { voices.download() }
        } else {
            item.downloadTitle = "Hent 10 stemmer"
            item.onDownload = { voices.download() }
        }
        if (voices.installed || voices.partial), voices.progress == nil {
            item.onDelete = { voices.remove() }
            let affected = AgentVoiceDownload.agentsAffectedBySupertonicRemoval()
            if !affected.isEmpty {
                item.deleteWarning = "Stemmen bruges af \(affected.joined(separator: ", ")). De skal vælge en anden stemme eller hente pakken igen."
            }
        }
        item.notice = voices.message
        item.storageError = voices.message?.contains("Frigør plads") ?? false
        return item
    }

    private func nativePackItem(_ pack: NativeVoicePack) -> Plan6DownloadItem {
        var item = Plan6DownloadItem(id: "stemme-native-" + pack.rawValue,
                                     title: pack.name,
                                     detail: "\(pack.voices.count) stemmer",
                                     sizeBytes: Int64(pack.megabytes) * 1_000_000, approximateSize: true,
                                     statusText: "Ikke hentet")
        if voices.installing == pack {
            item.statusText = "Henter"; item.statusTone = .info
            item.progress = voices.nativeProgress; item.isActive = true
            item.cancelTitle = "Stop hentning"
            item.onCancel = { voices.stopInstall() }
        } else if pack.installed {
            item.statusText = "På iPhone"; item.statusTone = .success
        } else if pack.hasFiles {
            item.statusText = "Delvis hentet"; item.statusTone = .warning
            item.downloadTitle = "Fortsæt hentning"
            item.onDownload = { voices.install(pack) }
        } else {
            item.downloadTitle = "Hent på iPhone"
            item.onDownload = { voices.install(pack) }
        }
        if pack.hasFiles, voices.installing == nil, voices.activePacks[pack] == nil {
            item.onDelete = { voices.remove(pack) }
            let affected = AgentVoiceDownload.agentsAffected(by: pack)
            if !affected.isEmpty {
                item.deleteWarning = "Stemmen bruges af \(affected.joined(separator: ", ")). De skal vælge en anden stemme eller hente pakken igen."
            }
        } else if pack.hasFiles, voices.activePacks[pack] != nil {
            item.protectionReason = "Pakken er i brug til oplæsning lige nu og kan ikke slettes, før oplæsningen er stoppet."
        }
        return item
    }

    private var cloneModelItem: Plan6DownloadItem {
        var item = Plan6DownloadItem(id: "stemme-egen-model", title: "Egen stemme · model",
                                     detail: "Kloningsmodellen bag dine egne stemmer · dansk og engelsk.",
                                     sizeBytes: cloneBytes,
                                     sizeNote: cloneBytes == nil ? "Størrelsen måles, når modellen ligger på telefonen." : nil,
                                     statusText: "Ikke hentet")
        if let progress = cloneVoices.progress {
            item.statusText = "Henter"; item.statusTone = .info
            item.progress = progress; item.isActive = true
            // Slutgennemgang punkt 5 (P5-5): lagets pause() afbryder reelt
            // hentningen (cancel) — knappen hedder derfor "Stop hentning"
            // som i de øvrige familier, ikke "Sæt på pause".
            item.cancelTitle = "Stop hentning"
            item.onCancel = { cloneVoices.pause() }
        } else if cloneVoices.installed {
            item.statusText = "På iPhone"; item.statusTone = .success
        } else if cloneVoices.partial {
            item.statusText = "Delvis hentet"; item.statusTone = .warning
            // Slutgennemgang punkt 5 (P5-5): "Fortsæt" er forbeholdt ægte
            // genoptagelse (filens egen regel) — klonemodellens lag starter
            // forfra, så titlen er "Fortsæt hentning" som hos de øvrige.
            item.downloadTitle = "Fortsæt hentning"
            item.onDownload = { cloneVoices.download() }
        } else {
            item.downloadTitle = "Hent model"
            item.onDownload = { cloneVoices.download() }
        }
        if (cloneVoices.installed || cloneVoices.partial), cloneVoices.progress == nil {
            item.onDelete = { Task { await cloneVoices.removeModel() } }
            item.deleteWarning = "Dine navngivne stemmer bevares; de kan først bruges igen, når modellen hentes på ny."
        }
        item.notice = cloneVoices.notice
        return item
    }

    // MARK: - Stemmer: engelske

    private var englishVoicesGroup: Plan6DownloadGroupData {
        let known: [NativeVoicePack] = [.plapre, .supertonic, .phonon, .pocket]
        let english = NativeVoicePack.allCases.filter { $0 == .phonon || $0 == .pocket || !known.contains($0) }
        return Plan6DownloadGroupData(id: "stemmer-en", title: "Engelske stemmer",
                                      detail: "Stemmer til engelsk oplæsning (USA). Supertonic under Danske stemmer læser også engelsk.",
                                      notice: voices.nativeNotice, items: english.map(nativePackItem))
    }

    // MARK: - Tale til tekst (Whisper)

    private var whisperGroup: Plan6DownloadGroupData {
        Plan6DownloadGroupData(id: "tale-til-tekst", title: "Tale til tekst",
                               detail: "Diktér uden net. Ved næste hentning bruges gemte dele, hvis de er tilgængelige.",
                               items: AgentWhisper.Model.allCases.map(whisperItem))
    }

    private func whisperItem(_ model: AgentWhisper.Model) -> Plan6DownloadItem {
        _ = whisperRevision
        let key = model.rawValue
        var item = Plan6DownloadItem(id: "whisper-" + key,
                                     title: "Whisper · \(model.title)",
                                     detail: model == .danish ? "Dansk model til diktering." : "Flersproget model til diktering.",
                                     sizeBytes: Int64(model.bytes), approximateSize: !model.installed,
                                     statusText: "Ikke hentet")
        if whisperTasks[key] != nil {
            item.statusText = "Henter"; item.statusTone = .info
            item.isActive = true // Laget offentliggør ingen fremdrift.
            item.cancelTitle = "Annullér"
            item.onCancel = { whisperTasks[key]?.cancel() }
        } else if model.installed {
            item.statusText = "På iPhone"; item.statusTone = .success
            item.onDelete = { deleteWhisper(model) }
        } else if AgentWhisper.hasResumeData(for: model) {
            item.statusText = "Afbrudt"; item.statusTone = .warning
            item.downloadTitle = "Fortsæt hentning"
            item.onDownload = { startWhisper(model) }
            if let notice = whisperNotice[key] { item.onRetry = { startWhisper(model) }; item.notice = notice }
        } else {
            item.downloadTitle = "Hent model"
            item.onDownload = { startWhisper(model) }
            if let notice = whisperNotice[key] {
                item.statusText = "Fejlet"; item.statusTone = .error
                item.notice = notice
                item.onRetry = { startWhisper(model) }
            }
        }
        item.storageError = whisperStorageError.contains(key)
        return item
    }

    private func startWhisper(_ model: AgentWhisper.Model) {
        let key = model.rawValue
        guard whisperTasks[key] == nil else { return }
        whisperNotice[key] = nil
        whisperStorageError.remove(key)
        whisperTasks[key] = Task { @MainActor in
            defer { whisperTasks[key] = nil; whisperRevision += 1 }
            do {
                try await AgentWhisper.install(model)
            } catch is CancellationError {
                whisperNotice[key] = "Hentningen blev stoppet. Er der gemt genoptagelsesdata, fortsætter næste hentning derfra."
            } catch let error as APIError {
                if case .storage = error {
                    whisperNotice[key] = "Der er for lidt ledig plads til modellen. Frigør plads, og prøv igen."
                    whisperStorageError.insert(key)
                } else {
                    whisperNotice[key] = "Modellen kunne ikke hentes og kontrolleres. Tjek forbindelsen, og prøv igen."
                }
            } catch {
                whisperNotice[key] = "Modellen kunne ikke hentes. Tjek forbindelsen, og prøv igen."
            }
        }
    }

    private func deleteWhisper(_ model: AgentWhisper.Model) {
        let key = model.rawValue
        do {
            // Samme slettevej som AgentWhisperCapture.removeModel.
            guard !LocalCompute.isRunning else {
                whisperNotice[key] = "Vent til den lokale AI-opgave er færdig, før du sletter modellen."
                return
            }
            try LocalFileStore(root: AgentWhisper.folder).delete(model.file)
            whisperNotice[key] = nil
            whisperRevision += 1
            storageRevision += 1
        } catch {
            whisperNotice[key] = "Modellen kunne ikke slettes. Prøv igen."
        }
    }
}

// MARK: - Tekstmodeller, GGUF, MoE og billeder (samme center, anden halvdel)

extension Plan6DownloadCenterView {
    // MARK: Tekstmodeller (CoreML via PhoneModelDownloads/ModelDownloader)

    private var textModelsGroup: Plan6DownloadGroupData {
        var items = PhoneModels.catalog.filter { $0.model != nil }.map(coreModelItem)
        items.append(dolphinItem)
        return Plan6DownloadGroupData(id: "tekstmodeller", title: "Tekstmodeller",
                                      detail: "Lokale chatmodeller. Du kan sætte hentningen på pause og fortsætte senere.",
                                      notice: phoneDownloads.restorationNotice, items: items)
    }

    private var coreBusy: Bool {
        coreRequestedID != nil || coreDownloader.isDownloading || phoneDownloads.preparingModelID != nil
    }

    private func coreModelItem(_ entry: PhoneModels.Entry) -> Plan6DownloadItem {
        guard let model = entry.model else {
            return Plan6DownloadItem(id: "tekst-" + entry.id, title: entry.name, statusText: "Ikke hentet")
        }
        let ready = PhoneModels.isReady(entry.selectionID)
        let onDisk = storage?.text[entry.id]
        let isActive = coreRequestedID == entry.id || phoneDownloads.preparingModelID == entry.id
            || phoneDownloads.directModelID == entry.id
            || (coreDownloader.downloadingModelId == entry.id && coreDownloader.isDownloading)
        let paused = coreDownloader.downloadingModelId == entry.id && coreDownloader.isPaused && !isActive
        var item = Plan6DownloadItem(id: "tekst-" + entry.id, title: entry.name,
                                     detail: entry.bestFor,
                                     sizeBytes: onDisk ?? entry.estimatedDownloadBytes,
                                     approximateSize: onDisk == nil,
                                     statusText: "Ikke hentet")
        if ready {
            item.statusText = "På iPhone"; item.statusTone = .success
        } else if isActive {
            item.statusText = "Henter"; item.statusTone = .info
            item.isActive = true
            item.progress = phoneDownloads.directModelID == entry.id
                ? phoneDownloads.directProgress : coreDownloader.progress
            item.cancelTitle = "Annullér hentning"
            item.onCancel = { phoneDownloads.cancel() }
        } else if paused {
            item.statusText = "På pause"; item.statusTone = .warning
            item.progress = coreDownloader.progress
            // Ægte genoptagelse: ModelDownloader.resumeDownload().
            item.resumeTitle = "Fortsæt download"
            item.onResume = { coreDownloader.resumeDownload() }
            item.cancelTitle = "Annullér hentning"
            item.onCancel = { phoneDownloads.cancel() }
        } else if coreFailedID == entry.id {
            item.statusText = "Fejlet"; item.statusTone = .error
            item.notice = coreNotice[entry.id]
            item.storageError = coreNotice[entry.id]?.contains("lagerplads") ?? false
            item.onRetry = { startCoreModel(entry) }
        } else if onDisk != nil {
            item.statusText = "Ufuldstændig"; item.statusTone = .warning
            item.downloadTitle = "Hent manglende filer"
            item.onDownload = { startCoreModel(entry) }
        } else {
            item.downloadTitle = "Hent modellen"
            item.onDownload = { startCoreModel(entry) }
        }
        if !ready, item.onDownload != nil, foreignTransferActive, !isActive {
            item.onDownload = nil
            item.downloadNote = "En anden hentning er i gang. Vent, eller stop den først."
        }
        if let bytes = onDisk, bytes > 0, !isActive, coreDownloader.downloadingModelId != entry.id {
            // Sletning bruger lagets egen delete; valg/roller opdateres
            // fortsat i Modelcenteret (se integrationslisten).
            item.onDelete = { deleteCoreModel(entry) }
            item.deleteWarning = "Er modellen valgt som standard eller til en rolle, så vælg en anden i Modelcenteret bagefter."
        }
        if item.statusText == "Ikke hentet", !PhoneModels.hasDownloadSpace(bytes: entry.downloadBudget().free) {
            item.notice = "Kræver ca. \(size(entry.downloadBudget().free)) ledig plads før start."
            item.storageError = true
        }
        return item
    }

    private func startCoreModel(_ entry: PhoneModels.Entry) {
        guard let model = entry.model, !coreBusy else { return }
        guard PhoneModels.hasDownloadSpace(bytes: entry.downloadBudget().free) else {
            coreFailedID = entry.id
            coreNotice[entry.id] = "Du skal bruge ca. \(size(entry.downloadBudget().free)) ledig plads til de resterende filer og installationen. Frigør plads, og prøv igen."
            return
        }
        coreFailedID = nil
        coreNotice[entry.id] = nil
        coreRequestedID = entry.id
        Task { @MainActor in
            defer { coreRequestedID = nil; storageRevision += 1 }
            do {
                try await phoneDownloads.download(model)
                coreNotice[entry.id] = "\(entry.name) er hentet."
            } catch is CancellationError {
                coreNotice[entry.id] = "Download annulleret."
            } catch {
                coreFailedID = entry.id
                coreNotice[entry.id] = PhoneModelDownloads.failureMessage(for: error)
            }
        }
    }

    private func deleteCoreModel(_ entry: PhoneModels.Entry) {
        guard let model = entry.model else { return }
        guard !LocalCompute.isRunning, !coreDownloader.isDownloading else {
            coreNotice[entry.id] = "Vent til den lokale AI-opgave eller hentningen er færdig, før du sletter modellen."
            return
        }
        do {
            try coreDownloader.delete(model)
            coreNotice[entry.id] = "\(entry.name) er slettet fra telefonen."
            storageRevision += 1
        } catch {
            coreNotice[entry.id] = "Modellen kunne ikke slettes. Prøv igen."
        }
    }

    // Dolphin 3.0 3B — delt Core ML-model (Privat studie).
    private var dolphinItem: Plan6DownloadItem {
        var item = Plan6DownloadItem(id: "tekst-dolphin-delt", title: DolphinPhoneRuntime.modelName + " · delt",
                                     detail: "Delt model til Privat studie. Hentning og sletning er DolphinPhoneRuntimes egne funktioner.",
                                     sizeBytes: storage?.text[DolphinPhoneRuntime.modelID] ?? DolphinPhoneRuntime.downloadBytes,
                                     approximateSize: storage?.text[DolphinPhoneRuntime.modelID] == nil,
                                     statusText: "Ikke hentet")
        if DolphinPhoneRuntime.isInstalled {
            item.statusText = "På iPhone"; item.statusTone = .success
        } else if dolphinTask != nil || DolphinPhoneRuntime.isInstalling {
            item.statusText = "Henter"; item.statusTone = .info
            item.isActive = true
            item.progress = dolphinProgress
            if dolphinTask != nil {
                item.cancelTitle = "Annullér"
                item.onCancel = { dolphinTask?.cancel() }
            }
        } else if DolphinPhoneRuntime.hasLocalFiles {
            item.statusText = "Delvis hentet"; item.statusTone = .warning
            item.downloadTitle = "Hent igen"
            item.onDownload = { startDolphin() }
        } else {
            item.downloadTitle = "Hent modellen"
            item.onDownload = { startDolphin() }
        }
        if DolphinPhoneRuntime.hasLocalFiles, dolphinTask == nil {
            item.onDelete = { deleteDolphin() }
        }
        item.notice = dolphinNotice
        return item
    }

    private func startDolphin() {
        guard dolphinTask == nil else { return }
        dolphinNotice = nil
        dolphinProgress = 0
        dolphinTask = Task { @MainActor in
            defer { dolphinTask = nil; dolphinProgress = nil; storageRevision += 1 }
            do {
                try await DolphinPhoneRuntime.install { value in
                    Task { @MainActor in dolphinProgress = value }
                }
                dolphinNotice = "Modellen er hentet og klar."
            } catch is CancellationError {
                dolphinNotice = "Hentningen blev stoppet. Færdige filer bevares og genbruges ved næste hentning."
            } catch {
                dolphinNotice = "Modellen kunne ikke hentes. Tjek plads og forbindelse, og prøv igen."
            }
        }
    }

    private func deleteDolphin() {
        do {
            try DolphinPhoneRuntime.removeLocalFiles()
            dolphinNotice = "Modellen er slettet fra telefonen."
            storageRevision += 1
        } catch {
            dolphinNotice = "Modellen kunne ikke slettes. Stop Privat studie, og prøv igen."
        }
    }

    // MARK: GGUF-modeller

    private var ggufGroup: Plan6DownloadGroupData {
        let catalogFiles: [GGUFHub.File] = [GGUFHub.miniCPM, GGUFHub.qwenHauhau,
            GGUFHub.liquid8, GGUFHub.gemma4E4, GGUFHub.dolphin8B, OfflineAgentModels.chat]
        var files = catalogFiles
        if let pending = ggufDownloads.pending, !files.contains(pending.file) { files.append(pending.file) }
        var items = files.map(ggufFileItem)
        let catalogFolders = Set(catalogFiles.compactMap(\.catalogFolder))
        for model in GGUFPhoneModel.installed
        where !catalogFolders.contains(model.uuid) && model.id != OfflineAgentModels.installedChat?.id {
            var item = Plan6DownloadItem(id: "gguf-installeret-" + model.id, title: model.name,
                                         detail: "GGUF-model på iPhone.",
                                         sizeBytes: model.bytes, statusText: "På iPhone", statusTone: .success)
            item.noDeleteReason = "Slettes i Hugging Face-modelcenteret, hvor agenter og modelvalg, der bruger modellen, håndteres først."
            items.append(item)
        }
        return Plan6DownloadGroupData(id: "gguf", title: "GGUF-modeller",
                                      detail: "Én hentning ad gangen. Afbrudte hentninger kan ægte genoptages med lagets resume-data.",
                                      notice: ggufDownloads.notice, items: items)
    }

    private func ggufFileItem(_ file: GGUFHub.File) -> Plan6DownloadItem {
        let installed = file.catalogFolder.map { GGUFPhoneModel.installed($0) != nil }
            ?? (file == OfflineAgentModels.chat && OfflineAgentModels.installedChat != nil)
        var item = Plan6DownloadItem(id: "gguf-" + file.id, title: file.name,
                                     detail: file.repository,
                                     sizeBytes: file.bytes,
                                     statusText: "Ikke hentet")
        if let pending = ggufDownloads.pending, pending.file == file {
            if ggufDownloads.interrupted {
                item.statusText = "Afbrudt"; item.statusTone = .warning
                item.notice = ggufDownloads.notice
                // Ægte genoptagelse: GGUFModelDownloads.resume().
                item.resumeTitle = "Fortsæt download"
                item.onResume = { ggufDownloads.resume() }
            } else {
                item.statusText = "Henter"; item.statusTone = .info
                item.isActive = true
                item.progress = ggufDownloads.progress
                item.pauseTitle = "Pause download"
                item.onPause = { ggufDownloads.pause() }
            }
            item.cancelTitle = "Stop download"
            item.onCancel = { ggufDownloads.cancel() }
        } else if installed {
            item.statusText = "På iPhone"; item.statusTone = .success
            item.noDeleteReason = "Slettes i Hugging Face-modelcenteret, hvor agenter og modelvalg, der bruger modellen, håndteres først."
        } else {
            item.downloadTitle = "Hent · \(size(file.bytes))"
            item.onDownload = { ggufDownloads.start(file) }
            if ggufDownloads.noticeFile == file, let notice = ggufDownloads.notice {
                item.notice = notice
                item.storageError = notice.contains("for lidt ledig plads")
                item.onRetry = { ggufDownloads.start(file) }
            }
            if foreignTransferActive {
                item.onDownload = nil
                item.onRetry = nil
                item.downloadNote = "En anden hentning er i gang. Vent, eller stop den først."
            }
        }
        return item
    }

    // MARK: MoE-pakker (Swiftlet)

    private var moeGroup: Plan6DownloadGroupData {
        Plan6DownloadGroupData(id: "moe", title: "MoE-pakker",
                               detail: "35B kan hentes over Wi-Fi i baggrunden. Den kompakte pakke kræver en parret PC. Hold appen åben, når du henter fra PC eller fortsætter en gammel delpakke.",
                               items: [swiftletItem(compact: false), swiftletItem(compact: true)])
    }

    private func swiftletItem(compact: Bool) -> Plan6DownloadItem {
        let pack = SwiftletPack.compact
        let ready = compact ? pack.ready : SwiftletPack.ready
        let hasFiles = compact ? pack.hasFiles : SwiftletPack.hasFiles
        let name = compact ? pack.name : SwiftletPack.name
        let bytes = compact ? pack.packageBytes : SwiftletPack.packageBytes
        let key = compact ? "moe-compact" : "moe-stor"
        var item = Plan6DownloadItem(id: key, title: name,
                                     detail: compact ? "Kompakt ekspertpakke." : "Stor ekspertpakke · stor model (35B A3B).",
                                     sizeBytes: storage?.text[compact ? pack.id : SwiftletPack.id] ?? bytes,
                                     approximateSize: storage?.text[compact ? pack.id : SwiftletPack.id] == nil,
                                     statusText: "Ikke hentet")
        let begin: () -> Void = {
            packNotice[key] = nil
            packDownloads.begin(compact: compact, pc: nil)
        }
        if packDownloads.rangeCompact == compact {
            item.statusText = packDownloads.rangeMessage
            item.progress = packDownloads.rangeFraction
            item.isActive = true
            item.onPause = { packDownloads.pauseRange() }
        } else if !compact && (packDownloads.running || packDownloads.busy) {
            item.statusText = packDownloads.message + " " + packDownloads.speed
            item.isActive = true
            item.progress = Double(packDownloads.bytes) / Double(bytes)
            if !packDownloads.busy { item.onPause = { packDownloads.pause() } }
        } else if ready {
            item.statusText = "På iPhone"; item.statusTone = .success
        } else if foreignTransferActive {
            item.downloadNote = "Vent til den anden pakke er klar, eller sæt den på pause."
        } else {
            if hasFiles {
                item.statusText = "Delvis hentet"; item.statusTone = .warning
                item.onResume = begin
            } else {
                item.downloadTitle = compact ? "Hent fra PC" : "Hent via Wi-Fi"
                item.onDownload = begin
            }
            if packDownloads.lastRangeCompact == compact { item.notice = packDownloads.rangeMessage }
            else if !compact && !packDownloads.message.isEmpty { item.notice = packDownloads.message }
        }
        if hasFiles, !SwiftletPack.importing {
            item.onDelete = {
                do {
                    if compact {
                        try pack.remove()
                        packDownloads.clearRangeMessage(compact: true)
                        NotificationCenter.default.post(name: SwiftletPack.didChange, object: nil)
                    } else { try packDownloads.remove() }
                    PhoneSpecialistRouter.forgetModel(compact ? pack.id : SwiftletPack.id)
                    packNotice[key] = "Pakken er slettet fra iPhone. Originalen på PC eller i Filer bevares."
                    storageRevision += 1
                } catch {
                    packNotice[key] = "Pakken kunne ikke slettes. Afslut aktive opgaver, og prøv igen."
                }
            }
            item.deleteWarning = "Kun appens kopi slettes. Originalen på PC eller i Filer bevares."
        }
        item.notice = packNotice[key] ?? item.notice
        return item
    }

    // MARK: Billedmodeller

    private var imageGroup: Plan6DownloadGroupData {
        var items = StudioImageModel.allCases.map(imageModelItem)
        let knownNames = Set(StudioImageModel.allCases.flatMap { $0.downloadFiles.map(\.name) })
            .union(PhoneVideoModelStorage.wanFiles)
        for file in (storage?.files ?? []).filter({ !knownNames.contains($0.name) }) {
            var item = Plan6DownloadItem(id: "billede-loes-" + file.id.absoluteString, title: file.name,
                                         detail: file.kind,
                                         sizeBytes: file.bytes, statusText: "På iPhone", statusTone: .success)
            item.noDeleteReason = "Filen ligger i den delte billedmappe og kan også bruges af andre programmer. Den slettes ikke herfra — kun appens egne modelhentninger kan slettes."
            items.append(item)
        }
        return Plan6DownloadGroupData(id: "billeder", title: "Billedmodeller",
                                      detail: "Hentning fortsætter i baggrunden og kan sættes på pause og ægte genoptages. Delte filer bevares ved sletning.",
                                      notice: imageDownloads.notice, items: items)
    }

    private func imageModelItem(_ model: StudioImageModel) -> Plan6DownloadItem {
        let total = model.downloadFiles.reduce(Int64(0)) { $0 + $1.bytes }
        var item = Plan6DownloadItem(id: "billede-" + model.id, title: model.title,
                                     detail: "Billedmodel til Studie på iPhone.",
                                     sizeBytes: total, approximateSize: !model.isInstalled,
                                     statusText: "Ikke hentet")
        if imageDownloads.activeModel == model {
            item.isActive = true
            item.progress = imageDownloads.progress
            if imageDownloads.isUserPaused {
                item.statusText = "På pause"; item.statusTone = .warning
                item.isActive = false
                // Ægte genoptagelse: StudioImageDownloads.resume().
                item.resumeTitle = "Fortsæt"
                item.onResume = { imageDownloads.resume() }
            } else if imageDownloads.isInterrupted {
                item.statusText = "Afbrudt"; item.statusTone = .warning
                item.isActive = false
                item.resumeTitle = "Fortsæt"
                item.onResume = { imageDownloads.resume() }
            } else {
                item.statusText = "Henter"; item.statusTone = .info
                item.pauseTitle = "Pause"
                item.onPause = { imageDownloads.pause() }
            }
            item.notice = imageDownloads.validationLabel ?? imageDownloads.notice
            item.cancelTitle = "Stop download"
            item.onCancel = { imageDownloads.cancel() }
        } else if imageDownloads.isInstalled(model) {
            item.statusText = "På iPhone"; item.statusTone = .success
        } else if imageDownloads.hasLocalFiles(model) {
            item.statusText = "Delvis hentet"; item.statusTone = .warning
            item.downloadTitle = "Hent manglende filer"
            item.onDownload = { imageDownloads.start(model) }
        } else {
            item.downloadTitle = "Hent billedmodel"
            item.onDownload = { imageDownloads.start(model) }
            if !PhoneModels.hasDownloadSpace(bytes: model.minimumFreeBytes) {
                item.notice = "Kræver ca. \(size(model.minimumFreeBytes)) ledig plads til de resterende filer og installationen."
                item.storageError = true
            }
        }
        if imageDownloads.hasLocalFiles(model), imageDownloads.activeModel != model {
            // Kun modellens egne, ikke-delte filer slettes af laget;
            // størrelsen her er netop de filer.
            let shared = Set(StudioImageModel.allCases.filter { $0 != model }.flatMap { $0.downloadFiles.map(\.name) })
            let own = model.downloadFiles.filter { !shared.contains($0.name) && $0.isPresent }
            item.sizeBytes = own.reduce(Int64(0)) { $0 + $1.bytes }
            item.approximateSize = false
            item.onDelete = { imageDownloads.removeLocalFiles(model); storageRevision += 1 }
            item.deleteWarning = "Filer, som deles med andre billedmodeller, og dine gemte billeder bevares."
            if imageDownloads.activeModel != nil {
                item.onDelete = nil
                item.protectionReason = "En anden billedhentning er i gang. Vent, til den er færdig, før du sletter."
            }
        }
        if item.onDownload != nil, foreignTransferActive, imageDownloads.activeModel != model {
            item.onDownload = nil
            item.downloadNote = "En anden hentning er i gang. Vent, eller stop den først."
        }
        return item
    }
}

// MARK: - Video, sang, musik og import/system (samme center, tredje del)

extension Plan6DownloadCenterView {
    // MARK: Videomodeller

    /// Samme placeringer som PhoneVideoStudio.modelLocations. Den er
    /// `fileprivate` i PhoneVideoStudio.swift, så centeret må bygge
    /// værdien af de samme, dokumenterede stier — sletning og
    /// opgørelse går stadig gennem PhoneVideoModelStorage.
    /// Se integrationslisten i pakke3.md for den manglende adgang.
    private var videoLocations: PhoneVideoModelStorage.Locations {
        .init(containers: [URL.documentsDirectory, URL.applicationSupportDirectory],
              wan: ModelDiskStorage.allowedImageRoots(MediaGenerationEnvironment.default.externalUrls),
              fastWan: URL.documentsDirectory.resolvingSymlinksInPath()
                .appending(path: "Models/FastWan13B", directoryHint: .isDirectory),
              reference: URL.applicationSupportDirectory.resolvingSymlinksInPath()
                .appending(path: "Models/WanReferenceVideo", directoryHint: .isDirectory),
              protectedWanFiles: Set(StudioImageModel.allCases.flatMap { $0.downloadFiles.map(\.name) }))
    }

    private var videoGroup: Plan6DownloadGroupData {
        Plan6DownloadGroupData(id: "video", title: "Videomodeller",
                               detail: "Når du sletter en model, bevares fælles filer til video og billeder.",
                               notice: videoStudio.notice,
                               items: [wanItem, fastWanItem, referenceItem])
    }

    private func videoItem(id: String, title: String, detail: String,
                           inventory: PhoneVideoModelStorage.Inventory?,
                           ready: Bool, engine: PhoneVideoModelStorage.Model?) -> Plan6DownloadItem {
        var item = Plan6DownloadItem(id: id, title: title, detail: detail, statusText: "Ikke hentet")
        let removable = inventory?.removable ?? []
        let retained = inventory?.retained ?? []
        if let inventory, !removable.isEmpty || !retained.isEmpty {
            item.sizeBytes = inventory.bytes + inventory.retainedBytes
        }
        let hasFiles = !removable.isEmpty || !retained.isEmpty
        if let engine, videoStudio.busy, videoStudio.engine == engine {
            item.statusText = "Arbejder"; item.statusTone = .info
            item.isActive = true
            item.progress = videoStudio.fraction
            item.notice = videoStudio.status.isEmpty ? nil : videoStudio.status
            item.cancelTitle = "Stop"
            item.onCancel = { videoStudio.stop() }
        } else if ready {
            item.statusText = "På iPhone"; item.statusTone = .success
        } else if hasFiles {
            item.statusText = "Delvis hentet"; item.statusTone = .warning
            item.downloadTitle = "Hent manglende filer"
        } else {
            item.downloadTitle = "Hent videomodel"
        }
        if !videoStudio.busy, !ready, let engine, item.onCancel == nil {
            item.onDownload = {
                if videoStudio.engine != engine { videoStudio.selectEngine(engine) }
                if hasFiles, !ready { videoStudio.repair() } else { videoStudio.download() }
            }
        }
        if !videoStudio.busy, let engine {
            if !removable.isEmpty {
                item.onDelete = { videoStudio.deleteModel(engine) }
                if !retained.isEmpty {
                    item.deleteWarning = "Fælles filer (\(size(inventory?.retainedBytes ?? 0))) bevares, fordi andre modeller bruger dem."
                }
            } else if !retained.isEmpty {
                item.protectionReason = "Alle \(retained.count) filer her deles med andre modeller og bevares. Der er intet, der kun tilhører denne model, at slette."
            }
        }
        return item
    }

    private var wanItem: Plan6DownloadItem {
        let inventory = try? PhoneVideoModelStorage.inventory(.wan, at: videoLocations)
        let ready = PhoneVideoStudio.isInstalled(.wan)
        return videoItem(id: "video-wan", title: "Wan 2.1", detail: "Videomodel til Studie på iPhone.",
                         inventory: inventory, ready: ready, engine: .wan)
    }

    private var fastWanItem: Plan6DownloadItem {
        let inventory = try? PhoneVideoModelStorage.inventory(.fastWan, at: videoLocations)
        let ready = PhoneVideoStudio.isInstalled(.fastWan)
        var item = videoItem(id: "video-fastwan", title: "FastWan · eksperiment",
                             detail: "Hurtigere videomodel. Deler encoder og VAE med referenceprøven.",
                             inventory: inventory, ready: ready, engine: .fastWan)
        if !OfflineVideoRuntime.available {
            item.onDownload = nil
            item.downloadNote = "FastWan-motoren er ikke tilgængelig i denne version af appen."
        }
        return item
    }

    private var referenceItem: Plan6DownloadItem {
        let inventory = try? PhoneVideoModelStorage.referenceInventory(at: videoLocations)
        var item = Plan6DownloadItem(id: "video-reference", title: "VACE-referencemodel",
                                     detail: "Til referenceprøven i Videostudiet. Deler filer med FastWan.",
                                     statusText: "Ikke hentet")
        let removable = inventory?.removable ?? []
        let retained = inventory?.retained ?? []
        if let inventory, !removable.isEmpty || !retained.isEmpty {
            item.sizeBytes = inventory.bytes + inventory.retainedBytes
        }
        if !removable.isEmpty || !retained.isEmpty {
            item.statusText = "På iPhone"; item.statusTone = .success
        }
        item.downloadNote = "Modellen hentes eller importeres fra referenceprøven i Videostudiet."
        if !videoStudio.busy {
            if !removable.isEmpty {
                item.onDelete = { videoStudio.deleteReferenceModel() }
                if !retained.isEmpty {
                    item.deleteWarning = "Fælles filer (\(size(inventory?.retainedBytes ?? 0))) bevares, fordi FastWan bruger dem."
                }
            } else if !retained.isEmpty {
                item.protectionReason = "Alle filer her deles med FastWan og bevares, så længe FastWan er hentet."
            }
        }
        return item
    }

    // MARK: Sangmodeller

    private var songGroup: Plan6DownloadGroupData {
        Plan6DownloadGroupData(id: "sang", title: "Sangmodeller",
                               detail: "ACE-Step på iPhone. Lydreferencen er en tillægspakke, der kræver sangmodellen som grundpakke.",
                               notice: songStudio.notice,
                               items: [songBaseItem, songReferenceItem])
    }

    private var songBaseItem: Plan6DownloadItem {
        var item = Plan6DownloadItem(id: "sang-base", title: "ACE-Step · sangmodel",
                                     detail: "Grundpakke til at lave sange på iPhone.",
                                     sizeNote: "Laget oplyser ikke størrelsen her — se Sangstudiet.",
                                     statusText: "Ikke hentet")
        if songStudio.busy, !songStudio.deletingModel {
            item.statusText = "Henter"; item.statusTone = .info
            item.isActive = true
            item.progress = songStudio.downloadFraction
            item.notice = songStudio.progress.isEmpty ? nil : songStudio.progress
            if !songStudio.downloadSize.isEmpty { item.detail += " " + songStudio.downloadSize }
            item.cancelTitle = "Annullér"
            item.onCancel = { songStudio.cancel() }
        } else if songStudio.installed {
            item.statusText = "På iPhone"; item.statusTone = .success
        } else if songStudio.hasModelFolder {
            item.statusText = "Delvis hentet"; item.statusTone = .warning
            item.downloadTitle = "Hent igen"
            item.onDownload = { songStudio.download() }
        } else {
            item.downloadTitle = "Hent sangmodel"
            item.onDownload = { songStudio.download() }
        }
        if songStudio.hasModelFolder, !songStudio.busy {
            item.onDelete = { songStudio.removeModel() }
            item.deleteWarning = "Sangstudiet markerer bagefter lydreferencen som ikke klar, fordi den bygger på sangmodellen."
        }
        return item
    }

    private var songReferenceItem: Plan6DownloadItem {
        var item = Plan6DownloadItem(id: "sang-reference", title: "Lydreference · modeldele",
                                     detail: "Tillæg til sangmodellen: syng eller spil med en reference.",
                                     sizeNote: "Laget oplyser ikke størrelsen her — se Sangstudiet.",
                                     statusText: "Ikke hentet")
        if songStudio.referenceBusy, !songStudio.deletingReferenceModel {
            item.statusText = "Henter"; item.statusTone = .info
            item.isActive = true
            item.notice = songStudio.referenceProgress.isEmpty ? nil : songStudio.referenceProgress
            item.cancelTitle = "Annullér"
            item.onCancel = { songStudio.cancelReferenceModel() }
        } else if songStudio.referenceReady {
            item.statusText = "På iPhone"; item.statusTone = .success
        } else if !songStudio.installed {
            // Manglende afhængighed: grundpakken skal hentes først.
            item.statusText = "Grundpakke mangler"; item.statusTone = .warning
            item.missingBaseTitle = "Hent sangmodellen først"
            item.onDownloadBase = { songStudio.download() }
        } else {
            item.downloadTitle = "Hent modeldele"
            item.onDownload = { songStudio.downloadReferenceModel() }
        }
        if songStudio.referenceReady, !songStudio.referenceBusy {
            item.onDelete = { songStudio.removeReferenceModel() }
            item.deleteWarning = "Kun modeldelene til lydreference fjernes. Sangmodellen bevares."
        }
        return item
    }

    // MARK: Hentede sange (musikbiblioteket)

    private var musicGroup: Plan6DownloadGroupData {
        Plan6DownloadGroupData(id: "musik", title: "Hentede sange",
                               detail: "Sange, du har hentet til Musik. Der er ingen genoptagelse i biblioteket — en afbrudt hentning starter forfra.",
                               items: music.saved.downloads.map(musicItem))
    }

    private func musicItem(_ track: MusicTrack) -> Plan6DownloadItem {
        var item = Plan6DownloadItem(id: "musik-" + track.id, title: track.title,
                                     detail: track.artist, statusText: "Ikke hentet")
        if music.downloading.contains(track.id) {
            item.statusText = "Henter"; item.statusTone = .info
            item.isActive = true
            item.cancelTitle = "Stop hentning"
            item.onCancel = { music.cancelDownload(track) }
        } else if let url = music.localURL(track) {
            item.statusText = "På iPhone"; item.statusTone = .success
            if let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                item.sizeBytes = Int64(bytes)
            }
            // Slutgennemgang punkt 5 (P5-2): biblioteket HAR en slettefunktion
            // (MusicLibrary.deleteDownload) — den var bare ikke koblet på her,
            // så centeret viste en forældet "kan ikke slettes"-begrundelse.
            item.onDelete = { music.deleteDownload(track) }
        } else {
            item.downloadTitle = "Hent sang"
            item.onDownload = { music.startDownload(track) }
        }
        return item
    }

    // MARK: Import og system

    private var importAndSystemGroup: Plan6DownloadGroupData {
        var items: [Plan6DownloadItem] = []
        var imported = Plan6DownloadItem(id: "import-model", title: "Importeret model",
                                         detail: "Din egen Core ML-modelmappe, kopieret ind i FadedAI fra Filer.",
                                         sizeBytes: storage?.text["imported"],
                                         sizeNote: storage?.text["imported"] == nil ? "Ingen importeret model på telefonen." : nil,
                                         statusText: "Ikke hentet")
        if PhoneModels.isReady("imported") {
            imported.statusText = "På iPhone"; imported.statusTone = .success
        } else if FileManager.default.fileExists(atPath: PhoneModels.importedFolder.path) {
            imported.statusText = "Ufuldstændig"; imported.statusTone = .warning
        }
        imported.downloadNote = "Import sker i Modelcenteret (Vælg modelmappe). Originalen i Filer røres aldrig af FadedAI."
        if FileManager.default.fileExists(atPath: PhoneModels.importedFolder.path) {
            imported.noDeleteReason = "Slettes i Modelcenteret, hvor modelvalg og roller nulstilles samtidig."
        }
        items.append(imported)

        var apple = Plan6DownloadItem(id: "system-apple", title: "Apple Foundation Models",
                                      detail: PhoneModels.appleDiagnostics,
                                      statusText: PhoneModels.appleAvailable ? "På iPhone" : "Ikke tilgængelig",
                                      statusTone: PhoneModels.appleAvailable ? .success : .info)
        apple.noDeleteReason = "Modellen styres af iOS og kan ikke hentes eller slettes af FadedAI."
        items.append(apple)
        return Plan6DownloadGroupData(id: "import-system", title: "Import og system",
                                      detail: "Eksterne og systemstyrede modeller — kun status, ingen sletning herfra.",
                                      items: items)
    }
}
