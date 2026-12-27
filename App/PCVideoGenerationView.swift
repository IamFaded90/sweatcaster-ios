import AVKit
import PhotosUI
import QuickLook
import SwiftUI
import UIKit

@MainActor private struct PCStudioDeleteControls: View {
    let name: String
    let hasLocal: Bool
    let local: () -> Void
    let remote: () -> Void
    @State private var confirming = false
    @State private var confirmingLocal = false

    var body: some View {
        if hasLocal {
            Button("Slet kopi på iPhone", systemImage: "trash", role: .destructive) { confirmingLocal = true }
                .frame(minHeight: 44)
                .confirmationDialog("Slet kopien af \(name)?", isPresented: $confirmingLocal, titleVisibility: .visible) {
                    Button("Slet kun på iPhone", role: .destructive, action: local)
                } message: { Text("Kun den lokale kopi i FadedAI fjernes. Resultatet på PC’en og dine eksporter bevares.") }
        }
        Button("Slet fra PC og iPhone", systemImage: "trash", role: .destructive) { confirming = true }
            .frame(minHeight: 44)
            .confirmationDialog("Slet \(name)?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Slet \(name)", role: .destructive, action: remote)
            } message: {
                Text("Kun videoen slettes. Originaler og eksporter bevares.")
            }
    }
}
@MainActor struct PCVideoGenerationView: View {
    @Environment(\.pcBotTools) private var scope
    let api: LiveAPI?
    let initialPrompt: String
    var showsVeoLink = true
    @State private var prompt = ""
    @State private var requestedPhotos: Int?

    var body: some View {
        PCVideoGenerationSession(api: api, prompt: $prompt, requestedPhotos: $requestedPhotos, showsVeoLink: showsVeoLink)
            .id(api?.queueTargetID)
            .id(scope?.owner)
            .onAppear { if prompt.isEmpty { prompt = initialPrompt } }
            .onChange(of: api?.queueTargetID) { prompt = ""; requestedPhotos = nil }
            .onChange(of: scope?.owner) { prompt = ""; requestedPhotos = nil }
    }
}

/// The still is prepared locally. Only the existing explicit submit action can upload it.
@MainActor struct StudioPCMotionPanel: View {
    @Environment(\.pcBotTools) private var scope
    let api: LiveAPI?
    let image: CGImage
    @Binding var busy: Bool
    @Binding var prompt: String
    @State private var prepared: Data?
    @State private var failed = false

    var body: some View {
        Group {
            if api == nil {
                Label("Par din PC under Forbindelser for at bruge Wan og AnimateDiff.", systemImage: "desktopcomputer")
            } else if let prepared {
                PCVideoGenerationSession(api: api, prompt: $prompt, requestedPhotos: .constant(1),
                                         showsVeoLink: false, motionImage: prepared, motionPhoto: image, motionBusy: $busy)
                    .id(api?.queueTargetID)
                    .id(scope?.owner)
            } else if failed {
                Text("Fotoet kunne ikke klargøres. Vælg et andet billede.")
            } else {
                ProgressView("Klargør foto…")
            }
        }
        .task(id: ObjectIdentifier(image)) {
            prepared = nil
            failed = false
            guard image.width > 0, image.height > 0 else { failed = true; return }
            let scale = min(1.0, 1024.0 / CGFloat(max(image.width, image.height)))
            let size = CGSize(width: max(1, (CGFloat(image.width) * scale).rounded()),
                              height: max(1, (CGFloat(image.height) * scale).rounded()))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { _ in
                UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
            }
            guard !Task.isCancelled else { return }
            do {
                guard (1...1_000_000).contains(jpeg.count) else { throw APIError.input }
                try AssistantMediaCheck.image(bytes: jpeg)
                prepared = jpeg
            } catch { failed = true }
        }
    }
}

// Scoped to one view identity (PC and bot). No image bytes, picker tokens or disk writes.
struct StudioVideoModeDraft: Equatable {
    var prompt: String
    var seed = ""
    var steps: Int?
    var cfg: Double?
    var preview = false
    var aspect = "auto"

    func compatible(with mode: PCStudioVideoCatalog.Mode, customAspect: Bool) -> Self {
        var result = self
        if mode.sampling == nil { result.seed = "" }
        if mode.sampling?.adjustable != true { result.steps = nil; result.cfg = nil }
        if mode.quickPreview != true { result.preview = false }
        if !customAspect { result.aspect = "auto" }
        return result
    }
}

