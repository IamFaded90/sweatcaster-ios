import ImageIO
import Kingfisher
import PhotosUI
import SwiftUI
import UIKit

/// Only ordinary gallery originals can supply a thumbnail. No disk storage is opened.
@MainActor final class StudioGalleryThumbnailCache {
    static let shared = StudioGalleryThumbnailCache()
    private struct Version: Equatable, Sendable {
        let size: Int
        let modified: Date
        let inode: UInt64
    }
    private struct Preview: CacheCostCalculable, Sendable {
        let version: Version
        let image: CGImage
        var cacheCost: Int { image.bytesPerRow * image.height }
    }
    private let storage = MemoryStorage.Backend<Preview>(config: .init(totalCostLimit: 12 * 1_048_576))
    private var generation = UUID()

    enum Size: Int, CaseIterable, Sendable {
        case thumbnail = 384, workbench = 1280
        func key(_ url: URL) -> String { "\(rawValue):" + url.path }
    }

    func image(for file: URL, in folder: URL, size: Size = .thumbnail,
               decode: (@Sendable (URL) -> CGImage?)? = nil) async -> CGImage? {
        await galleryImage(for: file, in: folder, size: size, decode: decode, onDecode: {})
    }

    func galleryImage(for file: URL, in folder: URL, size: Size = .thumbnail,
                      decode: (@Sendable (URL) -> CGImage?)? = nil, onDecode: @MainActor () -> Void) async -> CGImage? {
        guard !Task.isCancelled, file.isFileURL, file.pathExtension.lowercased() == "png",
              file.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path,
              let source = try? LocalFileStore.safeWriteURL(file, within: folder),
              let version = Self.version(of: source) else { return nil }
        let key = size.key(source)
        if let cached = storage.value(forKey: key), cached.version == version { return cached.image }
        let ticket = generation
        onDecode()
        let reader = Task.detached(priority: .utility) { () -> CGImage? in
            guard !Task.isCancelled else { return nil }
            if let decode { return decode(source) }
            return Self.decode(source, size: size)
        }
        let image = await withTaskCancellationHandler { await reader.value } onCancel: { reader.cancel() }
        guard !Task.isCancelled, ticket == generation, let image,
              Self.version(of: source) == version else { return nil }
        storage.store(value: Preview(version: version, image: image), forKey: key)
        return image
    }

    func remove(_ file: URL) {
        guard let source = try? LocalFileStore.safeWriteURL(file, within: file.deletingLastPathComponent()) else { return }
        for size in Size.allCases { storage.remove(forKey: size.key(source)) }
    }

    func clear() {
        generation = UUID()
        storage.removeAll()
    }

    private static func version(of file: URL) -> Version? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let bytes = attributes[.size] as? NSNumber, (1...80_000_000).contains(bytes.intValue),
              let date = attributes[.modificationDate] as? Date,
              let number = attributes[.systemFileNumber] as? NSNumber else { return nil }
        return Version(size: bytes.intValue, modified: date, inode: number.uint64Value)
    }

    nonisolated static func decode(_ file: URL, size: Size = .thumbnail) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size.rawValue
        ] as CFDictionary)
    }
}

enum StudioPCImageModel: String, CaseIterable, Identifiable {
    case realvis, pony, flux2, flux2Adult = "flux2-adult"
    var id: Self { self }
    var isFlux: Bool { self == .flux2 || self == .flux2Adult }
    var title: String {
        switch self {
        case .realvis: "RealVisXL"
        case .pony: "CyberRealistic Pony · voksen"
        case .flux2: "FLUX 2 · redigering"
        case .flux2Adult: "FLUX 2 · voksen"
        }
    }
}

enum StudioPCImageCatalog {
    case checking
    case unreachable
    case available(flux: Bool, adult: Bool, pony: Bool)

    static func inspect(_ api: LiveAPI) async -> Self {
        do {
            let (flux, adult, pony) = try await api.privateStudioFluxAvailable()
            return .available(flux: flux, adult: adult, pony: pony)
        } catch {
            return .unreachable
        }
    }

    func allows(_ model: StudioPCImageModel) -> Bool {
        // Preserve access to the old RealVisXL route on existing PC installs.
        if model == .realvis { return true }
        guard case let .available(flux, adult, pony) = self else { return false }
        switch model {
        case .realvis: return true
        case .flux2: return flux
        case .flux2Adult: return adult
        case .pony: return pony
        }
    }

