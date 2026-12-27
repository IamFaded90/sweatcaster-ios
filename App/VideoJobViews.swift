// Starter videojobs, viser kø og status og håndterer lokal afspilning, deling og gemte videoer.

import SwiftUI
import UIKit
import AVFoundation
import AVKit
import Foundation
import Photos

enum SavedVideoLabel {
    static func title(_ file: URL) -> String {
        let name = file.deletingPathExtension().lastPathComponent
        let generatedOnPhone = UUID(uuidString: name) != nil
        let generatedOnPC = name.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}Z-[a-fA-F0-9]{6}$"#,
                                       options: .regularExpression) != nil
        guard generatedOnPhone || generatedOnPC else { return name }
        // Veo-videoer gemmes med samme UUID-filnavn som iPhone-videoer, så
        // oprindelsen afgøres af mappen: Veo-mappen giver "Veo-video".
        let isVeo = file.deletingLastPathComponent().standardizedFileURL.path
            == VeoCloudLibrary.folder.standardizedFileURL.path
        let origin = isVeo && generatedOnPhone ? "Veo-video" : (generatedOnPhone ? "iPhone-video" : "PC-video")
        let values = try? file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        guard let date = values?.creationDate ?? values?.contentModificationDate else {
            return origin + " · " + String(name.suffix(6))
        }
        return origin + " · " + date.formatted(date: .abbreviated, time: .standard)
    }
}


/// Kilde-typen for en post i det fælles videobibliotek. De tre flade mapper
/// scannes som hidtil; GamingClips-poster bærer deres GamingClip, så
/// afspilning, duplikering og fortsættelse kan bruge klippets egne data.
enum SavedVideoSource {
    case saved, phone, veo, gamingClip, lumi

    var title: String {
        switch self {
        case .saved: "Gemt i appen"
        case .phone: "iPhone-video"
        case .veo: "Veo-video"
        case .gamingClip: "Spilklip"
        case .lumi: "Lumi"
        }
    }
}

struct SavedVideoEntry: Identifiable {
    let file: URL
    let source: SavedVideoSource
    let clip: GamingClip?
    var lumiPrompt: String? = nil

    var id: String { source.title + ":" + (clip?.id.uuidString ?? file.standardizedFileURL.path) }
}

/// En reel fortsættelse af en bibliotekspost. Findes kun, hvor posten bærer
/// metadata (prompt/model, kvittering eller klipindstillinger); gamle filer
/// uden metadata får ingen fortsæt-knap.
struct SavedVideoContinue: Identifiable {
    enum Kind {
        case veo(prompt: String, model: String)
        case pc(prompt: String)
        case phone(prompt: String, recipe: PhoneVideoStudio.ResultContext)
        case lumi(prompt: String)
        case gamingClip(GamingClip)
    }

    let id = UUID()
    let kind: Kind
}

/// Præsenterer en fortsættelse med de samme studier, som appen allerede
/// bruger: Veo, PC-studiet, iPhone-panelet og klipeditoren.
private struct SavedVideoContinueSheet: View {
    let api: LiveAPI?
    let continuation: SavedVideoContinue
    @Environment(\.dismiss) private var dismiss
    @State private var phonePrompt: String

    init(api: LiveAPI?, continuation: SavedVideoContinue) {
        self.api = api
        self.continuation = continuation
        if case .phone(let prompt, _) = continuation.kind {
            _phonePrompt = State(initialValue: prompt)
        } else {
            _phonePrompt = State(initialValue: "")
        }
    }

    var body: some View {
        switch continuation.kind {
        case .veo(let prompt, let model):
            NavigationStack {
                VeoCloudVideo(api: api, initialPrompt: prompt, initialModel: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                    }
            }
        case .pc(let prompt):
            NavigationStack {
                PCVideoGenerationView(api: api, initialPrompt: prompt, showsVeoLink: false)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                    }
            }
        case .lumi(let prompt):
            NavigationStack {
                LumiStudio(api: api, initialVideoPrompt: prompt)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
            }
        case .phone(_, let recipe):
            NavigationStack {
                ScrollView { PhoneVideoPanel(prompt: $phonePrompt, initialRecipe: recipe).padding(FadedSpacing.edge) }
                    .background { FadedBackground() }
                    .navigationTitle("Video på iPhone")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                    }
            }
        case .gamingClip(let clip):
            GamingClipEditor(clip: clip)
        }
    }
}

/// Status fra de delte videostores, læst uden at starte noget arbejde.
/// Kun ægte tilstande vises: procent bruges kun, hvor storen selv bærer en
/// fraction (iPhone-studiet og montagen); Lumi viser kun sin statusstreng.
private struct SharedVideoQueueStatusView: View {
    let api: LiveAPI?
    let queueTarget: String?
    @Environment(\.fadedPalette) private var palette
    @ObservedObject private var phone = PhoneVideoStudio.shared
    @ObservedObject private var veoLibrary = VeoCloudLibrary.shared
    @ObservedObject private var assistantJobs = AssistantJobs.shared
    @ObservedObject private var montage = GamingMontage.shared
    @AppStorage(AppStorageKeys.lumiPendingVideoJob) private var lumiJobID = ""
    @State private var pcJob: PCStudioVideoJob?
    @State private var pcPrompt: String?
    @State private var displayedPCIDs: Set<String> = []
    private var needsReceipt: Bool {
        guard pcPrompt != nil else { return false }
        guard let job = pcJob else { return true }
        return !displayedPCIDs.contains(job.id)
    }
    @State private var lumiJob: LumiVideoJob?

    private var veoActive: [VeoCloudJob] {
        veoLibrary.jobs.filter { $0.state == .submitting || $0.state == .working }
    }

    private var chatVideoActive: [AssistantJobRecord] {
        assistantJobs.records.filter { $0.isVideo && ($0.state == .queued || $0.state == .running || $0.state == .waiting) }
    }

    private var hasContent: Bool {
        phone.busy || phone.result != nil || !veoActive.isEmpty || !chatVideoActive.isEmpty ||
            needsReceipt || !lumiJobID.isEmpty || montage.working || montage.result != nil
    }

    private var lumiTitle: String {
        switch lumiJob?.status {
        case "working": "I gang"
        case "ready": "Færdig"
        case "failed": "Fejlet"
        case nil: api == nil ? "Status ukendt" : "Venter"
        default: "Venter"
        }
    }