@MainActor private struct PCVideoGenerationSession: View {
    @Environment(\.pcBotTools) private var pcBotTools
    let api: LiveAPI?
    @Binding var prompt: String
    @Binding var requestedPhotos: Int?
    let showsVeoLink: Bool
    var motionImage: Data? = nil
    // Same downsampled photo used to prepare motionImage. Never uploaded twice.
    var motionPhoto: CGImage? = nil
    var motionBusy: Binding<Bool> = .constant(false)
    @State private var motionJobID: UUID?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.fadedPalette) private var palette
    @State private var selected = ""
    @State private var modeDrafts: [String: StudioVideoModeDraft] = [:]
    @State private var catalog: PCStudioVideoCatalog?
    @State private var job: PCStudioVideoJob?
    @State private var notice: String?
    @State private var jobStatusNotice: String?
    @State private var receipt: PCStudioVideoReceipt?
    @State private var receiptUnavailable = false
    @State private var pendingInput: PCStudioVideoInput?
    @State private var missingReceipt = false
    @State private var dismissReceipt = false
    @State private var quickPreview = false
    @State private var aspect = "auto"
    @State private var seedInput = ""
    @State private var customSteps: Int?
    @State private var customCFG: Double?
    @State private var cancelling = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var preparedPhotos: [PhotosPickerItem] = []
    @State private var prepared: [Data] = []
    @State private var continuationFrame: Data?
    @State private var frameTime: Double?
    @State private var loadingPhotos = false
    @State private var refresh = 0
    @State private var reloadID: UUID?
    @State private var submitting: Task<Void, Never>?
    @State private var loadingPreview = false
    @State private var player: AVPlayer?
    @State private var file: URL?
    @State private var previewRatio: CGFloat = 16.0 / 10.0
    @AppStorage("studio.video.source") private var savedSource = "iPhone"
    private var videoSource: String {
        get { motionImage == nil ? savedSource : "PC" }
        nonmutating set { if motionImage == nil { savedSource = newValue } }
    }
    @FocusState private var editing: Bool

    private struct Poll: Equatable {
        let id: String
        let refresh: Int
    }

    private var loading: Bool { reloadID != nil }
    private var mode: PCStudioVideoCatalog.Mode? { catalog?.modes.first { $0.id == selected } }
    private var idea: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private let receipts = PCStudioVideoReceipt.Store()
    private var pendingReceipt: PCStudioVideoReceipt? {
        receipt.flatMap { $0.accepted ? nil : $0 }
    }
    private var locked: Bool { submitting != nil }
    private var poll: Poll? {
        guard scenePhase == .active, videoSource == "PC", !loading, submitting == nil, !missingReceipt,
              let id = pendingReceipt?.wireID ?? (job?.state == .working ? job?.id : nil) else { return nil }
        return Poll(id: id, refresh: refresh)
    }
    private var canSubmit: Bool { submitBlocker == nil }
    private var submitBlocker: String? {
        if loadingPreview { return "Henter video til forhåndsvisning…" }
        if submitting != nil { return "Sender til PC’en…" }
        if job?.state == .working { return "Der kører allerede en video på PC’en." }
        if pendingReceipt != nil { return "Tjek status for det forsøg, du allerede startede." }
        if receiptUnavailable { return "Appen kunne ikke læse det gemte job. Opdatér status før du starter igen." }
        if loading { return "Kontrollerer modeller på PC’en." }
        guard let mode, mode.ready else { return "Vælg en videomodel, der er klar på PC’en." }
        if mode.sampling != nil, !seedInput.isEmpty, parsedSeed == nil {
            return "Skriv et helt seed fra 0 til 9007199254740991, eller lad feltet stå tomt."
        }
        if idea.isEmpty { return "Skriv, hvad der skal ske i videoen." }
        if idea.count > 1_000 { return "Forkort beskrivelsen til højst 1.000 tegn." }
        if loadingPhotos || preparedPhotos != photos { return "Klargør billederne." }
        if activeImages.count != mode.photos { return mode.photos == 2 ? "Vælg et start- og et slutbillede." : "Vælg et billede." }
        return nil
    }

    private var activeImages: [Data] {
        if let motionImage { return [motionImage] }
        if let continuationFrame, mode?.photos == 1, photos.isEmpty { return [continuationFrame] }
        return prepared
    }

    private var fullStudio: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedSectionLabel("Fra idé til film")
                sourcePicker
                if videoSource == "iPhone" {
                    PhoneVideoPanel(prompt: $prompt, pcAvailable: api != nil,
                                    pcPhotoModesLocked: locked, openPCPhotoMode: choosePCPhotoMode)
                }
                if videoSource == "PC", api == nil {
                    FadedEmptyState(icon: "desktopcomputer", title: "Forbind til din PC",
                                    detail: requestedPhotos == nil
                                        ? "Åbn Forbindelser, og par din iPhone med FadedAI på PC’en."
                                        : "Åbn Forbindelser, og par din iPhone med FadedAI på PC’en. Din beskrivelse er stadig her.")
                } else if videoSource == "PC" {
                    if let api, requestedPhotos == nil {
                        PCMediaProfiles(kind: .video, api: api, scope: pcBotTools, initialPrompt: prompt).disabled(locked)
                    }
                    if loading { LoadingSkeleton(label: "Tjekker videomodeller på PC’en…") }
                    if let notice { FadedToast(notice, tone: .info) }
                    if let pendingReceipt { pendingCard(pendingReceipt) }
                    if job?.state == .working { jobCard }
                    if let catalog { generationForm(catalog) }
                    if job?.state != .working { jobCard }
                }
                if videoSource == "PC" && showsVeoLink {
                    NavigationLink { VeoCloudVideo(api: api, initialPrompt: prompt) } label: {
                        HStack(spacing: FadedSpacing.m) {
                            ComposioLogo(slug: "veo").accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                                Text("Veo · Composio").font(.headline)
                                FadedDetailText("Googles videomodeller og tidligere job")
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
                        }
                        .padding(FadedSpacing.m)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .foregroundStyle(palette.text)
                        .fadedGlassSurface(radius: FadedRadius.card)
                    }.buttonStyle(.plain)
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground(variant: .studio) }
        .foregroundStyle(palette.text)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Videostudie")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Opdatér modeller og status", systemImage: "arrow.clockwise") { refresh += 1 }
                .labelStyle(.iconOnly).disabled(api == nil || loading || submitting != nil)
        }
    }

    var body: some View {
        Group {
            if motionImage != nil { motionControls }
            else { fullStudio }
        }
        .onChange(of: locked || cancelling) { _, value in motionBusy.wrappedValue = value }
        .onDisappear {
            motionBusy.wrappedValue = false
            submitting?.cancel()
            clearFile()
        }
        .onChange(of: videoSource) { _, value in
            if value != "PC" { player?.pause() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { player?.pause() }
        }
        .onChange(of: mode?.photos) {
            if mode?.photos != 1 { continuationFrame = nil; frameTime = nil }
            photos = []
            preparedPhotos = []
            prepared = []
        }
        .onChange(of: selected) { old, new in switchDraft(from: old, to: new) }
        .confirmationDialog("Luk det uafklarede forsøg?", isPresented: $dismissReceipt, titleVisibility: .visible) {
            Button("Luk forsøget", role: .destructive) { forgetMissingReceipt() }
            Button("Behold og tjek igen", role: .cancel) {}
        } message: {
            Text("PC’en fandt ikke opgaven. Den kan stadig nå frem og starte.")
        }
        .task(id: "\(videoSource)-\(refresh)") { await reload() }
        .task(id: photos) { await loadPhotos(photos) }
        .task(id: poll) { if let poll { await watch(poll.id) } }
    }

    private func switchDraft(from old: String, to new: String) {
        if !old.isEmpty {
            modeDrafts[old] = StudioVideoModeDraft(prompt: prompt, seed: seedInput, steps: customSteps,
                                                  cfg: customCFG, preview: quickPreview, aspect: aspect)
        }
        guard let mode, mode.id == new else { return }
        // A new model starts from the current idea for easy comparisons.
        // On return, preserve even an intentionally blank description.
        let draft = (modeDrafts[new] ?? StudioVideoModeDraft(prompt: prompt))
            .compatible(with: mode, customAspect: catalog?.customAspect == true)
        prompt = draft.prompt
        seedInput = draft.seed
        customSteps = draft.steps
        customCFG = draft.cfg
        quickPreview = draft.preview
        aspect = draft.aspect
    }

    private var formatPicker: some View {
        Picker("Billedformat", selection: $aspect) {
            Text("Auto").tag("auto")
            Text("Høj").tag("portrait")
            Text("1:1").tag("square")
            Text("Bred").tag("wide")
        }.pickerStyle(.segmented).disabled(locked)
    }

    private var motionControls: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            HStack {
                Text("Model").font(.subheadline.weight(.medium))
                Spacer()
                Button("Opdatér modeller og status", systemImage: "arrow.clockwise") { refresh += 1 }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    .disabled(loading || locked || cancelling)
            }
            if loading { ProgressView("Tjekker PC’en…") }
            if let notice { FadedToast(notice, tone: .info) }
            if let pendingReceipt { pendingCard(pendingReceipt) }
            if job?.state == .working || pendingReceipt != nil {
                FadedDetailText("Du kan lukke Giv liv. Find jobbet igen i Videostudiet under PC.")
            }
            if let job, pendingReceipt == nil {
                if motionJobID == UUID(uuidString: job.id) {
                    jobCard
                } else {
                    DisclosureGroup("Tidligere video på PC · " + job.statusTitle) {
                        if let original = submittedPrompt(job) { Text(original).lineLimit(3) }
                        jobCard
                    }
                }
            }
            if let catalog, pendingReceipt == nil, job?.state != .working {
                let choices = matchingModes(in: catalog)
                if choices.isEmpty {
                    FadedDetailText("PC’en tilbyder endnu ikke Wan eller AnimateDiff til ét billede.")
                } else {
                    Menu {
                        Picker("Videomodel", selection: $selected) {
                            ForEach(choices) { option in
                                Text(option.title + (option.ready ? "" : " · Ikke klar")).tag(option.id)
                            }
                        }
                    } label: {
                        HStack {
                            Text(motionModelName).font(.body.weight(.medium))
                            Spacer()
                            Image(systemName: "chevron.down").font(.subheadline)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 46)
                        .foregroundStyle(palette.text)
                        .background(palette.inputFill.opacity(0.55), in: .rect(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.secondary.opacity(0.38)))
                    }
                    .accessibilityLabel("Videomodel").accessibilityValue(motionModelName)
                    .disabled(locked)
                    if let mode {
                        if let motionPhoto {
                            HStack(alignment: .top, spacing: 10) {
                                cameraTile(.slowZoomIn, motion: .closer, photo: motionPhoto)
                                cameraTile(.pan, motion: .pan, photo: motionPhoto)
                            }.disabled(locked)
                        }
                        HStack {
                            TextField("Hvad skal bevæge sig?", text: $prompt, axis: .vertical)
                                .lineLimit(1...5).focused($editing)
                            Button("Redigér", systemImage: "pencil") { editing = true }
                                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                        }
                        .foregroundStyle(palette.text).padding(.leading, 12)
                        .background(palette.inputFill.opacity(0.55), in: .rect(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.secondary.opacity(0.38)))
                        .disabled(locked)
                        DisclosureGroup("Indstillinger") {
                            FadedDetailText(modelGuide(mode))
                            if catalog.customAspect == true { formatPicker }
                            if let defaults = mode.sampling { samplerControls(defaults) }
                        }.disabled(locked)
                        FadedDetailText("Foto og beskrivelse sendes til din PC ved start.")
                        StudioMotionAction(action: submit).disabled(!canSubmit)
                        if let submitBlocker, !idea.isEmpty || !mode.ready { FadedDetailText(submitBlocker) }
                    }
                }
            }
        }
    }

    private var motionModelName: String {
        switch selected {
        case "wan-image": "Wan 2.1"
        case "wan22-image": "Wan 2.2"
        case "animatediff": "AnimateDiff"
        default: mode?.title ?? "Vælg model"
        }
    }

    private func cameraTile(_ preset: StudioCameraPreset, motion: StudioPhotoMotion, photo: CGImage) -> some View {
        let active = StudioCameraPreset.detected(in: prompt) == preset
        return StudioMotionChoice(image: photo, motion: motion, selected: active) {
            prompt = active ? StudioCameraPreset.removingCameraPhrases(from: prompt) : preset.applying(to: prompt)
        }.accessibilityHint("Tilføj eller fjern kameraforslaget i beskrivelsen.")
    }

    private var sourcePicker: some View {
        MuseStudioDevice(onPC: Binding(
            get: { videoSource == "PC" },
            set: { videoSource = $0 ? "PC" : "iPhone" }
        ))
        .disabled(locked)
    }

    private func matchingModes(in catalog: PCStudioVideoCatalog) -> [PCStudioVideoCatalog.Mode] {
        if motionImage != nil {
            return catalog.modes.filter { $0.photos == 1 && ["wan-image", "wan22-image", "animatediff"].contains($0.id) }
        }
        guard let requestedPhotos else { return catalog.modes }
        return catalog.modes.filter { $0.photos == requestedPhotos }
    }

    private func chooseMode(in catalog: PCStudioVideoCatalog) {
        let choices = matchingModes(in: catalog)
        let current = choices.first { $0.id == selected }
        if let current, requestedPhotos == nil || current.ready { return }
        selected = choices.first(where: \.ready)?.id ?? current?.id ?? choices.first?.id ?? ""
    }

    private func choosePCPhotoMode(_ count: Int) {
        guard !locked else { return }
        requestedPhotos = count
        if let catalog { chooseMode(in: catalog) }
        videoSource = "PC"
    }

    private var parsedSeed: UInt64? {
        guard let value = UInt64(seedInput), value <= 9_007_199_254_740_991 else { return nil }
        return value
    }

    private func samplerControls(_ defaults: PCStudioVideoCatalog.Mode.Sampling) -> some View {
        DisclosureGroup("Avanceret") {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                TextField("Seed · tomt felt giver et nyt tal", text: $seedInput)
                    .keyboardType(.numberPad).textFieldStyle(.fadedTask)
                if defaults.adjustable {
                    Stepper("Trin · \(customSteps ?? defaults.steps)", value: Binding(
                        get: { customSteps ?? defaults.steps }, set: { customSteps = $0 }
                    ), in: 1...40)
                    Stepper("CFG · \((customCFG ?? defaults.cfg).formatted())", value: Binding(
                        get: { customCFG ?? defaults.cfg }, set: { customCFG = $0 }
                    ), in: 1.0...12.0, step: 0.5)
                } else {
                    FadedDetailText("Modellen bruger \(defaults.steps) faste trin og CFG \(defaults.cfg.formatted()).")
                }
                Button("Brug modellens standard") {
                    seedInput = ""; customSteps = nil; customCFG = nil
                }
            }
        }
        .disabled(locked)
    }

    private func generationForm(_ catalog: PCStudioVideoCatalog) -> some View {
        let choices = matchingModes(in: catalog)
        return FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedSectionLabel("Ny video på PC")
                if let requestedPhotos {
                    Text(requestedPhotos == 2 ? "Fra start- og slutbillede" : "Fra ét foto")
                        .font(.headline)
                    if choices.isEmpty {
                        FadedDetailText("PC’en tilbyder endnu ingen videomodel til det valgte antal billeder.")
                    }
                    Button("Vis alle videomodeller") {
                        self.requestedPhotos = nil
                        chooseMode(in: catalog)
                    }
                    .frame(minHeight: 44)
                }
                if !choices.isEmpty {
                    Picker("Videomodel", selection: $selected) {
                        ForEach(choices) { mode in Text(mode.title).tag(mode.id) }
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
                if let mode {
                    FadedBadge(mode.ready ? "Klar til brug" : "Klargøring kræves", tone: mode.ready ? .success : .warning)
                    FadedDetailText(modelGuide(mode))
                }
                if let message = catalog.message { FadedDetailText(message) }
                if let mode, !mode.ready, !mode.missing.isEmpty {
                    MusePanel("Det mangler på PC’en", icon: "desktopcomputer") {
                        ForEach(mode.missing, id: \.self) { FadedDetailText($0) }
                    }
                }
                TextField("Hvad skal der ske i videoen?", text: $prompt, axis: .vertical)
                    .lineLimit(3...6).textFieldStyle(.fadedTask).focused($editing)
                FadedDetailText("Beskriv motiv, bevægelse og kamera. Du godkender før afsendelse.")
                VideoPromptTranslator(text: $prompt)
                if catalog.customAspect == true { formatPicker }
                if let defaults = mode?.sampling { samplerControls(defaults) }
                StudioVideoPromptCoach(prompt: $prompt, photoCount: mode?.photos ?? 0, rendering: submitting != nil)
                StudioCameraPresetPicker(prompt: $prompt, disabled: locked)
                if let mode, mode.photos > 0 {
                    if let continuationFrame, mode.photos == 1, photos.isEmpty {
                        HStack {
                            if let image = UIImage(data: continuationFrame) {
                                Image(uiImage: image).resizable().scaledToFit()
                                    .frame(maxWidth: 112, maxHeight: 85).accessibilityHidden(true)
                            }
                            VStack(alignment: .leading) {
                                Text("Næste scene").font(.headline)
                                Text(String(format: "Fra %.2f sek.", frameTime ?? 0)).font(.caption)
                                Button("Fjern billede") {
                                    self.continuationFrame = nil; frameTime = nil
                                }.disabled(locked)
                            }
                        }
                        FadedDetailText("Kun foto og beskrivelse sendes til PC’en ved start.")
                    }
                    PhotosPicker(selection: $photos, maxSelectionCount: mode.photos, selectionBehavior: .ordered,
                                 matching: .images) {
                        Label(mode.photos == 2 ? "Vælg start- og slutbillede" : "Vælg billede", systemImage: "photo")
                    }
                    .frame(minHeight: 44)
                    if loadingPhotos { ProgressView("Klargør billeder…") }
                    if preparedPhotos == photos, !prepared.isEmpty {
                        HStack(alignment: .top, spacing: FadedSpacing.m) {
                            ForEach(prepared.indices, id: \.self) { index in
                                let title = mode.photos == 2 ? (index == 0 ? "Start" : "Slut") : "Reference"
                                if let image = UIImage(data: prepared[index]) {
                                    VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                                        Image(uiImage: image).resizable().scaledToFit()
                                            .frame(maxWidth: 140, maxHeight: 105).accessibilityHidden(true)
                                        Text(title).font(.caption.weight(.medium))
                                    }
                                }
                            }
                        }
                        if prepared.count == 2 {
                            Button("Byt start og slut", systemImage: "arrow.left.arrow.right") {
                                prepared.swapAt(0, 1)
                            }.frame(minHeight: 44).disabled(locked || loadingPhotos)
                        }
                        FadedDetailText("De viste billeder sendes til din PC, når du starter.")
                    }
                }
                if mode?.ready == true, mode?.quickPreview == true {
                    Picker("Kliplængde", selection: $quickPreview) {
                        Text("Kort prøve · 2 sek.").tag(true)
                        Text("Fuld længde").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .disabled(locked)
                }
                Button(usesQuickPreview ? "Lav kort prøve på PC" : "Lav video på PC", systemImage: "play.fill", action: submit)
                    .buttonStyle(FadedButtonStyle(kind: .primary))
                    .disabled(!canSubmit)
                if submitting != nil, !loadingPreview { ProgressView("Sender til PC’en…") }
                else if let submitBlocker { FadedDetailText(submitBlocker) }
            }
        }
    }

    private func modelGuide(_ mode: PCStudioVideoCatalog.Mode) -> String {
        switch mode.id {
        case "ltx-text", "ltx-image": "Brug LTX til en hurtig prøve af motiv og bevægelse."
        case "wan22-text", "wan22-image": "Wan 2.2 giver højere opløsning og kan tage flere minutter."
        case "wan-image": "Wan 2.1 giver bevægelse i motivet. Beskriv én tydelig handling."
        case "wan-frames": "De to billeder bruges som start og slut. Beskriv bevægelsen imellem dem."
        case "animatediff": "Egner sig til at give et stillbillede lidt bevægelse."
        default: "Brug én tydelig handling for at give modellen et præcist mål."
        }
    }

    @ViewBuilder private var jobCard: some View {
        if let job {
            FadedCard {
                VStack(alignment: .leading, spacing: FadedSpacing.m) {
                    switch job.state {
                    case .working:
                        if let progress = job.samplingProgress, jobStatusNotice == nil {
                            ProgressView(value: Double(progress.step), total: Double(progress.total)) {
                                Text(job.statusTitle)
                            }
                        } else {
                            ProgressView(job.statusTitle)
                        }
                        if let created = job.createdAt, created.isFinite, created > 0 {
                            Text(Date(timeIntervalSince1970: created), style: .timer).font(.caption.monospacedDigit())
                        }
                        FadedDetailText(jobStatusNotice ?? job.message ?? (job.stage == "loading"
                            ? "Første klip kan bruge ekstra tid på at læse videomodellen og tekstmodellen ind."
                            : "Jobbet kører på PC’en. Du kan vende tilbage til det her."))
                        if let api, job.phase != "stopping" {
                            Button(cancelling ? "Stopper…" : "Annuller video", role: .destructive) {
                                guard !cancelling else { return }
                                cancelling = true
                                Task {
                                    defer { cancelling = false }
                                    do {
                                        try pcBotTools?.require("create_video", on: api.queueTargetID)
                                        try pcBotTools?.require("studio_video_status", on: api.queueTargetID)
                                        let updated = try await api.cancelStudioVideo(job.id)
                                        guard self.job?.id == job.id, self.job?.state == .working else { return }
                                        accept(updated, to: api)
                                    } catch {
                                        notice = "Stop er ikke bekræftet. Tjek PC-køen."
                                    }
                                }
                            }.disabled(cancelling || locked)
                        }
                    case .failed:
                        FadedSectionLabel(job.statusTitle)
                        FadedDetailText(job.message ?? "Videojobbet blev afbrudt eller udløb på PC’en. Tjek ComfyUI, og prøv igen.")
                        if let original = submittedPrompt(job) {
                            FadedSecondaryButton("Brug beskrivelsen igen", icon: "arrow.uturn.left") { prompt = original }
                        }
                    case .ready:
                        if let seed = job.seed {
                            Text("Seed · " + String(seed)).font(.caption.monospacedDigit()).textSelection(.enabled)
                            if let steps = job.renderSteps, let cfg = job.cfg {
                                FadedDetailText("\(steps) trin · CFG \(cfg.formatted())")
                            }
                            if job.mode == selected, mode?.sampling != nil {
                                Button("Genbrug seed") { seedInput = String(seed) }
                            }
                        }
                        FadedSectionLabel(submittedReceipt(job)?.preview == true ? "Din korte prøve er klar" : job.statusTitle)
                        if let duration = job.verifiedSeconds {
                            FadedDetailText(String(format: "%.1f sek. · kontrolleret videofil", duration))
                        }
                        if let message = job.message {
                            FadedDetailText(message)
                        }
                        if let player, let file {
                            VideoPlayer(player: player).aspectRatio(previewRatio, contentMode: .fit).frame(maxHeight: 420)
                                .clipShape(RoundedRectangle(cornerRadius: FadedRadius.medium))
                            StudioFrameTimeline(file: file, player: player).id(file)
                            if motionImage == nil, let target = catalog?.modes.first(where: { $0.ready && $0.photos == 1 }) {
                                Button("Brug dette øjeblik til næste scene", systemImage: "photo.on.rectangle") {
                                    player.pause()
                                    prepareContinuation(from: file, at: player.currentTime().seconds, target: target.id)
                                }
                                .disabled(locked || loadingPhotos || loading || pendingReceipt != nil)
                                .frame(minHeight: 44)
                                FadedDetailText("Sæt på pause ved startbilledet. Du starter selv næste scene.")
                            }
                            ShareLink(item: file) { Label("Del video", systemImage: "square.and.arrow.up") }.frame(minHeight: 44)
                            StudioClipTransferButton(url: file, title: "Video fra PC", onPause: { player.pause() })
                                .id(file.absoluteString).disabled(locked)
                            StudioVideoCameraButton(source: file, aspectRatio: previewRatio, beforeOpen: { player.pause() })
                                .id(file)
                            VideoVisualQualityReview(url: file, prompt: submittedPrompt(job), onSeek: { seconds in
                                player.pause()
                                player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
                            }, onApplyPrompt: { revised in
                                prompt = revised
                                notice = "Forslaget er lagt i beskrivelsen til dit næste forsøg."
                            })
                            .id(job.id)
                        } else if loadingPreview {
                            ProgressView("Henter video til forhåndsvisning…")
                        } else {
                            Button("Hent og forhåndsvis", systemImage: "play.rectangle") { loadVideo(job.id) }
                                .buttonStyle(FadedButtonStyle(kind: .primary))
                                .disabled(submitting != nil)
                        }
                        if let original = submittedReceipt(job), original.preview == true, mode?.quickPreview == true {
                            FadedSecondaryButton("Brug til fuld længde", icon: "arrow.up.right") {
                                prompt = original.prompt
                                quickPreview = false
                            }.disabled(locked)
                        }
                    }
                    if job.state != .working {
                        PCStudioDeleteControls(name: "videoen", hasLocal: file != nil, local: { clearFile() }, remote: { remove(job.id) })
                            .id("delete-\(job.id)")
                            .disabled(submitting != nil || loading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func submittedPrompt(_ job: PCStudioVideoJob) -> String? {
        submittedReceipt(job)?.prompt
    }

    private func submittedReceipt(_ job: PCStudioVideoJob) -> PCStudioVideoReceipt? {
        guard let receipt, receipt.id == UUID(uuidString: job.id) else { return nil }
        return receipt
    }

    private var usesQuickPreview: Bool { quickPreview && mode?.quickPreview == true }

    private func pendingCard(_ pending: PCStudioVideoReceipt) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("Det samme videojob")
                Text(pending.prompt).font(.subheadline).lineLimit(4)
                Text(pending.started, style: .relative).font(.caption.monospacedDigit())
                FadedDetailText(jobStatusNotice ?? "Henter kvittering fra PC’en. Tryk ikke på start igen.")
                FadedSecondaryButton("Tjek jobstatus", icon: "arrow.clockwise") { refresh += 1 }
                    .disabled(submitting != nil || loading)
                if missingReceipt {
                    if pendingInput?.id == pending.wireID {
                        FadedSecondaryButton("Send samme forsøg igen", icon: "arrow.up.circle") {
                            if let input = pendingInput, let api { send(input, tracking: pending, to: api) }
                        }.disabled(submitting != nil || loading)
                    }
                    Button("Luk forsøget") { dismissReceipt = true }.frame(minHeight: 44)
                        .disabled(submitting != nil || loading)
                }
            }
        }
    }

    private func reload() async {
        guard videoSource == "PC", let api else {
            reloadID = nil
            return
        }
        let request = UUID()
        reloadID = request
        defer { if reloadID == request { reloadID = nil } }
        notice = nil
        do {
            receipt = try receipts.read(for: api.queueTargetID)
            receiptUnavailable = false
        } catch {
            receiptUnavailable = true
            notice = "Appen kunne ikke læse det gemte videojob. Prøv at opdatere status igen."
            AppDiagnostics.record(error)
        }
        if let receipt { await checkExactJob(receipt.wireID, to: api) }
        guard !Task.isCancelled, reloadID == request else { return }
        do {
            try pcBotTools?.require("studio_video_models", on: api.queueTargetID)
            let current: PCStudioVideoCatalog = try await api.moduleJSON("studio-video", timeout: 45)
            try Task.checkCancellation()
            guard reloadID == request else { return }
            catalog = current
            chooseMode(in: current)
            if motionImage == nil, receipt == nil, !receiptUnavailable, let id = current.lastJob {
                await checkExactJob(id, to: api)
            }
        } catch is CancellationError {
        } catch APIError.http(404, _) {
            guard !Task.isCancelled, reloadID == request else { return }
            notice = "Opdatér FadedAI på PC’en for at få videogenerering."
        } catch {
            guard !Task.isCancelled, reloadID == request else { return }
            report(error)
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        guard items == photos, !Task.isCancelled else { return }
        prepared = []
        preparedPhotos = items
        guard !items.isEmpty else { loadingPhotos = false; return }
        loadingPhotos = true
        defer { if items == photos { loadingPhotos = false } }
        do {
            var images: [Data] = []
            for item in items {
                guard let photo = try await item.loadTransferable(type: StudioPhotoInput.self),
                      (1...1_000_000).contains(photo.data.count) else { throw APIError.input }
                images.append(photo.data)
            }
            try Task.checkCancellation()
            guard items == photos else { return }
            prepared = images
            continuationFrame = nil
            frameTime = nil
            notice = nil
        } catch is CancellationError {
        } catch { if items == photos { notice = "Ét af de valgte billeder kunne ikke læses. Vælg billederne igen." } }
    }

    private func submit() {
        if let scope = pcBotTools, !scope.allowed("create_video") || !scope.allowed("studio_video_status") {
            notice = "Slå både video og videostatus til for denne bot først."
            return
        }
        guard canSubmit, let api, let mode else { return }
        editing = false
        let next = PCStudioVideoReceipt(id: UUID(), prompt: idea, started: .now, preview: usesQuickPreview ? true : nil)
        let input = PCStudioVideoInput(id: next.wireID, mode: mode.id, prompt: next.prompt, photos: activeImages, preview: next.preview,
                                       aspect: catalog?.customAspect == true && aspect != "auto" ? aspect : nil,
                                       seed: mode.sampling == nil ? nil : parsedSeed,
                                       steps: mode.sampling?.adjustable == true ? customSteps : nil,
                                       cfg: mode.sampling?.adjustable == true ? customCFG : nil)
        do {
            try receipts.begin(next, for: api.queueTargetID)
        } catch {
            notice = "Dit jobnummer kunne ikke gemmes. Opdatér status før du starter igen."
            AppDiagnostics.record(error)
            return
        }
        if motionImage != nil {
            clearFile()
            job = nil
            motionJobID = next.id
        }
        send(input, tracking: next, to: api)
    }

    private func send(_ input: PCStudioVideoInput, tracking issued: PCStudioVideoReceipt, to api: LiveAPI) {
        guard submitting == nil, input.id == issued.wireID else { return }
        receipt = issued
        pendingInput = input
        missingReceipt = false
        notice = nil
        jobStatusNotice = nil
        submitting = Task {
            defer { submitting = nil }
            do {
                try pcBotTools?.require("create_video", on: api.queueTargetID)
                let created: PCStudioVideoJob = try await api.moduleJSON("studio-video",
                    upload: JSONEncoder().encode(input), timeout: 80, maximumBytes: 8_000)
                try Task.checkCancellation()
                guard UUID(uuidString: created.id) == issued.id else { throw APIError.malformed }
                accept(created, to: api)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                if let failure = error as? APIError {
                    switch failure {
                    case .http(401, _), .http(409, _), .http(422, _):
                        removeReceipt(issued, from: api)
                        report(error)
                        return
                    default: break
                    }
                }
                jobStatusNotice = "PC’en kan have modtaget jobbet. Appen tjekker det gemte jobnummer."
                AppDiagnostics.record(error)
            }
        }
    }

    private func watch(_ id: String) async {
        guard let api else { return }
        var failures = 0
        var interval = 1.0
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(failures == 0 ? interval : failures == 1 ? 12 : 25))
            } catch { return }
            guard submitting == nil else { continue }
            if await checkExactJob(id, to: api) { return }
            failures = jobStatusNotice == nil ? 0 : min(2, failures + 1)
            interval = 2.5
        }
    }

    /// Returns true only for a terminal job, a cancelled lookup, or a confirmed missing job ID.
    private func checkExactJob(_ id: String, to api: LiveAPI) async -> Bool {
        do {
            if let scope = pcBotTools, !scope.allowed("studio_video_status") || scope.target != api.queueTargetID {
                jobStatusNotice = "Videostatus er slået fra for denne bot."
                return true
            }
            let result = try await api.studioVideo(id)
            try Task.checkCancellation()
            if let receipt, receipt.wireID != id { return true }
            accept(result, to: api)
            return result.state != .working
        } catch is CancellationError { return true }
        catch APIError.http(404, let problem) where problem?.code == "NOT_FOUND" {
            guard !Task.isCancelled else { return true }
            if let receipt, receipt.wireID == id, !receipt.accepted {
                missingReceipt = true
                jobStatusNotice = "PC’en finder endnu ikke dette jobnummer. Tjek igen, eller luk forsøget."
            } else {
                if let receipt, receipt.wireID == id { removeReceipt(receipt, from: api) }
                if job?.id == id {
                    clearFile()
                    job = nil
                }
                notice = "Denne video ligger ikke længere på PC’en."
            }
            return true
        } catch {
            guard !Task.isCancelled else { return true }
            if jobStatusNotice == nil { AppDiagnostics.record(error) }
            jobStatusNotice = "Intet nyt svar fra PC’en. Jobbet kan stadig køre. Appen prøver at hente status igen."
            return false
        }
    }

    private func accept(_ result: PCStudioVideoJob, to api: LiveAPI) {
        if job?.id != result.id { clearFile() }
        job = result
        jobStatusNotice = nil
        missingReceipt = false
        observeStudioCompletion(result, target: api.queueTargetID)
        if var tracked = receipt, tracked.id == UUID(uuidString: result.id), !tracked.accepted {
            do { try receipts.confirm(tracked, for: api.queueTargetID) }
            catch { AppDiagnostics.record(error) }
            tracked.accepted = true
            receipt = tracked
            pendingInput = nil
        }
    }

    /// Mirrors Model.observeCompletions for PC studio jobs: a job id is
    /// remembered while it works, and a terminal observation of a remembered
    /// id posts through JobNotifications with the existing "video" /
    /// "video-failed" kinds, so the existing settings toggles and the video
    /// category apply. The notification is a fixed title only — never the
    /// prompt or any result content. Lumi-owned (private) scopes never
    /// notify: the bot scope is the privacy signal this view receives, the
    /// same guard the image studio applies to private work. Polling only
    /// runs while this view is alive, so a completion is reported when the
    /// app next observes it (on return, reload checks the saved receipt).
    private func observeStudioCompletion(_ result: PCStudioVideoJob, target: String) {
        guard pcBotTools?.owner != VillageBot.lumiID else { return }
        let kinds = ["video", "video-failed"]
        if result.state == .working {
            for kind in kinds {
                let key = AppStorageKeys.notificationsActive(kind, server: target)
                var active = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
                if active.insert(result.id).inserted {
                    UserDefaults.standard.set(Array(active), forKey: key)
                }
            }
            return
        }
        var wasActive = false
        for kind in kinds {
            let key = AppStorageKeys.notificationsActive(kind, server: target)
            var active = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
            if active.remove(result.id) != nil {
                wasActive = true
                UserDefaults.standard.set(Array(active), forKey: key)
            }
        }
        guard wasActive, result.phase != "cancelled" else { return }
        let kind = result.state == .ready ? "video" : "video-failed"
        let title = result.state == .ready ? "Din video er klar" : "Videoen blev ikke færdig"
        Task { await JobNotifications.shared.completed(kind: kind, server: target, id: result.id, title: title) }
    }

    private func forgetStudioCompletion(_ id: String, target: String) {
        for kind in ["video", "video-failed"] {
            let key = AppStorageKeys.notificationsActive(kind, server: target)
            var active = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
            if active.remove(id) != nil {
                UserDefaults.standard.set(Array(active), forKey: key)
            }
        }
    }

    private func forgetMissingReceipt() {
        guard let api, missingReceipt, let pending = pendingReceipt, submitting == nil else { return }
        removeReceipt(pending, from: api)
        refresh += 1
    }

    private func removeReceipt(_ tracked: PCStudioVideoReceipt, from api: LiveAPI) {
        do { try receipts.remove(tracked, for: api.queueTargetID) }
        catch {
            notice = "Det gemte forsøg kunne ikke fjernes. Opdatér status."
            AppDiagnostics.record(error)
            return
        }
        if receipt?.id == tracked.id { receipt = nil }
        pendingInput = nil
        missingReceipt = false
        jobStatusNotice = nil
    }

    private func prepareContinuation(from url: URL, at seconds: Double, target: String) {
        guard !locked, url == file, url.isFileURL, seconds.isFinite else { return }
        submitting = Task {
            defer { submitting = nil }
            do {
                let asset = AVURLAsset(url: url)
                let duration = try await asset.load(.duration).seconds
                guard let point = AssistantResultCheck.frameTime(seconds, duration: duration) else { throw APIError.unsafeVideo }
                let reader = AVAssetImageGenerator(asset: asset)
                reader.appliesPreferredTrackTransform = true
                reader.maximumSize = CGSize(width: 768, height: 768)
                reader.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
                reader.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
                defer { reader.cancelAllCGImageGeneration() }
                let sample = try await reader.image(at: CMTime(seconds: point, preferredTimescale: 600))
                try Task.checkCancellation()
                guard file == url, videoSource == "PC", sample.actualTime.seconds.isFinite,
                      catalog?.modes.contains(where: { $0.id == target && $0.ready && $0.photos == 1 }) == true,
                      let data = UIImage(cgImage: sample.image).jpegData(compressionQuality: 0.88),
                      data.count <= 1_000_000 else { throw APIError.input }
                try AssistantMediaCheck.image(bytes: data)
                requestedPhotos = 1; selected = target
                prepared = []; photos = []; preparedPhotos = []
                continuationFrame = data; frameTime = sample.actualTime.seconds
                notice = "Billedet ligger i Ny video på PC. Beskriv næste scene, og start den, når du er klar."
            } catch is CancellationError {
            } catch { notice = "Det valgte billede kunne ikke læses. Prøv et andet tidspunkt i klippet." }
        }
    }

    private func loadVideo(_ id: String) {
        guard let api, submitting == nil else { return }
        notice = nil
        loadingPreview = true
        submitting = Task {
            defer { submitting = nil; loadingPreview = false }
            do {
                let result = try await api.studioVideoFile(id)
                var retained = false
                defer { if !retained { try? Media(url: result, demo: false).discardTemporaryCopy() } }
                let displayRatio: CGFloat
                do {
                    try await AssistantMediaCheck.media(at: result, video: true, expectedDuration: job?.verifiedSeconds)
                    let asset = AVURLAsset(url: result)
                    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw APIError.unsafeVideo }
                    let size = try await track.load(.naturalSize)
                    let transform = try await track.load(.preferredTransform)
                    let pixels = CGRect(origin: .zero, size: size).applying(transform).size
                    guard pixels.width.isFinite, pixels.height.isFinite, pixels.width > 0, pixels.height > 0 else {
                        throw APIError.unsafeVideo
                    }
                    displayRatio = pixels.width / pixels.height
                } catch is CancellationError {
                    return
                } catch {
                    throw APIError.unsafeVideo
                }
                guard !Task.isCancelled, job?.id == id else { return }
                clearFile()
                file = result
                player = AVPlayer(url: result)
                previewRatio = displayRatio
                retained = true
            } catch is CancellationError {
            } catch { report(error) }
        }
    }

    private func clearFile() {
        continuationFrame = nil
        frameTime = nil
        player?.pause()
        player = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }

    private func remove(_ id: String) {
        guard let api, submitting == nil else { return }
        notice = nil
        submitting = Task {
            defer { submitting = nil }
            do {
                try await api.removeStudioResult("studio-video", id: id)
                try Task.checkCancellation()
                if job?.id == id {
                    if let receipt, receipt.id == UUID(uuidString: id) { removeReceipt(receipt, from: api) }
                    forgetStudioCompletion(id, target: api.queueTargetID)
                    clearFile()
                    job = nil
                    refresh += 1
                }
            } catch is CancellationError {
            } catch { report(error) }
        }
    }

    private func report(_ error: Error) {
        AppDiagnostics.record(error)
        if let failure = error as? APIError {
            if case .http(_, let problem) = failure, let message = problem?.message { notice = message }
            else { notice = failure.title }
        } else { notice = "PC’en svarede ikke. Opdatér status, og prøv igen." }
    }
}