    /// Ærlig statustekst til modeloversigten (registeret). Ændrer ikke
    /// `allows`: RealVisXL-ruten åbnes uden forudgående tjek, så dens status
    /// fremstår ikke som bekræftet — den kendes først ved en generering.
    func registryStatus(for model: StudioPCImageModel) -> String {
        if model == .realvis { return "Status bekræftes først ved generering" }
        switch self {
        case .checking: return "Tjekker status på PC’en…"
        case .unreachable: return "Status kunne ikke tjekkes — ingen forbindelse til PC’en"
        case .available: return allows(model) ? "Tilgængelig på PC’en" : "Ikke klar på PC’en"
        }
    }

    func pairModel(preferred: StudioPCImageModel) -> StudioPCImageModel? {
        if preferred.isFlux && allows(preferred) { return preferred }
        return [.flux2, .flux2Adult].first(where: allows)
    }

    var showsRetry: Bool {
        switch self {
        case .checking: return false
        case .unreachable: return true
        case let .available(flux, adult, pony): return !flux || !adult || !pony
        }
    }

    func blocker(for model: StudioPCImageModel) -> String? {
        guard !allows(model) else { return nil }
        switch self {
        case .checking: return "Tjekker billedmodeller på PC’en…"
        case .unreachable: return "Kunne ikke tjekke modellerne. Tjek forbindelsen til PC’en."
        case .available: return "\(model.title) er ikke klar. Tjek billedmotoren, eller vælg en anden model."
        }
    }
}

struct StudioPCImageModelPicker: View {
    @Binding var selection: StudioPCImageModel
    let catalog: StudioPCImageCatalog
    let refresh: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private func image(_ model: StudioPCImageModel) -> Image? {
        switch model {
        case .realvis: MuseTool.camera.artwork
        case .pony: MuseTool.dawn.artwork
        case .flux2: MuseTool.sketch.artwork
        case .flux2Adult: MuseTool.pop.artwork
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Billedmodel på PC", systemImage: "desktopcomputer").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 220 : 128), spacing: 10)], spacing: 10) {
                ForEach(StudioPCImageModel.allCases) { model in
                    let allowed = catalog.allows(model)
                    Button { selection = model } label: {
                        LumiStudioTile(title: model.title, symbol: model.isFlux ? "paintbrush" : "camera",
                                       picture: image(model), subtitle: allowed ? nil : "Ikke klar",
                                       height: 118, selected: selection == model)
                    }
                    .buttonStyle(MusePress()).disabled(!allowed)
                }
            }
            if catalog.showsRetry {
                Button("Kontrollér PC igen", systemImage: "arrow.clockwise", action: refresh)
                    .frame(minHeight: 44)
            }
        }
    }
}