    var body: some View {
        VStack(alignment: .leading) {
            if let api { PCStudioHistory(api: api, queueOnly: true, visibleIDs: { displayedPCIDs = $0 }) }
            if hasContent {
                FadedCard(accent: palette.cyan) {
                    VStack(alignment: .leading, spacing: 10) {
                    FadedSectionLabel("Status fra andre studier")
                    if phone.busy {
                        Label("iPhone-video · I gang", systemImage: "iphone")
                            .font(.subheadline.weight(.semibold))
                        if !phone.status.isEmpty { FadedDetailText(phone.status) }
                        if let fraction = phone.fraction { ProgressView(value: fraction) }
                    } else if let result = phone.result {
                        Label("iPhone-video · Færdig", systemImage: "iphone")
                            .font(.subheadline.weight(.semibold))
                        FadedDetailText(SavedVideoLabel.title(result))
                    }
                    ForEach(veoActive) { job in
                        Label("Veo · \(job.state == .working ? "I gang" : "Venter")", systemImage: "video.badge.plus")
                            .font(.subheadline.weight(.semibold))
                        FadedDetailText(job.prompt)
                    }
                    ForEach(chatVideoActive) { record in
                        Label("Chat-video · \(record.state == .running ? "I gang" : "Venter")", systemImage: "bubble.left")
                            .font(.subheadline.weight(.semibold))
                        FadedDetailText(record.message)
                    }
                    if needsReceipt, let pcPrompt {
                        Label("PC-studio · \(pcJob?.statusTitle ?? "Status ukendt")", systemImage: "desktopcomputer")
                            .font(.subheadline.weight(.semibold))
                        FadedDetailText(pcPrompt)
                    }
                    if !lumiJobID.isEmpty {
                        Label("Lumi-video · \(lumiTitle)", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                        if let message = lumiJob?.message { FadedDetailText(message) }
                    }
                    if montage.working {
                        Label("Montage · I gang", systemImage: "film.stack")
                            .font(.subheadline.weight(.semibold))
                        ProgressView(value: montage.fraction)
                        if !montage.status.isEmpty { FadedDetailText(montage.status) }
                    } else if montage.result != nil {
                        Label("Montage · Færdig", systemImage: "film.stack")
                            .font(.subheadline.weight(.semibold))
                        if !montage.status.isEmpty { FadedDetailText(montage.status) }
                    }
                    }
                }
            }
        }
        .task(id: queueTarget) { await pollPCStudio() }
        .task(id: lumiJobID + ":" + (queueTarget ?? "")) { await pollLumi() }
    }

    private func pollPCStudio() async {
        pcJob = nil
        pcPrompt = nil
        guard let api, let queueTarget,
              let receipt = (try? PCStudioVideoReceipt.Store().read(for: queueTarget)) ?? nil else { return }
        pcPrompt = receipt.prompt
        while !Task.isCancelled {
            if let job = try? await api.studioVideo(receipt.wireID) {
                pcJob = job
                if job.state != .working { return }
            }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
        }
    }

    private func pollLumi() async {
        lumiJob = nil
        guard let api, let id = UUID(uuidString: lumiJobID) else { return }
        while !Task.isCancelled {
            if let job = try? await api.lumiVideoStatus(id: id) {
                lumiJob = job
                if job.status != "working" { return }
            }
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
        }
    }
}

/// Favorit-markering for gemte videoer, gemt som et sæt af fulde stier i
/// UserDefaults — samme enkle mønster som appens øvrige små tilstande.
/// Ingen database og ingen sidecar-filer.
enum SavedVideoFavorites {
    static let defaultsKey = "video.saved.favorites"
    static let filterDefaultsKey = "video.saved.favoritesOnly"

    static func key(for file: URL) -> String { file.standardizedFileURL.path }

    static func all() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: defaultsKey) ?? [])
    }

    static func contains(_ file: URL) -> Bool { all().contains(key(for: file)) }

    static func set(_ file: URL, favorite: Bool) {
        var favorites = all()
        if favorite { favorites.insert(key(for: file)) } else { favorites.remove(key(for: file)) }
        UserDefaults.standard.set(Array(favorites), forKey: defaultsKey)
    }

    static func remove(_ file: URL) { set(file, favorite: false) }

    static func removeStaleEntries() {
        let stale = all().filter { !FileManager.default.fileExists(atPath: $0) }
        guard !stale.isEmpty else { return }
        UserDefaults.standard.set(Array(all().subtracting(stale)), forKey: defaultsKey)
    }

    static var favoritesOnly: Bool {
        get { UserDefaults.standard.bool(forKey: filterDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: filterDefaultsKey) }
    }
}

/// Reel eksport af en videofil til Fotos efter samme PHPhotoLibrary-mønster
/// som OfflineStudioGallery bruger til billeder. Succes meldes først, når
/// PHPhotoLibrary har gennemført ændringen; fejl giver en ærlig fejltekst.
enum SavedVideoPhotoExport {
    static func save(_ file: URL) async -> String {
        let existing = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let access: PHAuthorizationStatus
        if existing == .notDetermined {
            access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        } else {
            access = existing
        }
        guard access == .authorized || access == .limited else {
            return "Kunne ikke gemme i Fotos. Tjek FadedAI's adgang til Fotos i Indstillinger."
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: file, options: nil)
            }
            return "Videoen er gemt i Fotos."
        } catch {
            AppDiagnostics.record(error)
            return "Videoen kunne ikke gemmes i Fotos. Prøv igen."
        }
    }
}

/// "Gem i Fotos"-knap til en gemt video. Resultatet vises i en alert, så en
/// fejl aldrig fremstår som succes.
struct SavedVideoPhotoSaveButton: View {
    let file: URL
    var showsLabel = false
    @State private var saving = false
    @State private var notice: String?