/// Visual camera choices shared by the PC form and the iPhone panel. A
/// preset only rewrites the prompt text through StudioCameraPreset (one
/// positive camera sentence, removable by tapping the chip again); the
/// caption says plainly that it is prompt wording, not an engine setting.
@MainActor struct StudioCameraPresetPicker: View {
    @Binding var prompt: String
    var disabled = false
    @Environment(\.fadedPalette) private var palette

    private var selected: StudioCameraPreset? { StudioCameraPreset.detected(in: prompt) }

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            FadedSectionLabel("Kamera")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: FadedSpacing.s) {
                    ForEach(StudioCameraPreset.allCases) { preset in
                        chip(preset)
                    }
                }
            }
            FadedDetailText("Kameravalget skrives ind i beskrivelsen som tekst. Det er ikke en indstilling i videomotoren.")
        }
    }

    private func chip(_ preset: StudioCameraPreset) -> some View {
        let isSelected = selected == preset
        return Button {
            if isSelected {
                prompt = StudioCameraPreset.removingCameraPhrases(from: prompt)
            } else {
                prompt = preset.applying(to: prompt)
            }
        } label: {
            Label(preset.title, systemImage: preset.systemImage)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(isSelected ? palette.cyan.opacity(0.25) : palette.raised, in: Capsule())
                .overlay { Capsule().stroke(isSelected ? palette.cyan : palette.border) }
                .foregroundStyle(palette.text)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

@MainActor struct StudioVideoPromptCoach: View {
    @Binding var prompt: String
    let photoCount: Int
    let rendering: Bool
    @AppStorage(AppStorageKeys.phoneModel) private var phoneModel = "apple"
    @State private var suggestion: String?
    @State private var task: Task<Void, Never>?
    @State private var note: String?

    private var idea: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if task != nil {
                HStack {
                    ProgressView("Forbedrer beskrivelsen på iPhone")
                    Button("Stop") { task?.cancel() }.frame(minHeight: 44)
                }
            } else {
                Button("Få et mere præcist forslag på iPhone", systemImage: "sparkles", action: improve)
                    .frame(minHeight: 44).disabled(idea.isEmpty || idea.count > 1_000 || rendering)
            }
            if let suggestion {
                FadedDetailText(suggestion)
                ViewThatFits(in: .horizontal) {
                    HStack { proposalActions(suggestion) }
                    VStack(alignment: .leading) { proposalActions(suggestion) }
                }.disabled(rendering)
            }
            if let note { FadedDetailText(note) }
        }
        .onChange(of: idea) { clear() }
        .onChange(of: photoCount) { clear() }
        .onChange(of: rendering) { if rendering { clear() } }
        .onDisappear { task?.cancel() }
    }

    @ViewBuilder private func proposalActions(_ text: String) -> some View {
        Button("Brug forslaget") { prompt = text; suggestion = nil }
            .buttonStyle(.borderedProminent).frame(minHeight: 44)
        Button("Behold min tekst") { suggestion = nil }
            .buttonStyle(.bordered).frame(minHeight: 44)
    }

    private func clear() {
        task?.cancel()
        suggestion = nil
        note = nil
    }

    private func improve() {
        guard task == nil, !idea.isEmpty, idea.count <= 1_000 else { return }
        guard PhoneModels.isReady(phoneModel) else {
            note = "Vælg en lokal tekstmodel under Indstillinger → AI-modeller for at få forslag."
            return
        }
        let original = idea
        let references = photoCount
        let driver = AgentReplyDriver(provider: .phone, model: phoneModel)
        note = nil
        suggestion = nil
        task = Task {
            defer { task = nil }
            do {
                let raw = try await driver.respond(to: "Antal referencebilleder: \(references)\nBrugerens beskrivelse:\n" + original,
                    original: original, instructions: PCVideoPromptDraft.instructions, history: [],
                    usesTools: false, showsPartialText: false) { _ in }
                try Task.checkCancellation()
                guard idea == original else { return }
                suggestion = PCVideoPromptDraft.refinement(raw)
                if suggestion == nil { note = "Modellen gav ikke et brugbart forslag. Din tekst er bevaret." }
            } catch is CancellationError {
            } catch {
                guard idea == original, !Task.isCancelled else { return }
                note = "iPhone kunne ikke lave et forslag lige nu. Du kan fortsætte med din egen tekst."
                AppDiagnostics.record(error)
            }
        }
    }
}