/// Samlet oversigt over alle billedmodeller på tværs af iPhone, PC og cloud.
/// Viser kun fakta, der står i koden: telefonmodellernes størrelse og
/// indstillinger kommer fra `StudioImageModel`, PC-status fra
/// `StudioPCImageCatalog`, WanGP-profilernes navne fra
/// `PCMediaProfiles.Kind.choices` (deres status hentes og vises af
/// `PCMediaProfiles` selv — her duplikeres hverken hentning eller visning),
/// og cloud-status fra `NvidiaCloudAccount.enabled`. Ingen hastighed er
/// målt i produktionskoden, så det står ærligt på hver række.
@MainActor struct StudioImageModelRegistryView: View {
    let pcAPI: LiveAPI?
    @ObservedObject private var nvidiaAccount = NvidiaCloudAccount.shared
    @State private var pcCatalog: StudioPCImageCatalog?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FadedSectionHeader("Alle billedmodeller",
                               detail: "Samlet oversigt over billedmodeller på iPhone, PC og i cloud.")
            ForEach(StudioImageModel.allCases) { model in phoneRow(model) }
            ForEach(StudioPCImageModel.allCases) { model in pcRow(model) }
            ForEach(PCMediaProfiles.Kind.image.choices, id: \.0) { choice in wanGPRow(choice) }
            if let pcAPI {
                // Genbruger den eksisterende PC-hentning og -visning af
                // profilerne (samme knap og ark som i billedstudiet).
                PCMediaProfiles(kind: .image, api: pcAPI, scope: nil, initialPrompt: "")
            }
            cloudRow
        }
        .task(id: pcAPI?.queueTargetID) {
            guard let pcAPI else { pcCatalog = nil; return }
            let catalog = await StudioPCImageCatalog.inspect(pcAPI)
            if !Task.isCancelled { pcCatalog = catalog }
        }
    }

    private func phoneRow(_ model: StudioImageModel) -> some View {
        let elapsed = UserDefaults.standard.double(forKey: "studio.lastImageSeconds." + model.id)
        let bytes = model.downloadFiles.reduce(Int64(0)) { $0 + $1.bytes }
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal)
        return registryRow(
            title: model.title, location: "iPhone",
            lines: [
                "Opgaver: Generering og redigering med referencebillede",
                "Download: Ca. \(size) at hente",
                model.isInstalled ? "Status: Installeret på iPhone" : "Status: Ikke hentet til iPhone",
                "Indstillinger: \(model.renderSize) × \(model.renderSize) · \(model.renderSteps) trin ved generering",
                elapsed > 0 ? "Seneste billede på iPhone · " + String(format: "%.1f sek.", elapsed) : "Hastighed er ikke målt"
            ])
    }

    private func pcRow(_ model: StudioPCImageModel) -> some View {
        var lines = [
            "Opgaver: Generering og redigering med referencebillede",
            "Download: Størrelse oplyses af PC’en",
            "Status: \(pcStatusText(for: model))"
        ]
        // Den negative prompt har ingen virkning på PC-FLUX: motoren
        // nulstiller den (ConditioningZeroOut) — det skal stå på rækken.
        if model.isFlux { lines.append("Negativ prompt virker ikke på denne motor") }
        lines.append("Hastighed er ikke målt")
        return registryRow(title: model.title + " · PC", location: "PC", lines: lines)
    }

    private func pcStatusText(for model: StudioPCImageModel) -> String {
        if model == .realvis { return "Status bekræftes først ved generering" }
        guard pcAPI != nil else { return "Ingen PC forbundet — status er ikke tjekket" }
        guard let pcCatalog else { return "Tjekker status på PC’en…" }
        return pcCatalog.registryStatus(for: model)
    }

    /// Indstillingerne spejler PCProfileEditor.details i SongStudioAPI.swift
    /// (512 × 512 med profilens trintal); den fil ejes af et andet hold.
    private func wanGPSettings(for id: String) -> String? {
        if id == "flux2_klein_4b" { return "512 × 512 · 4 trin" }
        if id == "flux3_klein" { return "512 × 512 · 16 trin" }
        if id == "qwen_image_21_turbo_7B" { return "512 × 512 · 8 trin" }
        return nil
    }

    private func wanGPRow(_ choice: (String, String)) -> some View {
        let settings = wanGPSettings(for: choice.0)
        var lines = [
            "Opgaver: Generering fra tekst",
            "Download: Størrelse oplyses af PC’en",
            pcAPI == nil
                ? "Status: Ingen PC forbundet — profilen hentes først fra PC’en"
                : "Status: Hentes fra PC’en — se »Flere modeller på PC« herunder"
        ]
        if let settings { lines.append("Indstillinger: \(settings)") }
        lines.append("Hastighed er ikke målt")
        // Vej og udbyder i visningsnavnet, så profilen ikke forveksles med
        // NVIDIA-modellen "FLUX 3 Image Klein · Cloud (NVIDIA)".
        let title = choice.0 == "flux3_klein" ? "FLUX.3 Klein · PC" : choice.1
        return registryRow(title: title, location: "PC · WanGP", lines: lines)
    }

    private var cloudRow: some View {
        registryRow(
            title: NvidiaCloud.imageTitle, location: "Cloud",
            lines: [
                "Opgaver: Generering fra tekst",
                "Download: Størrelse oplyses af udbyderen",
                nvidiaAccount.enabled ? "Status: NVIDIA er forbundet" : "Status: NVIDIA er ikke forbundet",
                "Indstillinger: 1024 × 1024 · 24 trin",
                "Hastighed er ikke målt"
            ])
    }

    private func registryRow(title: String, location: String, lines: [String]) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: "photo").font(.headline)
                FadedDetailText("Placering: \(location)")
                ForEach(lines, id: \.self) { line in FadedDetailText(line) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension OfflineStudio {
    func privateTurn(_ turn: PrivateChatTurn) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Spacer(minLength: studioTypeSize.isAccessibilitySize ? 12 : 44)
                VStack(alignment: .trailing, spacing: 6) {
                    if let photo = sentChatPhotos[turn.id] { ChatPhotoPreview(data: photo) }
                    if privateSession {
                        Text(turn.prompt).font(.body).foregroundStyle(Color.white).textSelection(.disabled)
                    } else {
                        Text(turn.prompt).font(.body).foregroundStyle(FadedColors.deep).textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 15).padding(.vertical, 11)
                .background {
                    if privateSession {
                        ChatUserSurface(privateMode: true)
                    } else {
                        RoundedRectangle(cornerRadius: 20).fill(FadedBrand.gradient)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if privateSession {
                        FadedArtwork(.mark).frame(width: 24, height: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(configuredPrivateBot?.name ?? "Lumi").font(.headline)
                            if let source = turn.source {
                                Text(source).font(.caption).foregroundStyle(palette.secondary)
                            }
                        }
                    } else {
                        Label(turn.source ?? "Privat bot", systemImage: turn.imageName == nil ? "iphone" : "photo")
                            .font(.caption.bold()).foregroundStyle(palette.isDark ? FadedBrand.sky : palette.text)
                    }
                    Spacer(minLength: 0)
                    Menu("Beskedhandlinger", systemImage: "ellipsis") {
                        if !turn.reply.isEmpty {
                            Button("Kopiér svar", systemImage: "doc.on.doc") { copyStudioReply(turn.reply) }
                        }
                        if privateSession {
                            Button("Kopiér din besked", systemImage: "doc.on.doc") { copyStudioReply(turn.prompt) }
                        }
                        Button("Brug beskeden som kladde", systemImage: "square.and.pencil") {
                            prompt = turn.prompt; promptFocused = true
                        }.disabled(task != nil || hasPrompt)
                        Button("Slet samtaleled", systemImage: "trash", role: .destructive) { deleteTurn(turn.id) }
                            .disabled(task != nil)
                    }.frame(minWidth: 44, minHeight: 44)
                }
                if turn.reply.isEmpty, chatWorkID == turn.id {
                    if privateSession {
                        Text("Svarer…").font(.footnote).foregroundStyle(palette.secondary)
                            .accessibilityAddTraits(.updatesFrequently)
                    } else {
                        ProgressView("Svarer på iPhone…").font(.footnote)
                    }
                }
                if !turn.reply.isEmpty {
                    ChatTranscriptView(reply: turn.reply, privatePresentation: privateSession, streaming: chatWorkID == turn.id)
                        .padding(.leading, privateSession ? 13 : 0)
                        .overlay(alignment: .leading) {
                            if privateSession { ChatReplyStripe() }
                        }
                    if turn.imageName == nil && chatWorkID != turn.id && privateReplyIssues[turn.id] == nil {
                        let reading = isStudioReading(.reply(turn.id))
                        if privateSession {
                            privateAnswerTools(turn, reading: reading)
                        } else {
                            Button(studioReadTitle(turn), systemImage: reading ? "stop.circle" : "speaker.wave.2") {
                                readReply(turn)
                            }
                                .font(.subheadline.weight(.medium))
                                .frame(minHeight: 44)
                                .disabled(task != nil)
                        }
                    }
                }
                if let issue = privateReplyIssues[turn.id] {
                    FadedDetailText(issue)
                    if !hasPrompt {
                        FadedSecondaryButton("Brug som kladde", icon: "square.and.pencil") {
                            prompt = turn.prompt
                            promptFocused = true
                        }.disabled(task != nil)
                    }
                }
                if let name = turn.imageName {
                    let file = studioImageURL(name)
                    if let image = studioThumbnail(file, maxPixelSize: 1024) {
                        ChatZoomPhoto(image: image, title: "Genereret billede")
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .accessibilityLabel("Genereret billede")
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) { privateTurnImageActions(file: file, name: name) }
                            VStack(alignment: .leading, spacing: 0) { privateTurnImageActions(file: file, name: name) }
                        }.frame(minHeight: 44)
                    } else {
                        Text("Billedet er ikke tilgængeligt på denne iPhone.").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 15).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(palette.text)
            .background {
                if !privateSession { ChatGlassSurface(radius: 22, colors: [FadedBrand.blue, FadedBrand.sky]) }
            }
        }.id(turn.id)
    }

    private func privateAnswerTools(_ turn: PrivateChatTurn, reading: Bool) -> some View {
        let stack = studioTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 6) {
            stack {
                Button("Kopiér", systemImage: "doc.on.doc") { copyStudioReply(turn.reply) }
                    .frame(minHeight: 44)
                Button("Ret teksten", systemImage: "pencil") {
                    prompt = turn.reply
                    promptFocused = true
                }
                .disabled(task != nil || hasPrompt || dictation.active)
                .frame(minHeight: 44)
                Button(studioReadTitle(turn), systemImage: reading ? "stop.circle" : "speaker.wave.2") {
                    readReply(turn)
                }
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(task != nil)
            }
            .padding(.horizontal, 12)
            .fadedGlassSurface(radius: 18, tint: palette.iris.opacity(0.13), border: palette.border)
            if turn.id == turns.last?.id && !hasPrompt && task == nil && !dictation.active {
                stack {
                    Button("Mere personlig") {
                        prompt = "Gør dit sidste svar mere personligt. Bevar oplysningerne."
                        promptFocused = true
                    }
                    Button("Kortere") {
                        prompt = "Forkort dit sidste svar. Bevar de vigtige oplysninger."
                        promptFocused = true
                    }
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .tint(palette.iris).frame(minHeight: 44)
                .accessibilityHint("Lægger et forslag i skrivefeltet. Du sender selv.")
            }
        }
        .buttonStyle(.plain)
        .font(.subheadline.weight(.medium))
    }

    @ViewBuilder private func privateTurnImageActions(file: URL, name: String) -> some View {
        if !privateSession {
            ShareLink(item: file) { Label("Del", systemImage: "square.and.arrow.up") }.frame(minHeight: 44)
        }
        Button("Ret i chat", systemImage: "pencil") {
            if let scaled = studioThumbnail(file, maxPixelSize: 768)?.jpegData(compressionQuality: 0.9) {
                imageRevision = .init(name: name, bytes: scaled)
                attachedChatPhoto = nil; secondChatPhoto = nil; promptFocused = true
                status = "Beskriv ændringen, og tryk Send. Originalen bevares."
            } else { status = "Billedet kunne ikke åbnes." }
        }.disabled(task != nil).frame(minHeight: 44)
        imageTurnActions(file)
        Button("Slet", systemImage: "trash", role: .destructive) { pendingImageDeletion = file }
            .frame(minHeight: 44)
    }

    var imageReferencePicker: some View {
        HStack(spacing: 8) {
            if let baseImage, let preview = UIImage(data: baseImage) {
                Image(uiImage: preview).resizable().scaledToFill()
                    .frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 8))
                    .accessibilityLabel("Valgt referencebillede")
            }
            PhotosPicker(selection: $basePhoto, matching: .images, photoLibrary: .shared()) {
                Label(baseImage == nil ? "Tilføj referencebillede" : "Skift referencebillede", systemImage: "photo.badge.plus")
                    .frame(minHeight: 44)
            }
            .disabled(task != nil && !generatingImages)
            if loadingBaseImage { ProgressView().accessibilityLabel("Henter referencebillede") }
            if baseImage != nil || loadingBaseImage {
                Button("Fjern referencebillede", systemImage: "xmark") {
                    basePhoto = nil
                    setReferenceImage(nil)
                }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }
        }
        .task(id: basePhoto) { await loadBasePhoto() }
    }

    private func loadBasePhoto() async {
        guard let item = basePhoto else { loadingBaseImage = false; return }
        loadingBaseImage = true
        defer { if basePhoto == item { loadingBaseImage = false } }
        do {
            if privateSession {
                let session = temporaryImagesID
                let photo = try await item.loadTransferable(type: StudioEditingPhoto.self)
                try Task.checkCancellation()
                guard basePhoto == item, isCurrentPrivateSession(session) else { return }
                guard let photo else { throw CocoaError(.fileReadCorruptFile) }
                setReferenceImage(photo.preview, editingPhoto: photo)
            } else {
                let photo = try await item.loadTransferable(type: StudioPhotoInput.self)
                try Task.checkCancellation()
                guard basePhoto == item else { return }
                guard let photo else { throw CocoaError(.fileReadCorruptFile) }
                setReferenceImage(photo.data)
            }
            basePhoto = nil; loadingBaseImage = false
            status = ""
        } catch is CancellationError {
            return
        } catch {
            AppDiagnostics.record(error)
            if basePhoto == item {
                setReferenceImage(nil)
                status = "Billedet kunne ikke læses fra Fotos."
            }
        }
    }

    func privateImageModelMenu(current: String) -> some View {
        let installed = StudioImageModel.allCases.filter { isImageModelReady($0.id) }
        let onPC = sessionPreferences.imageRoute == .pc
        return Menu {
            ForEach(installed) { model in
                Button {
                    sessionPreferences.imageRoute = .phone
                    sessionPreferences.imageModel = model.id
                } label: {
                    Label("iPhone · " + model.title, systemImage: !onPC && current == model.id ? "checkmark" : "iphone")
                }
            }
            if privateImagePC != nil {
                Button { sessionPreferences.imageRoute = .pc } label: {
                    Label("Brug PC", systemImage: onPC ? "checkmark" : "desktopcomputer")
                }
            }
            Button("Hent billedmodeller til iPhone", systemImage: "arrow.down.circle") {
                imagePromptFocused = false
                showImageDownloads = true
            }
        } label: {
            Label(onPC ? "PC" : "iPhone · " + (StudioImageModel(rawValue: current)?.title ?? "Vælg model"),
                  systemImage: "chevron.down")
                .font(.caption.weight(.semibold)).frame(minHeight: 44)
        }
        .accessibilityHint("Vælg billedmodel og enhed, eller hent en model til iPhone.")
        .disabled(task != nil)
    }

    var privateImageControls: some View {
        let request = studioImageRequest
        return VStack(alignment: .leading, spacing: 8) {
            privateImageModelMenu(current: request.model)
            if request.route == .pc, let api = privateImagePC {
                privatePCModelPicker
                PCImageEngineStatusRow(api: api, refreshCount: pcImageRefresh)
                FadedDetailText(baseImage == nil ? "Beskrivelsen sendes til din parrede PC."
                                : "Fotos og eventuel maske sendes til din parrede PC. Midlertidige filer kan blive liggende.")
            }
            if imagePromptFocused && baseImage == nil && StudioImageDraft(imagePrompt).hasSubject && studioHeightClass != .compact {
                imagePromptSuggestions
            }
            imageReferencePicker
            if baseImage != nil {
                if secondBaseImage != nil || (request.supportsReferencePair && referenceMask == nil
                    && (request.route == .pc || isImageModelReady(request.model))) {
                    ChatPhotoPicker(photo: $secondBaseImage, loading: $loadingSecondBase, onError: { status = $0 },
                                    addTitle: "Tilføj foto 2", replaceTitle: "Skift foto 2")
                }
                if secondBaseImage == nil { privateReferenceOptions }
                else if request.supportsReferencePair {
                    FadedDetailText("Foto 1 er udgangspunktet. Beskriv, hvad du vil bruge fra foto 2.")
                    if request.route != .pc { FadedDetailText("Begge fotos behandles på din iPhone.") }
                }
            }
            if let blocker = imageBlocker(for: request) {
                FadedDetailText(blocker).accessibilityAddTraits(.updatesFrequently)
            }
            if privateImagePC != nil {
                Button { openPrivateVideo() } label: {
                    LumiStudioTile(title: "Åbn Video på PC", symbol: "film", picture: MusePlace.video.darkArtwork,
                                   height: 96)
                }.buttonStyle(MusePress()).disabled(task != nil)
            }
        }
    }

    func privateChatPhotoActions(_ photo: Data) -> some View {
        let request = studioImageRequest
        let onPC = request.route == .pc
        let canUsePair = onPC
            ? privateImagePC != nil && pcImageCatalog.pairModel(preferred: request.pcModel) != nil
            : request.supportsReferencePair && isImageModelReady(request.model)
        return VStack(alignment: .leading, spacing: 4) {
            privateImageModelMenu(current: request.model)
            if secondChatPhoto != nil || canUsePair {
                ChatPhotoPicker(photo: $secondChatPhoto, loading: $loadingSecondChatPhoto, onError: { status = $0 },
                                addTitle: "Tilføj foto 2", replaceTitle: "Skift foto 2")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { privateChatMediaButtons(photo) }
                VStack(alignment: .leading, spacing: 4) { privateChatMediaButtons(photo) }
            }
            if secondChatPhoto != nil {
                if canUsePair {
                    FadedDetailText(onPC
                        ? "Beskriv, hvad du vil bruge fra foto 2. Tryk Send for at lave billedet på din parrede PC."
                        : "Beskriv, hvad du vil bruge fra foto 2. Tryk Send for at lave billedet på din iPhone.")
                } else {
                    FadedDetailText("Vælg en klar FLUX-model i billedmenuen for at bruge begge fotos.")
                }
            } else if canUsePair {
                FadedDetailText("Spørg om fotoet, eller skriv fx »Gør baggrunden blå«. Du kan også tilføje foto 2.")
            } else {
                FadedDetailText("Spørg om fotoet, eller beskriv en ændring. Vælg FLUX i billedmenuen for at bruge to fotos.")
            }
        }
        .task(id: privateImagePC?.queueTargetID) {
            guard let api = privateImagePC else { pcImageCatalog = .unreachable; return }
            let catalog = await StudioPCImageCatalog.inspect(api)
            if !Task.isCancelled { pcImageCatalog = catalog }
        }
    }

    @ViewBuilder private func privateChatMediaButtons(_ photo: Data) -> some View {
        FadedSecondaryButton("Lav billede", icon: "photo.badge.plus") {
            guard canShowStudio, !loadingChatPhoto else { return }
            dictation.stop()
            promptFocused = false
            let description = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !description.isEmpty { imagePrompt = String(description.prefix(2_000)) }
            setReferenceImage(photo, editingPhoto: attachedEditingPhoto)
            secondBaseImage = secondChatPhoto
            if secondChatPhoto != nil, sessionPreferences.imageRoute == .pc,
               let model = pcImageCatalog.pairModel(preferred: sessionPreferences.pcImageModel) {
                sessionPreferences.pcImageModel = model
            }
            studioPage = .images
            resetIdleTimer()
        }
        .disabled(loadingChatPhoto || loadingSecondChatPhoto)
        FadedSecondaryButton("Lav video", icon: "video") { openPrivateVideo(chatPhoto: photo) }
            .disabled(loadingChatPhoto || loadingSecondChatPhoto || secondChatPhoto != nil || privateImagePC == nil)
    }

    func openPrivateVideo(from result: URL? = nil, chatPhoto: Data? = nil) {
        guard privateSession, canShowStudio, privateImagePC != nil, task == nil else { return }
        dictation.stop()
        imagePromptFocused = false
        promptFocused = false
        privateVideoSource = result
        privateVideoChatInput = chatPhoto.map { photo in (photo, String(prompt.prefix(1_000))) }
        resetIdleTimer()
        showPrivateVideo = true
    }

    var imagePromptSuggestions: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(["Blødt lys", "Filmisk", "Mange detaljer", "Varme farver"], id: \.self) { suggestion in
                    Button(suggestion) {
                        let combined = StudioImageDraft(imagePrompt).adding(suggestion)
                        if combined.count <= 2_000 { imagePrompt = combined }
                    }.buttonStyle(.bordered).frame(minHeight: 44)
                        .accessibilityLabel("Tilføj \(suggestion) til billedbeskrivelsen")
                }
            }
        }.scrollIndicators(.hidden)
    }
}