    var body: some View {
        Button {
            guard !saving else { return }
            saving = true
            Task {
                notice = await SavedVideoPhotoExport.save(file)
                saving = false
            }
        } label: {
            if showsLabel {
                Label(saving ? "Gemmer…" : "Gem i Fotos",
                      systemImage: saving ? "hourglass" : "photo.on.rectangle.angled")
                    .frame(minHeight: 44)
            } else {
                Image(systemName: saving ? "hourglass" : "photo.on.rectangle.angled")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.borderless)
        .disabled(saving)
        .accessibilityLabel("Gem video i Fotos")
        .alert("Gem i Fotos", isPresented: Binding(
            get: { notice != nil },
            set: { if !$0 { notice = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
    }
}

private struct SavedVideoFavoriteButton: View {
    let file: URL
    let title: String
    var onChange: () -> Void = {}
    @State private var isFavorite: Bool

    init(file: URL, title: String, onChange: @escaping () -> Void = {}) {
        self.file = file
        self.title = title
        self.onChange = onChange
        _isFavorite = State(initialValue: SavedVideoFavorites.contains(file))
    }

    var body: some View {
        Button {
            isFavorite.toggle()
            SavedVideoFavorites.set(file, favorite: isFavorite)
            onChange()
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isFavorite ? "Fjern favorit for \(title)" : "Markér \(title) som favorit")
    }
}

private struct SavedVideoFavoritesFilter: View {
    var onChange: () -> Void = {}
    @AppStorage(SavedVideoFavorites.filterDefaultsKey) private var favoritesOnly = false

    var body: some View {
        Toggle(isOn: $favoritesOnly) {
            Label("Kun favoritter", systemImage: "star")
        }
        .frame(minHeight: 44)
        .onChange(of: favoritesOnly) { _, _ in onChange() }
    }
}

private struct VideoStartBlock {
    enum Action {
        case clips, jobs, connection, refresh, resetROI

        var title: String {
            switch self {
            case .clips: "Åbn Klip"
            case .jobs: "Se jobs"
            case .connection: "Forbind til PC"
            case .refresh: "Opdatér PC-status"
            case .resetROI: "Brug standardområde"
            }
        }
    }

    let message: String
    let action: Action?

    init(_ message: String, action: Action? = nil) {
        self.message = message
        self.action = action
    }
}

extension Home {
    @ViewBuilder var videoQueueSpotlight: some View {
        if model.connected || model.isDemo,
           let job = model.jobs.first(where: { $0.status.active && !hiddenJobs.contains($0.id) && !archivedVideoJobIDs.contains($0.id) }) {
            FadedCard(accent: palette.cyan) {
                VStack(alignment: .leading, spacing: 10) {
                    Label(model.clips.first { $0.id == job.clip_id }?.name ?? job.mood.title,
                          systemImage: "movieclapper.fill")
                        .font(FadedTypography.section).lineLimit(2)
                    VideoJobStatusLine(status: job.status, progress: job.progress, isCurrent: true,
                                       accent: palette.cyan, updatedAt: job.updated_at)
                    let layout = videoTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        FadedSecondaryButton("Se kø", icon: "list.bullet") {
                            searchVideoJobID = job.id
                            showJobs += 1
                        }
                        videoJobPrimaryAction(job, outputAvailable: false, recoveryPage: nil)
                    }
                }
            }
        }
    }

    var videoBottomBar: some View {
        videoStartControls
            .padding(FadedSpacing.m)
            .fadedGlassSurface(radius: FadedRadius.card, tint: palette.raised)
            .frame(maxWidth: 640)
            .padding(.horizontal, FadedSpacing.edge).padding(.vertical, FadedSpacing.xs)
            .frame(maxWidth: .infinity)
    }

    private var canSubmitReason: VideoStartBlock? {
        let jobsAction: VideoStartBlock.Action? = videoPage == .jobs ? nil : .jobs
        if model.requiresVideoReview {
            return .init("Starten på et tidligere job er uafklaret. Tjek joblisten først.", action: jobsAction)
        }
        if model.checkingVideoOutbox { return .init("Kontrollerer den lokale videokø…") }
        if model.busy { return .init("Venter på svar fra PC’en.") }
        if model.refreshing { return .init("Kontrollerer forbindelsen til PC’en…") }
        if !model.cancelling.isEmpty { return .init("Venter på, at PC’en stopper videojobbet.") }
        let clipAction: VideoStartBlock.Action? = videoPage == .clips ? nil : .clips
        if model.selected.isEmpty { return .init("Vælg mindst ét klip.", action: clipAction) }
        if !model.options.roi.valid {
            return .init("Området til tekstlæsning skal ligge inden for billedet.", action: .resetROI)
        }
        if !model.connected && !model.isDemo {
            guard let live = model.api as? LiveAPI, live.server.address == model.address else {
                return .init("Forbind til en PC, før du gemmer et køjob.", action: .connection)
            }
            if !model.videoStateReadable { return .init("Videokøen kunne ikke læses. Forbind til PC’en for at starte.", action: .connection) }
            if model.videoOutbox.count >= 5 { return .init("Videokøen er fuld. Fjern eller send et køjob først.", action: jobsAction) }
            if model.selected.count > 10 { return .init("Vælg højst 10 klip til den lokale kø.", action: clipAction) }
            let savedClips = model.savedVideoClips
            if savedClips.count != model.selected.count || savedClips.contains(where: { $0.folderID == nil }) {
                return .init("Forbind til PC’en, og vælg klippene fra en spilmappe igen.", action: .connection)
            }
            if availableVideoMood == nil { return .init("Køjobbet mangler en tilgængelig stil.", action: .refresh) }
            return nil
        }
        guard model.connected else { return .init("Forbind til PC’en for at starte.", action: .connection) }
        guard let capabilities = model.capabilities else {
            return .init("PC’ens videofunktioner er ikke hentet endnu.", action: .refresh)
        }
        if model.blocked {
            let names = capabilities.missingRequired
                .filter { model.options.commentary != false || $0.name == "ffmpeg" || $0.name == "ffprobe" }
                .map(\.name).joined(separator: ", ")
            return .init("PC’en mangler: \(names). Tjek tjenesterne på PC’en.", action: .refresh)
        }
        if availableVideoMood == nil { return .init("PC’en har ingen tilgængelige stilarter.", action: .refresh) }
        if model.clips.lazy.filter({ model.selected.contains($0.id) }).count != model.selected.count {
            return .init("Et valgt klip mangler. Vælg klippene igen.", action: clipAction)
        }
        if model.selected.count > capabilities.limit {
            if capabilities.limit == 0 { return .init("PC’en tillader ingen klip lige nu.", action: .refresh) }
            return .init("PC’en tillader højst \(capabilities.limit) klip. Fjern klip fra valget.", action: clipAction)
        }
        return nil
    }

    private var videoStartControls: some View {
        let isOffline = !model.connected && !model.isDemo
        let count = model.selected.count
        let blocker = canSubmitReason
        let title = model.busy ? "Sender videojob…" : (isOffline ? "Gem i lokal kø" : "Start videojob")
        return VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            FadedPrimaryButton(count > 0 && !model.busy ? "\(title) · \(count) klip" : title,
                               icon: isOffline ? "tray.and.arrow.down" : "play.fill") {
                guard let mood = availableVideoMood else { return }
                if isOffline {
                    if model.queueVideoOffline(mood) {
                        videoStartNotice = "Videojob gemt på telefonen."
                        jobFilter = 0
                        showJobs += 1
                    } else {
                        videoStartNotice = "Køjobbet kunne ikke gemmes. Kontrollér klipvalget."
                    }
                } else if confirmVideoStart {
                    pendingVideoMood = mood
                } else {
                    startVideo(mood)
                }
            }.disabled(blocker != nil || !(isOffline ? model.canQueueVideoOffline : model.canSubmit))
            if let blocker {
                FadedDetailText(blocker.message)
                if let action = blocker.action {
                    Button(action.title) { resolveVideoStartBlock(action) }
                        .frame(minHeight: 44)
                }
            } else if let notice = videoStartNotice ?? (isOffline ? nil : model.errorTitle) {
                FadedDetailText(notice)
            } else if isOffline {
                FadedDetailText("Køjob sendes første gang, når appen igen får kontakt til denne PC.")
            }
        }
    }

    private func resolveVideoStartBlock(_ action: VideoStartBlock.Action) {
        switch action {
        case .clips: videoPage = .clips
        case .jobs: showJobs += 1
        case .connection: showLogin = true
        case .refresh: Task { await model.refresh() }
        case .resetROI: model.options.roi = ROI()
        }
    }

    func startVideo(_ mood: Mood) {
        videoStartNotice = nil
        let origin = videoPage
        let folder = selectedGameFolder
        let target = (model.api as? LiveAPI)?.queueTargetID
        Task {
            let accepted = await model.submit(mood)
            // A late PC response must not pull the user back from another page.
            guard space == .gallery, selectedModuleTab == nil, !privateStudioPresented,
                  videoPage == origin, selectedGameFolder == folder,
                  (model.api as? LiveAPI)?.queueTargetID == target else { return }
            if accepted || model.requiresVideoReview {
                jobFilter = 0
                showJobs += 1
            } else if model.error == nil {
                videoStartNotice = canSubmitReason?.message ?? "Videojobbet blev ikke sendt. Kontrollér klipvalget, og prøv igen."
            }
        }
    }

    var visibleJobs: [Job] {
        let hidden = hiddenJobs.union(archivedVideoJobIDs)
        return model.jobs.filter { job in
            !hidden.contains(job.id) &&
            (jobFilter == 0 || (jobFilter == 1 && job.status.active) ||
             (jobFilter == 2 && job.status == .completed) || (jobFilter == 3 && job.status == .failed))
        }
    }

    @discardableResult func prunePreviews() -> String {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        let files: [URL]
        do {
            files = try manager.contentsOfDirectory(at: manager.temporaryDirectory, includingPropertiesForKeys: Array(keys))
        } catch {
            AppDiagnostics.record(error)
            return "Mappen med midlertidige previews kunne ikke læses."
        }
        let cutoff = Date.now.addingTimeInterval(-86_400)
        var removed = 0
        var failed = 0
        for file in files where file.pathExtension == "mp4" &&
            (file.lastPathComponent.hasPrefix("Demo-") || file.lastPathComponent.hasPrefix("Sweat-")) {
            do {
                let values = try file.resourceValues(forKeys: keys)
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                guard let date = values.contentModificationDate else { failed += 1; continue }
                guard date < cutoff else { continue }
                try manager.removeItem(at: file)
                removed += 1
            } catch {
                AppDiagnostics.record(error)
                failed += 1
            }
        }
        if failed > 0 { return "Slettede \(removed) previews. \(failed) filer kunne ikke behandles." }
        return switch removed {
        case 0: "Ingen previews over 24 timer at rydde."
        case 1: "Ét preview over 24 timer blev slettet."
        default: "\(removed) previews over 24 timer blev slettet."
        }
    }

    @ViewBuilder var videoOutboxSection: some View {
        if !model.videoOutbox.isEmpty {
            FadedCard(accent: palette.cyan) {
                VStack(alignment: .leading, spacing: 12) {
                    FadedSectionLabel("Lokal videokø · \(model.videoOutbox.count) / 5")
                    Text("Kun til den valgte PC-forbindelse.").font(.caption).foregroundStyle(palette.secondary)
                    if model.checkingVideoOutbox { ProgressView("Kontrollerer køens klip…") }
                    if let notice = model.videoOutboxNotice { Text(notice).font(.subheadline).foregroundStyle(palette.secondary) }
                    ForEach(model.videoOutbox) { item in videoOutboxRow(item) }
                    if model.connected && model.videoOutbox.contains(where: { $0.state == .waiting }) {
                        FadedSecondaryButton("Kontrollér lokal kø", icon: "arrow.clockwise") {
                            Task { await model.deliverQueuedVideos() }
                        }.disabled(model.checkingVideoOutbox || model.requiresVideoReview || switchDisabled)
                    }
                }
            }
        }
    }

    private func videoOutboxRow(_ item: VideoOutboxItem) -> some View {
        let status: String = switch item.state {
        case .waiting: "Afventer kontrol på PC’en"
        case .attempted: model.checkingVideoOutbox && model.busy ? "Sender til PC’en…" : "Afsendelse uafklaret. Tjek videojoblisten."
        case .rejected: item.message ?? "PC’en afviste jobbet."
        }
        return VStack(alignment: .leading, spacing: 5) {
            Divider()
            Label("\(item.batch.mood.title) · \(item.batch.clip_ids.count) klip", systemImage: "film").font(.headline)
            Text(item.clips.map { $0.clip.name }.joined(separator: ", ")).font(.caption).foregroundStyle(palette.secondary)
                .lineLimit(2)
            Text(item.createdAt, format: .dateTime.day().month().hour().minute())
                .font(.caption).foregroundStyle(palette.secondary)
            Text(status).font(.subheadline).foregroundStyle(palette.secondary)
            if item.state != .attempted {
                FadedSecondaryButton("Fjern fra lokal kø", icon: "trash", role: .destructive) {
                    model.removeQueuedVideo(item.id)
                }.disabled(model.checkingVideoOutbox)
            }
        }
    }

    var jobSection: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            SharedVideoQueueStatusView(api: model.api as? LiveAPI,
                                       queueTarget: (model.api as? LiveAPI)?.queueTargetID)
            FadedSectionLabel("Dine videojobs").accessibilityFocused($jobsFocus)
            if let videoQualityNotice, model.jobs.contains(where: { $0.status == .completed || $0.status == .failed }) {
                FadedDetailText(videoQualityNotice)
            }
            if videoTypeSize.isAccessibilitySize { videoJobFilter.pickerStyle(.menu).frame(minHeight: 44) }
            else { videoJobFilter.pickerStyle(.segmented) }
            let archived = archivedVideoJobIDs
            let hidden = hiddenJobs.union(archived)
            let unavailable = model.jobs.filter {
                $0.status == .completed && !hidden.contains($0.id) && !videoOutputAvailable($0)
            }
            if !model.isDemo && (!unavailable.isEmpty || !archived.isEmpty) {
                Menu {
                    if !unavailable.isEmpty {
                        Button("Skjul job uden video (\(unavailable.count))", systemImage: "eye.slash") {
                            setArchivedVideoJobs(archivedVideoJobIDs.union(unavailable.map(\.id)))
                        }
                        if model.connected, let api = model.api as? LiveAPI {
                            Button("Fjern jobkort fra PC’en", systemImage: "trash", role: .destructive) {
                                unavailableJobDeletion = (unavailable.map(\.id), api)
                            }.disabled(deletingPCVideo || model.mediaLoading)
                        }
                    }
                    if !archived.isEmpty {
                        Button("Vis skjulte job igen", systemImage: "eye") { setArchivedVideoJobs([]) }
                    }
                } label: {
                    Label("Ryd op i gamle jobs", systemImage: "archivebox").frame(minHeight: 44)
                }
            }
            if model.requiresVideoReview {
                FadedCard(accent: palette.coral) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Starten blev ikke bekræftet. Tjek joblisten for at se, om dine klip allerede er i gang.")
                        FadedSecondaryButton("Jeg har tjekket listen", icon: "checkmark") {
                            Task {
                                await model.acknowledgeAfterReview()
                                if phase == .active { await model.deliverQueuedVideos() }
                            }
                        }.disabled(switchDisabled)
                    }
                }
            }
            if visibleJobs.isEmpty {
                if jobFilter != 0, model.jobs.contains(where: { !hidden.contains($0.id) }) {
                    FadedEmptyState(icon: "line.3.horizontal.decrease", title: "Ingen jobs i dette filter",
                                    detail: "Vis hele joblisten for at se de andre jobs.", actionTitle: "Vis alle jobs") { jobFilter = 0 }
                } else if model.refreshing {
                    LoadingSkeleton(label: "Henter videojobs…")
                } else {
                    FadedEmptyState(icon: "film", title: "Ingen videoer at vise", detail: "Job vises her, når du starter en video.")
                }
            }
            if let saveVideoNotice { Text(saveVideoNotice).foregroundStyle(palette.secondary) }
            ForEach(visibleJobs.sorted { $0.created_at > $1.created_at }) { job in
                videoJobCard(job).id("video-job:\(job.id)")
            }
        }
        .sheet(item: $shareResult) { videoJobShareSheet($0) }
    }

    private var archivedVideoJobsByPC: [String: [String]] {
        (try? JSONDecoder().decode([String: [String]].self, from: archivedVideoJobsData)) ?? [:]
    }

    private var archivedVideoJobIDs: Set<String> {
        guard let target = (model.api as? LiveAPI)?.queueTargetID else { return [] }
        return Set(archivedVideoJobsByPC[target] ?? [])
    }

    private func setArchivedVideoJobs(_ ids: Set<String>) {
        guard let target = (model.api as? LiveAPI)?.queueTargetID else { return }
        var byPC = archivedVideoJobsByPC
        byPC[target] = ids.isEmpty ? nil : Array(ids.sorted().prefix(500))
        if let data = try? JSONEncoder().encode(byPC) { archivedVideoJobsData = data }
    }

    func revealArchivedVideoJob(_ id: String) {
        var archived = archivedVideoJobIDs
        guard archived.remove(id) != nil else { return }
        setArchivedVideoJobs(archived)
    }

    private var videoJobFilter: some View {
        Picker("Vis jobs", selection: $jobFilter) {
            Text("Alle").tag(0)
            Text("Aktive").tag(1)
            Text("Klar").tag(2)
            Text("Fejl").tag(3)
        }
    }

    private func videoJobCard(_ job: Job) -> some View {
        let outputAvailable = videoOutputAvailable(job)
        let accent = job.status == .completed && !outputAvailable ? palette.muted : videoJobAccent(job.status)
        let failure = videoJobFailure(job)
        return FadedCard(accent: accent) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                Text(model.clips.first { $0.id == job.clip_id }?.name ?? "Klip")
                    .font(FadedTypography.section).accessibilityAddTraits(.isHeader)
                FadedDetailText(job.mood.title)
                VideoJobStatusLine(status: job.status, progress: job.progress,
                                   isCurrent: model.connected || model.isDemo, accent: accent,
                                   updatedAt: job.updated_at,
                                   outputAvailable: outputAvailable, failureDetail: failure?.detail)
                if let source = qualitySource(for: job) {
                    VideoQualityResultView(source: source)
                }
                videoJobPrimaryAction(job, outputAvailable: outputAvailable, recoveryPage: failure?.page)
                if showJobDetails || !job.warnings.isEmpty || job.error != nil ||
                    job.status == .failed || (job.status == .completed && outputAvailable) {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: FadedSpacing.s) {
                            if showJobDetails {
                                Text(job.id)
                                    .font(.caption.monospaced()).foregroundStyle(palette.secondary)
                                if !job.message.isEmpty { FadedDetailText(job.message) }
                            }
                            ForEach(Array(job.warnings.enumerated()), id: \.offset) { Text($0.element) }
                            if let problem = job.error { Text(problem.message) }
                            videoJobSecondaryActions(job, outputAvailable: outputAvailable, recoveryPage: failure?.page)
                        }.padding(.top, FadedSpacing.s)
                    } label: {
                        Text("Detaljer og handlinger").frame(minHeight: 44)
                    }
                }
            }
        }.modifier(FadedJobFeedback(status: job.status))
    }

    private func videoOutputAvailable(_ job: Job) -> Bool {
        job.output_url != nil && !model.unavailableVideoIDs.contains(job.id)
    }

    private func qualitySource(for job: Job) -> VideoQualitySource? {
        guard model.connected,
              job.status == .completed || job.status == .failed,
              let api = model.api as? LiveAPI, videoQualityTarget == api.queueTargetID, validWireID(job.id) else { return nil }
        return VideoQualitySource(api: api, jobID: job.id)
    }

    private func videoJobAccent(_ status: Stage) -> Color {
        switch status {
        case .completed: palette.green
        case .failed: palette.coral
        case .cancelled: palette.muted
        default: palette.cyan
        }
    }

    private func videoJobFailure(_ job: Job) -> (detail: String, page: VideoPage?)? {
        guard job.status == .failed else { return nil }
        if !model.connected && !model.isDemo { return ("Tjek forbindelsen, og opdatér PC-status.", nil) }
        switch job.error?.code ?? "" {
        case "CLIP_CHANGED", "NOT_FOUND":
            return ("Vælg klippet igen under Klip, og start et nyt job.", .clips)
        case "DEPENDENCY_MISSING":
            return ("Tjek på PC’en, at videotjenesterne kører, og prøv igen.", nil)
        case "ENGLISH_REJECTED":
            return ("Kommentaren kunne ikke bruges. Du kan slå kommentatoren fra under Opskrift.", .recipe)
        default:
            return (job.error == nil ? "PC’en angav ingen årsag. Prøv igen." : "Åbn Detaljer og handlinger for at se fejlbeskeden.", nil)
        }
    }

    private func videoJobRetryButton(_ job: Job) -> some View {
        FadedSecondaryButton("Prøv igen", icon: "arrow.clockwise") { Task { await model.retry(job) } }
            .disabled(!model.canRetry(job))
    }

    @ViewBuilder private func videoJobPrimaryAction(_ job: Job, outputAvailable: Bool, recoveryPage: VideoPage?) -> some View {
        if !model.connected && !model.isDemo && (job.status.active || job.status == .failed) {
            FadedSecondaryButton("Opdatér PC-status", icon: "arrow.clockwise") { Task { await model.refresh() } }
                .disabled(model.refreshing || switchDisabled)
        } else if let recoveryPage {
            FadedSecondaryButton("Åbn \(recoveryPage.rawValue)", icon: "arrow.right") { videoPage = recoveryPage }
        } else if job.status == .failed {
            videoJobRetryButton(job)
        } else if job.status.active {
            if model.waitingForStop.contains(job.id) {
                Text("Venter på, at jobbet stopper.")
            } else if model.capabilities?.features.cancel == true {
                FadedSecondaryButton(model.cancelling.contains(job.id) ? "Beder PC’en stoppe…" : "Stop job",
                                     icon: "stop.circle") { Task { await model.cancel(job) } }
                    .disabled(model.cancelling.contains(job.id) || model.busy || model.refreshing)
            }
        } else if job.status == .completed, outputAvailable {
            FadedSecondaryButton(model.isDemo ? "Se testvideo" : "Se video", icon: "play") {
                Task {
                    let demo = model.isDemo
                    let source = qualitySource(for: job)
                    if let url = await model.video(job) { media = Media(url: url, demo: demo, quality: source) }
                }
            }.disabled(model.mediaLoading)
        } else if job.status == .completed, !model.isDemo, let api = model.api as? LiveAPI {
            FadedSecondaryButton("Fjern gammelt jobkort", icon: "trash", role: .destructive) {
                unavailableJobDeletion = ([job.id], api)
            }.disabled(!model.connected || deletingPCVideo || model.mediaLoading)
        }
    }

    @ViewBuilder private func videoJobSecondaryActions(_ job: Job, outputAvailable: Bool, recoveryPage: VideoPage?) -> some View {
        if job.status == .failed {
            if recoveryPage != nil { videoJobRetryButton(job) }
            FadedSecondaryButton("Skjul fejlet job på telefonen", icon: "eye.slash") { hiddenJobs.insert(job.id) }
            if !model.isDemo, let api = model.api as? LiveAPI {
                FadedSecondaryButton("Slet fejlet job og video", icon: "trash", role: .destructive) {
                    failedJobDeletion = (job.id, api)
                }
            }
        } else if job.status == .completed, outputAvailable {
            if !model.isDemo {
                FadedSecondaryButton("Gem i appens bibliotek", icon: "square.and.arrow.down") { Task { await saveVideo(job) } }
                    .disabled(model.mediaLoading)
            }
            FadedSecondaryButton("Del job-resultat", icon: "square.and.arrow.up") {
                Task {
                    if let url = await model.video(job) { shareResult = Media(url: url, demo: model.isDemo) }
                }
            }.disabled(model.mediaLoading)
            if !model.isDemo, let api = model.api as? LiveAPI {
                FadedSecondaryButton("Slet redigeret video fra PC’en", icon: "trash", role: .destructive) {
                    pcDeletion = (job.id, api)
                }.disabled(deletingPCVideo || model.mediaLoading)
            }
        }
    }
    private var videoFolder: URL { URL.applicationSupportDirectory.appending(path: "SavedVideos", directoryHint: .isDirectory) }
    // Veo-mappen (ApplicationSupport/FadedAI/Veo) indgår i den fælles liste, så
    // Veo-videoer vises sammen med de øvrige gemte videoer. Kun .mp4-filer
    // medtages nedenfor, så Veos jobs.json aldrig vises som en video.
    // Lumi-scratch medtages bevidst ikke: det er midlertidige arbejdsfiler,
    // ikke gemte resultater.
    private var savedVideoFolders: [URL] { [videoFolder, PhoneVideoStudio.publicOutput, VeoCloudLibrary.folder] }

    private func savedVideoFolder(for file: URL) -> URL? {
        if file.deletingLastPathComponent().standardizedFileURL == LumiVideoLibrary.folder.standardizedFileURL {
            return LumiVideoLibrary.folder
        }
        return savedVideoFolders.first { $0.standardizedFileURL.path == file.deletingLastPathComponent().standardizedFileURL.path }
    }

    private var visibleSavedVideos: [URL] {
        guard SavedVideoFavorites.favoritesOnly else { return savedVideos }
        return savedVideos.filter { SavedVideoFavorites.contains($0) }
    }

    private var visibleSavedVideoEntries: [SavedVideoEntry] {
        guard SavedVideoFavorites.favoritesOnly else { return savedVideoEntries }
        return savedVideoEntries.filter { SavedVideoFavorites.contains($0.file) }
    }

    private func savedVideoSource(for file: URL) -> SavedVideoSource {
        if file.deletingLastPathComponent().standardizedFileURL.path == VeoCloudLibrary.folder.standardizedFileURL.path {
            return .veo
        }
        if file.deletingLastPathComponent().standardizedFileURL.path == PhoneVideoStudio.publicOutput.standardizedFileURL.path {
            return .phone
        }
        return .saved
    }

    private func savedVideoEntry(for file: URL) -> SavedVideoEntry? {
        savedVideoEntries.first { $0.file.standardizedFileURL.path == file.standardizedFileURL.path }
    }

    func reloadSavedVideos() {
        PhoneVideoStudio.shared.refresh()
        // Mens PhoneVideoStudio arbejder, udelades kun dens egen outputmappe
        // (som hidtil); Veo-mappen er upåvirket og medtages altid.
        let folders = PhoneVideoStudio.shared.busy ? [videoFolder, VeoCloudLibrary.folder] : savedVideoFolders
        let files = folders.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        let entries = files.filter {
            $0.pathExtension == "mp4" && (try? LocalFileStore.checkedFileSize($0, maximumBytes: Int.max)) != nil
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map { SavedVideoEntry(file: $0, source: savedVideoSource(for: $0), clip: nil) }
        let lumi = LumiVideoLibrary.clips().reversed().map { SavedVideoEntry(file: $0.file, source: .lumi, clip: nil, lumiPrompt: $0.prompt) }
        savedVideoEntries = lumi + entries
        savedVideos = savedVideoEntries.map(\.file)
        SavedVideoFavorites.removeStaleEntries()
        loadGamingVideoEntries()
    }

    /// GamingClips er den fjerde kilde: library.json læses via det delte
    /// lager, og hver post peger på klippets playback-fil. Indlæsningen er
    /// asynkron, fordi GamingClipStorage er en actor; de flade mapper ovenfor
    /// vises med det samme og spilklippene flettes ind, når de er læst.
    private func loadGamingVideoEntries() {
        Task {
            let clips = (try? await GamingClipStorage.shared.load()) ?? []
            let gaming = clips.compactMap { clip -> SavedVideoEntry? in
                let file = GamingClipStorage.shared.playback(clip)
                guard (try? LocalFileStore.checkedFileSize(file, maximumBytes: Int.max)) != nil else { return nil }
                return SavedVideoEntry(file: file, source: .gamingClip, clip: clip)
            }
            savedVideoEntries = savedVideoEntries.filter { $0.source != .gamingClip } + gaming
            savedVideos = savedVideoEntries.map(\.file)
        }
    }

    private func veoJob(for file: URL) -> VeoCloudJob? {
        VeoCloudLibrary.shared.jobs.first {
            VeoCloudLibrary.shared.video($0.id).standardizedFileURL.path == file.standardizedFileURL.path
        }
    }

    private func pcStudioReceipt() -> PCStudioVideoReceipt? {
        guard let target = (model.api as? LiveAPI)?.queueTargetID else { return nil }
        return (try? PCStudioVideoReceipt.Store().read(for: target)) ?? nil
    }

    private func isPCStudioFile(_ file: URL) -> Bool {
        let name = file.deletingPathExtension().lastPathComponent
        return name.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}Z-[a-fA-F0-9]{6}$"#,
                          options: .regularExpression) != nil
    }

    /// Fortsæt findes kun, hvor posten selv bærer den nødvendige metadata.
    private func savedVideoContinuation(for entry: SavedVideoEntry) -> SavedVideoContinue? {
        switch entry.source {
        case .veo:
            guard let job = veoJob(for: entry.file) else { return nil }
            return SavedVideoContinue(kind: .veo(prompt: job.prompt, model: job.model))
        case .gamingClip:
            guard let clip = entry.clip else { return nil }
            return SavedVideoContinue(kind: .gamingClip(clip))
        case .phone:
            guard let recipe = PhoneVideoStudio.recipeFor(entry.file) else { return nil }
            return SavedVideoContinue(kind: .phone(prompt: recipe.prompt, recipe: recipe))
        case .lumi:
            guard let prompt = entry.lumiPrompt, !prompt.isEmpty else { return nil }
            return SavedVideoContinue(kind: .lumi(prompt: prompt))
        case .saved:
            guard isPCStudioFile(entry.file), let receipt = pcStudioReceipt() else { return nil }
            return SavedVideoContinue(kind: .pc(prompt: receipt.prompt))
        }
    }

    /// Reel duplikering pr. kildetype. Flade mapper kopieres med det
    /// eksisterende navnemønster for mappen, så SavedVideoLabel stadig kan
    /// se oprindelsen; Veo får et nyt job i Veo-biblioteket, og spilklip
    /// importeres som et nyt klip med det gamle som forælder. Kopien vises
    /// som sin egen post i biblioteket og kan slettes derfra som alle andre.
    private func duplicateSavedVideo(_ entry: SavedVideoEntry) {
        libraryNotice = nil
        switch entry.source {
        case .lumi:
            let copy = LumiVideoClip(id: UUID(), prompt: entry.lumiPrompt ?? "", file: entry.file)
            Task {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try LumiVideoLibrary.save([copy], privateSession: false)
                    }.value
                    libraryNotice = "Kopien er gemt i Lumi."
                    reloadSavedVideos()
                } catch { AppDiagnostics.record(error); libraryNotice = "Kopien kunne ikke laves." }
            }
        case .gamingClip:
            guard let clip = entry.clip else { libraryNotice = "Kopien kunne ikke laves."; return }
            Task {
                do {
                    _ = try await GamingClipStorage.shared.importClip(entry.file, title: clip.title, parentID: clip.id)
                    libraryNotice = "Kopien er gemt i Klip."
                    reloadSavedVideos()
                } catch { AppDiagnostics.record(error); libraryNotice = "Kopien kunne ikke laves." }
            }
        case .veo:
            guard let folder = savedVideoFolder(for: entry.file) else { libraryNotice = "Kopien kunne ikke laves."; return }
            if let job = veoJob(for: entry.file) {
                let newID = UUID()
                let target = VeoCloudLibrary.shared.video(newID)
                do {
                    try LocalFileStore.copyProtectedFile(from: entry.file, to: target, within: folder,
                                                         maximumBytes: LocalFileStore.maximumVideoBytes)
                    try VeoCloudLibrary.shared.save(VeoCloudJob(id: newID, prompt: job.prompt, model: job.model,
                                                                state: .ready, createdAt: .now))
                    libraryNotice = "Kopien er gemt i biblioteket."
                    reloadSavedVideos()
                } catch {
                    try? FileManager.default.removeItem(at: target)
                    AppDiagnostics.record(error)
                    libraryNotice = "Kopien kunne ikke laves."
                }
            } else {
                duplicateFlatVideo(entry, within: folder, name: UUID().uuidString + ".mp4")
            }
        case .phone:
            guard let folder = savedVideoFolder(for: entry.file) else { libraryNotice = "Kopien kunne ikke laves."; return }
            duplicateFlatVideo(entry, within: folder, name: UUID().uuidString + ".mp4")
        case .saved:
            guard let folder = savedVideoFolder(for: entry.file) else { libraryNotice = "Kopien kunne ikke laves."; return }
            let name = Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
                + "-" + String(UUID().uuidString.prefix(6)) + ".mp4"
            duplicateFlatVideo(entry, within: folder, name: name)
        }
    }

    private func duplicateFlatVideo(_ entry: SavedVideoEntry, within folder: URL, name: String) {
        do {
            try LocalFileStore.copyProtectedFile(from: entry.file, to: folder.appendingPathComponent(name),
                                                 within: folder, maximumBytes: LocalFileStore.maximumVideoBytes)
            libraryNotice = "Kopien er gemt i biblioteket."
            if entry.source == .phone {
                do { try PhoneVideoStudio.duplicateRecipe(from: entry.file, to: folder.appendingPathComponent(name)) }
                catch { AppDiagnostics.record(error); libraryNotice = "Videoen er kopieret uden motorindstillinger." }
            }
            reloadSavedVideos()
        } catch { AppDiagnostics.record(error); libraryNotice = "Kopien kunne ikke laves." }
    }

    private func saveVideo(_ job: Job) async {
        saveVideoNotice = nil
        guard let downloaded = await model.video(job) else { return }
        defer { try? FileManager.default.removeItem(at: downloaded) }
        do {
            let filename = Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
            let target = videoFolder.appendingPathComponent("\(filename)-\(UUID().uuidString.prefix(6)).mp4")
            try LocalFileStore.copyProtectedFile(from: downloaded, to: target, within: videoFolder,
                                                 maximumBytes: LocalFileStore.maximumVideoBytes)
            saveVideoNotice = "Videoen er gemt i appens bibliotek på telefonen."
        } catch { AppDiagnostics.record(error); saveVideoNotice = "Videoen kunne ikke gemmes. Tjek ledig plads." }
    }

    func deletePCVideo(_ id: String, using api: LiveAPI) async {
        guard !deletingPCVideo else { return }
        deletingPCVideo = true
        defer { deletingPCVideo = false }
        do {
            try await api.deletePCVideo(id)
            await model.refresh()
            saveVideoNotice = "Den redigerede video er slettet fra PC’en."
        } catch {
            AppDiagnostics.record(error)
            saveVideoNotice = "PC’en kunne ikke bekræfte sletningen. Opdater joblisten."
        }
    }

    func deleteUnavailableVideoJobs(_ ids: [String], using api: LiveAPI) async {
        guard !ids.isEmpty, !deletingPCVideo, (model.api as? LiveAPI)?.queueTargetID == api.queueTargetID else { return }
        deletingPCVideo = true
        saveVideoNotice = nil
        defer { deletingPCVideo = false }
        var removed = 0
        var kept = 0
        for id in ids {
            guard (model.api as? LiveAPI)?.queueTargetID == api.queueTargetID else { return }
            do {
                try await api.deleteUnavailableVideoJob(id)
                guard (model.api as? LiveAPI)?.queueTargetID == api.queueTargetID else { return }
                hiddenJobs.insert(id)
                removed += 1
            } catch APIError.http(409, _) {
                kept += 1
            } catch APIError.http(404, _) {
                guard (model.api as? LiveAPI)?.queueTargetID == api.queueTargetID else { return }
                saveVideoNotice = "Opdatér FadedAI på PC’en, og prøv igen."
                return
            } catch {
                AppDiagnostics.record(error)
                guard (model.api as? LiveAPI)?.queueTargetID == api.queueTargetID else { return }
                saveVideoNotice = removed == 0 ? "PC’en kunne ikke fjerne jobkort. Opdatér listen, og prøv igen." :
                    "\(removed) jobkort fjernet. Opdatér listen, og prøv igen for resten."
                if removed > 0 { await model.refresh() }
                return
            }
        }
        if removed > 0 { await model.refresh() }
        guard (model.api as? LiveAPI)?.queueTargetID == api.queueTargetID else { return }
        if kept > 0 {
            saveVideoNotice = removed == 0 ? "PC’en beholdt jobkortene. Opdatér listen for at se, om videoerne stadig findes." :
                "\(removed) jobkort fjernet. PC’en beholdt \(kept) jobkort."
        } else {
            saveVideoNotice = removed == 1 ? "Det gamle jobkort er fjernet." : "\(removed) gamle jobkort er fjernet."
        }
    }

    var savedVideoLibrary: some View {
        NavigationStack {
            List {
                if let api = model.api as? LiveAPI { PCStudioHistory(api: api, queueOnly: false) }
                if let libraryNotice {
                    Text(libraryNotice).font(.subheadline).foregroundStyle(palette.secondary)
                        .listRowBackground(Color.clear)
                }
                if savedVideoEntries.isEmpty {
                    FadedEmptyState(icon: "film.stack", title: "Ingen gemte videoer",
                                    detail: "Åbn et færdigt job, og vælg Gem i appens bibliotek.", actionTitle: "Åbn videokø") {
                        showSavedVideos = false
                        showJobs += 1
                    }.listRowBackground(Color.clear)
                } else {
                    SavedVideoFavoritesFilter { reloadSavedVideos() }
                        .museRowSurface()
                    if visibleSavedVideoEntries.isEmpty {
                        FadedEmptyState(icon: "star", title: "Ingen favoritter",
                                        detail: "Markér en video med stjernen for at se den her.", actionTitle: "Vis alle videoer") {
                            SavedVideoFavorites.favoritesOnly = false
                            reloadSavedVideos()
                        }.listRowBackground(Color.clear)
                    }
                }
                ForEach(visibleSavedVideoEntries) { entry in
                    let file = entry.file
                    let title = entry.source == .gamingClip
                        ? (entry.clip?.title ?? SavedVideoLabel.title(file)) : SavedVideoLabel.title(file)
                    HStack(spacing: 8) {
                        NavigationLink(value: file) {
                            VStack(alignment: .leading, spacing: 4) {
                                DashboardVideoCard(file: file)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                                if let prompt = entry.lumiPrompt, !prompt.isEmpty {
                                    Text(prompt).font(.subheadline).lineLimit(2)
                                }
                                Text(entry.source.title).font(.caption).foregroundStyle(palette.secondary)
                            }
                        }
                        SavedVideoFavoriteButton(file: file, title: title) { reloadSavedVideos() }
                        SavedVideoPhotoSaveButton(file: file)
                        Menu {
                            if entry.source == .lumi {
                                ShareLink(item: file) { Label("Del video", systemImage: "square.and.arrow.up") }
                            }
                            Button("Duplikér", systemImage: "square.on.square") { duplicateSavedVideo(entry) }
                            if let continuation = savedVideoContinuation(for: entry) {
                                Button(entry.source == .lumi ? "Genbrug beskrivelse" : "Fortsæt…", systemImage: "arrow.right.circle") { savedVideoContinue = continuation }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Flere handlinger for \(title)")
                        Button(role: .destructive) {
                            pendingLocalDeletion = file
                        } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Slet \(title) fra telefonen")
                    }
                    .museRowSurface()
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Slet fra telefonen", role: .destructive) { pendingLocalDeletion = file }
                    }
                }
            }.musePageSurface().navigationTitle("Gemte videoer")
                .navigationDestination(for: URL.self) { file in
                    if let folder = savedVideoFolder(for: file) {
                        Preview(media: Media(url: file, demo: false), savedFolder: folder, onDelete: reloadSavedVideos)
                    } else {
                        Preview(media: Media(url: file, demo: false))
                    }
                }
                .sheet(item: $savedVideoContinue) { continuation in
                    SavedVideoContinueSheet(api: model.api as? LiveAPI, continuation: continuation)
                }
                .toolbar { Button("Luk") { showSavedVideos = false } }
                .confirmationDialog("Slet den gemte video fra telefonen?", isPresented: Binding(
                    get: { pendingLocalDeletion != nil },
                    set: { if !$0 { pendingLocalDeletion = nil } }
                ), presenting: pendingLocalDeletion) { file in
                    Button("Slet fra telefonen", role: .destructive) {
                        if savedVideoEntry(for: file)?.source == .lumi {
                            do {
                                try LumiVideoLibrary.remove(file)
                                SavedVideoFavorites.remove(file)
                                reloadSavedVideos()
                            } catch { AppDiagnostics.record(error); localDeletionError = true }
                        } else if let entry = savedVideoEntry(for: file), entry.source == .gamingClip, let clip = entry.clip {
                            Task {
                                do {
                                    _ = try await GamingClipStorage.shared.remove(clip.id)
                                    SavedVideoFavorites.remove(file)
                                    reloadSavedVideos()
                                } catch { AppDiagnostics.record(error); localDeletionError = true }
                            }
                        } else {
                            do {
                                guard let folder = savedVideoFolder(for: file) else { throw CocoaError(.fileWriteNoPermission) }
                                try LocalFileStore(root: folder).delete(file)
                                if savedVideoEntry(for: file)?.source == .phone { PhoneVideoStudio.forgetRecipe(file) }
                                SavedVideoFavorites.remove(file)
                                reloadSavedVideos()
                            }
                            catch { AppDiagnostics.record(error); localDeletionError = true }
                        }
                        pendingLocalDeletion = nil
                    }
                }
                .alert("Videoen kunne ikke slettes.", isPresented: $localDeletionError) {
                    Button("OK", role: .cancel) {}
                }
        }
    }
}