extension LiveAPI {
    func removeStudioResult(_ route: String, id: String) async throws {
        guard let id = UUID(uuidString: id) else { throw APIError.input }
        struct Receipt: Decodable { let ok: Bool }
        let receipt: Receipt = try await moduleJSON("\(route)/\(id.uuidString.lowercased())/remove",
                                                    upload: Data("{}".utf8), timeout: 25, maximumBytes: 8_000)
        guard receipt.ok else { throw APIError.malformed }
    }

    func cancelStudioVideo(_ id: String) async throws -> PCStudioVideoJob {
        guard let requested = UUID(uuidString: id) else { throw APIError.input }
        let result: PCStudioVideoJob = try await moduleJSON("studio-video/\(id)/cancel",
            upload: Data("{}".utf8), timeout: 35, maximumBytes: 8_000)
        guard UUID(uuidString: result.id) == requested else { throw APIError.malformed }
        return result
    }

    func studioVideo(_ id: String) async throws -> PCStudioVideoJob {
        guard let requested = UUID(uuidString: id) else { throw APIError.input }
        let job: PCStudioVideoJob = try await moduleJSON("studio-video/\(id)", timeout: 18, maximumBytes: 8_000)
        guard UUID(uuidString: job.id) == requested else { throw APIError.malformed }
        return job
    }