@MainActor struct StudioReferenceMaskEditor: View {
    let photo: UIImage
    let onActivity: () -> Void
    let onApply: (StudioReferenceMask?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: StudioReferenceMask
    @State private var dragging = false

    init(photo: UIImage, mask: StudioReferenceMask?, onActivity: @escaping () -> Void,
         onApply: @escaping (StudioReferenceMask?) -> Void) {
        self.photo = photo
        self.onActivity = onActivity
        self.onApply = onApply
        _draft = State(initialValue: mask ?? StudioReferenceMask())
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                FadedDetailText("Mal hen over det, du vil ændre. Lad resten af billedet være umarkeret.")
                GeometryReader { proxy in
                    let width = min(proxy.size.width, proxy.size.height * photo.size.width / photo.size.height)
                    let size = CGSize(width: width, height: width * photo.size.height / photo.size.width)
                    Image(uiImage: photo).resizable().frame(width: size.width, height: size.height)
                        .overlay { StudioReferenceMaskOverlay(mask: draft) }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            addPoint(value.location, in: size)
                        }.onEnded { _ in dragging = false })
                        .clipShape(.rect(cornerRadius: 12))
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        .accessibilityLabel("Tegn på referencebilledet")
                }
                HStack {
                    Button("Fortryd streg", systemImage: "arrow.uturn.backward") {
                        if !draft.isEmpty { draft.strokes.removeLast() }
                    }
                    Spacer()
                    Button("Ryd", role: .destructive) { draft.strokes.removeAll() }
                }
                .disabled(draft.isEmpty)
                .buttonStyle(.bordered)
            }
            .padding(FadedSpacing.edge)
            .musePageSurface()
            .navigationTitle("Markér området")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annullér") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.isEmpty ? "Uden markering" : "Brug markering") {
                        onApply(draft.isEmpty ? nil : draft)
                        dismiss()
                    }
                }
            }
        }
    }

    private func addPoint(_ point: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let p = CGPoint(x: min(1, max(0, point.x / size.width)), y: min(1, max(0, point.y / size.height)))
        if !dragging {
            guard draft.strokes.count < 128 else { return }
            onActivity()
            draft.strokes.append([p])
            dragging = true
        } else if let index = draft.strokes.indices.last, draft.strokes[index].count < 512 {
            if let last = draft.strokes[index].last, hypot(last.x - p.x, last.y - p.y) >= 0.005 {
                draft.strokes[index].append(p)
            }
        }
    }
}

struct StudioReferenceMaskOverlay: View {
    let mask: StudioReferenceMask

    var body: some View {
        Canvas { context, size in
            let brush = StudioReferenceMask.brushWidth * min(size.width, size.height)
            for stroke in mask.strokes {
                let points = stroke.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                guard let first = points.first else { continue }
                let color = Color.mint.opacity(0.65)
                if points.count == 1 {
                    let dot = CGRect(x: first.x - brush / 2, y: first.y - brush / 2, width: brush, height: brush)
                    context.fill(Path(ellipseIn: dot), with: .color(color))
                } else {
                    var path = Path()
                    path.addLines(points)
                    context.stroke(path, with: .color(color),
                                   style: StrokeStyle(lineWidth: brush, lineCap: .round, lineJoin: .round))
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct StudioImageDownloadProgress: View {
    @State private var confirmStop = false
    @State private var transferToStop: UUID?

    var body: some View {
        let downloads = StudioImageDownloads.shared
        if downloads.isInterrupted {
            if let notice = downloads.notice { FadedDetailText(notice) }
            if downloads.isUserPaused, let progress = downloads.progress {
                ProgressView(value: progress) { Text("Hentet · \(Int(progress * 100)) %") }
            }
            FadedSecondaryButton(downloads.isWaitingForModelCheck ? "Fortsæt modelkontrol" : "Fortsæt download",
                                 icon: "arrow.down.circle") { downloads.resume() }
        } else if let label = downloads.validationLabel {
            ProgressView(label)
        } else if let progress = downloads.progress, progress < 1 {
            ProgressView(value: progress) { Text("Henter · \(Int(progress * 100)) %") }
        } else {
            ProgressView(downloads.progress == 1 ? "Kontrollerer billedmodellen…" : "Henter billedmodellen…")
        }
        if !downloads.isInterrupted || downloads.isWaitingForModelCheck {
            FadedSecondaryButton("Sæt på pause", icon: "pause.fill") { downloads.pause() }
        }
        FadedSecondaryButton("Annuller hentning", icon: "xmark", role: .destructive) {
            transferToStop = downloads.transferID
            confirmStop = true
        }
            .confirmationDialog("Annuller hentningen?", isPresented: $confirmStop, presenting: transferToStop) { id in
                Button("Annuller hentning", role: .destructive) { if downloads.transferID == id { downloads.cancel() } }
                Button("Tilbage", role: .cancel) {}
            } message: { _ in
                Text("Filer, der er installeret, bevares. Midlertidige filer fjernes. Vælg pause, hvis du vil fortsætte senere.")
            }
    }

}