    func studioVideoFile(_ id: String) async throws -> URL {
        guard UUID(uuidString: id) != nil else { throw APIError.input }
        let url = server.origin.appending(path: "api/modules/v1/studio-video/\(id)/file")
        return try await downloadVideo(at: url)
    }
}

private struct PCStudioMeshCatalog: Decodable {
    let modes: [PCStudioVideoCatalog.Mode]
    let lastJob: PCStudioVideoJob?

    var shapeModes: [PCStudioVideoCatalog.Mode] {
        modes.filter { $0.id == "shape-text" || $0.id == "shape-image" }
    }
}

private struct PCStudioMeshInput: Encodable {
    let id = UUID().uuidString.lowercased()
    let mode: String
    let prompt: String
    let photo: Data?
}

@MainActor struct PCMeshGenerationView: View {
    let api: LiveAPI?
    @Environment(\.scenePhase) private var phase
    @State private var catalog: PCStudioMeshCatalog?
    @State private var model = ""
    @State private var prompt = ""
    @State private var photo: PhotosPickerItem?
    @State private var prepared: Data?
    @State private var preparedItem: PhotosPickerItem?
    @State private var job: PCStudioVideoJob?
    @State private var pending: PCStudioMeshInput?
    @State private var action: Task<Void, Never>?
    @State private var loadingCatalog = false
    @State private var notice: String?
    @State private var preview: URL?
    @State private var file: URL?
    @State private var refresh = 0

    private var mode: PCStudioVideoCatalog.Mode? { catalog?.shapeModes.first { $0.id == model } }
    private var text: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var pollKey: String? {
        guard phase == .active, let job, job.state == .working else { return nil }
        return job.id + ":" + String(refresh)
    }
    private var canStart: Bool {
        guard let mode, mode.ready, !loadingCatalog, action == nil, pending == nil, job?.state != .working else { return false }
        return mode.photos == 0 ? (1...1_000).contains(text.count) : prepared != nil && preparedItem == photo
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                if api == nil {
                    FadedEmptyState(icon: "desktopcomputer", title: "Forbind til din PC",
                                    detail: "Par din iPhone med FadedAI for at generere en 3D-model.")
                } else if let catalog {
                    FadedCard {
                        VStack(alignment: .leading, spacing: FadedSpacing.m) {
                            Picker("3D-model", selection: $model) {
                                ForEach(catalog.shapeModes) { Text($0.title).tag($0.id) }
                            }
                            .disabled(pending != nil || action != nil)
                            if mode?.photos == 1 {
                                let title = prepared == nil ? "Vælg referencebillede" : "Skift referencebillede"
                                PhotosPicker(selection: $photo, matching: .images) {
                                    Label(title, systemImage: "photo")
                                }
                                .disabled(pending != nil || action != nil)
                                FadedDetailText("Billedet sendes til den parrede PC, når du starter.")
                            } else {
                                TextField("Beskriv det, du vil lave", text: $prompt, axis: .vertical)
                                    .lineLimit(3...5)
                                    .disabled(pending != nil || action != nil)
                            }
                            if let mode, !mode.ready {
                                FadedDetailText("Mangler på PC’en: " + mode.missing.joined(separator: ", "))
                            }
                            if let pending {
                                FadedSecondaryButton("Prøv samme afsendelse igen", icon: "arrow.clockwise") { submit(pending) }
                                    .disabled(action != nil)
                                Button("Ryd afsendelse") { self.pending = nil; refresh += 1 }.disabled(action != nil)
                            } else {
                                FadedPrimaryButton("Lav 3D-model", icon: "cube.fill", action: start)
                                    .disabled(!canStart)
                            }
                        }
                    }
                    jobStatus
                }
                if loadingCatalog { ProgressView("Tjekker 3D-modeller på PC’en…") }
                if let notice { FadedToast(notice, tone: .info) }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .navigationTitle("Generér 3D")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Opdatér PC-status", systemImage: "arrow.clockwise") { refresh += 1 }
                .disabled(api == nil || action != nil || loadingCatalog)
        }
        .onChange(of: model) { photo = nil; prepared = nil; preparedItem = nil }
        .task(id: photo) { await loadPhoto(photo) }
        .task(id: refresh) { await reload() }
        .task(id: pollKey) {
            if pollKey != nil, let job { await watch(job.id) }
        }
        .quickLookPreview($preview)
        .onDisappear { action?.cancel(); clearFile() }
    }

    @ViewBuilder private var jobStatus: some View {
        if let job {
            switch job.state {
            case .working: ProgressView("PC’en laver 3D-modellen…")
            case .failed: FadedDetailText("PC’en kunne ikke lave modellen. Tjek modelinstallationen, og prøv igen.")
            case .ready:
                if let file {
                    Button("Se 3D-model", systemImage: "cube") { preview = file }
                    ShareLink(item: file) { Label("Gem eller del model", systemImage: "square.and.arrow.up") }
                } else {
                    Button("Hent 3D-model", systemImage: "arrow.down.circle") { download(job.id) }
                        .disabled(action != nil)
                }
            }
            if job.state != .working {
                PCStudioDeleteControls(name: "3D-modellen", hasLocal: file != nil, local: { clearFile() }, remote: { remove(job.id) })
                    .id(job.id)
                    .disabled(action != nil || loadingCatalog)
            }
        }
    }

    private func reload() async {
        guard let api else { return }
        loadingCatalog = true
        defer { loadingCatalog = false }
        do {
            let current: PCStudioMeshCatalog = try await api.moduleJSON("studio-3d", timeout: 18)
            try Task.checkCancellation()
            catalog = current
            if !current.shapeModes.contains(where: { $0.id == model }) {
                model = current.shapeModes.first(where: \.ready)?.id ?? current.shapeModes.first?.id ?? ""
            }
            if job?.id != current.lastJob?.id { clearFile() }
            job = current.lastJob
            if pending?.id == job?.id { pending = nil }
            notice = nil
        } catch is CancellationError {
        } catch APIError.http(404, _) {
            notice = "Opdatér FadedAI på PC’en for at se 3D-motorerne."
        } catch { report(error) }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard !Task.isCancelled, photo == item else { return }
        prepared = nil
        preparedItem = nil
        guard let item else { return }
        do {
            guard let input = try await item.loadTransferable(type: StudioPhotoInput.self),
                  (1...1_000_000).contains(input.data.count) else { throw APIError.input }
            try Task.checkCancellation()
            guard photo == item else { return }
            prepared = input.data
            preparedItem = item
            notice = nil
        } catch is CancellationError {
        } catch { if photo == item { notice = "Vælg et andet referencebillede." } }
    }

    private func start() {
        guard canStart, let mode else { return }
        submit(PCStudioMeshInput(mode: mode.id, prompt: mode.photos == 0 ? text : "",
                                photo: mode.photos == 1 ? prepared : nil))
    }

    private func submit(_ input: PCStudioMeshInput) {
        guard let api, action == nil else { return }
        pending = input
        notice = nil
        action = Task {
            defer { action = nil }
            do {
                let result: PCStudioVideoJob = try await api.moduleJSON("studio-3d",
                    upload: JSONEncoder().encode(input), timeout: 25, maximumBytes: 8_000)
                try Task.checkCancellation()
                clearFile()
                job = result
                pending = nil
            } catch is CancellationError {
            } catch {
                report(error)
                if case APIError.http(let status, _) = error, [401, 409, 413, 422, 503].contains(status) { pending = nil }
            }
        }
    }

    private func watch(_ id: String) async {
        guard let api, UUID(uuidString: id) != nil else { return }
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(5))
                let result: PCStudioVideoJob = try await api.moduleJSON("studio-3d/\(id)", timeout: 15, maximumBytes: 8_000)
                try Task.checkCancellation()
                guard job?.id == id else { return }
                job = result
                notice = nil
                if result.state != .working { return }
            } catch is CancellationError { return }
            catch { report(error); return }
        }
    }

    private func download(_ id: String) {
        guard let api, let uuid = UUID(uuidString: id), action == nil else { return }
        action = Task {
            defer { action = nil }
            do {
                let result = try await api.downloadStudioMesh(uuid)
                guard !Task.isCancelled, job?.id == id else {
                    try? FileManager.default.removeItem(at: result)
                    return
                }
                clearFile()
                file = result
                preview = result
            } catch is CancellationError {
            } catch { report(error) }
        }
    }

    private func clearFile() {
        preview = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }

    private func remove(_ id: String) {
        guard let api, action == nil else { return }
        notice = nil
        action = Task {
            defer { action = nil }
            do {
                try await api.removeStudioResult("studio-3d", id: id)
                try Task.checkCancellation()
                if job?.id == id {
                    clearFile()
                    job = nil
                    refresh += 1
                }
            } catch is CancellationError {
            } catch { report(error) }
        }
    }

    private func report(_ error: Error) {
        if case APIError.http(_, let problem) = error, let message = problem?.message { notice = message }
        else { notice = "PC’en svarede ikke. Opdatér status, og prøv igen." }
    }
}


/// Paired PC only. The server lists no prompts, local paths or private Lumi jobs.
@MainActor struct PCStudioHistory: View {
    private struct Listing: Decodable { let jobs: [PCStudioVideoJob] }
    let api: LiveAPI
    let queueOnly: Bool
    var visibleIDs: (Set<String>) -> Void = { _ in }
    @Environment(\.scenePhase) private var phase
    @Environment(\.pcBotTools) private var scope
    @State private var jobs: [PCStudioVideoJob] = []
    @State private var issue: String?
    @State private var activeID: String?
    @State private var file: URL?
    @State private var player: AVPlayer?
    @State private var refresh = UUID()
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if !jobs.isEmpty || issue != nil {
                HStack {
                    FadedSectionLabel(queueOnly ? "PC · Videokø" : "Videoer på PC")
                    Spacer()
                    Button("Opdatér", systemImage: "arrow.clockwise") { issue = nil; refresh = UUID() }
                        .labelStyle(.iconOnly)
                }
                if let issue { FadedDetailText(issue) }
                ForEach(Array(jobs.prefix(expanded ? 100 : 5)), id: \.id) { job in
                    HStack {
                        Image(systemName: "film")
                        VStack(alignment: .leading) {
                            Text(job.mode).font(.headline)
                            Text(job.statusTitle).font(.caption)
                            if let created = job.createdAt {
                                Text(Date(timeIntervalSince1970: created), format: .dateTime.day().month().hour().minute())
                                    .font(.caption)
                            }
                        }
                        Spacer()
                        if job.state == .ready {
                            Button("Afspil", systemImage: "play.circle") { act(job) }
                        } else if job.state == .working, job.phase != "stopping" {
                            Button("Stop", role: .destructive) { act(job) }
                        }
                    }.disabled(activeID != nil)
                }
                if jobs.count > 5 {
                    Button(expanded ? "Vis færre" : "Vis flere") { expanded.toggle() }
                }
                if let player, let file {
                    VideoPlayer(player: player).aspectRatio(16/9, contentMode: .fit)
                    ShareLink(item: file) { Label("Gem eller del", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .buttonStyle(.borderless)
        .task(id: "\(api.queueTargetID)-\(refresh)-\(phase)") {
            guard phase == .active, scope?.owner != VillageBot.lumiID else { return }
            repeat {
                do {
                    try scope?.require("studio_video_status", on: api.queueTargetID)
                    let result: Listing = try await api.moduleJSON("studio-video/history", timeout: 30, maximumBytes: 160_000)
                    try Task.checkCancellation()
                    jobs = result.jobs.filter { job in
                        guard UUID(uuidString: job.id) != nil else { return false }
                        if !queueOnly { return job.state == .ready }
                        let wan = job.mode.hasPrefix("ti2v_") || job.mode.hasPrefix("t2v_")
                        return job.state == .working || (wan && job.state == .failed && (job.createdAt ?? 0) > Date.now.timeIntervalSince1970 - 3600)
                    }
                } catch is CancellationError { return }
                catch {
                    if !Task.isCancelled { issue = "Videolisten kunne ikke opdateres. Tjek PC-broen." }
                    return
                }
                if !queueOnly { return }
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
            } while !Task.isCancelled
        }
        .onChange(of: jobs.map(\.id), initial: true) { _, ids in visibleIDs(Set(ids)) }
        .onDisappear { activeID = nil; clearPreview() }
        .onChange(of: api.queueTargetID) { _, _ in
            activeID = nil; jobs = []; issue = nil; clearPreview()
        }
    }

    private func clearPreview() {
        player?.pause()
        player = nil
        if let file { try? Media(url: file, demo: false).discardTemporaryCopy() }
        file = nil
    }

    private func act(_ job: PCStudioVideoJob) {
        guard activeID == nil else { return }
        activeID = job.id
        issue = nil
        Task {
            defer { if activeID == job.id { activeID = nil } }
            do {
                try scope?.require("studio_video_status", on: api.queueTargetID)
                if job.state == .working {
                    try scope?.require("create_video", on: api.queueTargetID)
                    _ = try await api.cancelStudioVideo(job.id)
                    refresh = UUID()
                } else {
                    let result = try await api.studioVideoFile(job.id)
                    var retained = false
                    defer { if !retained { try? Media(url: result, demo: false).discardTemporaryCopy() } }
                    try await AssistantMediaCheck.media(at: result, video: true, expectedDuration: job.verifiedSeconds)
                    guard activeID == job.id else { return }
                    clearPreview()
                    retained = true
                    file = result
                    let playback = AVPlayer(url: result)
                    player = playback
                    playback.play()
                }
            } catch {
                if activeID == job.id { issue = job.state == .working ? "Stop er ikke bekræftet." : "Videoen kunne ikke hentes." }
            }
        }
    }
}
