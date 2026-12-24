import AVFoundation
import SwiftUI
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers
import VideoEditorKit

struct GamingClipTransfer: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { file in SentTransferredFile(file.url) } importing: { received in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clip-import-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(received.file.lastPathComponent)
            do { try FileManager.default.copyItem(at: received.file, to: destination) }
            catch { try? FileManager.default.removeItem(at: folder); throw error }
            return Self(url: destination)
        }
    }
}

@MainActor struct StudioClipTransferButton: View {
    let url: URL
    let title: String
    let onPause: () -> Void
    @ObservedObject private var library = GamingClipLibrary.shared
    @State private var transfer: UUID?
    @State private var editing: GamingClip?
    @State private var failure: String?

    var body: some View {
        if GamingClipStorage.studioFolder(for: url) != nil {
            VStack(alignment: .leading, spacing: 4) {
                Button("Redigér i Klip", systemImage: "scissors") {
                    guard transfer == nil, !library.working else { return }
                    failure = nil
                    onPause()
                    transfer = UUID()
                }
                .frame(minHeight: 44)
                .disabled(transfer != nil || library.working)
                .accessibilityHint("Åbner den gemte redigering eller opretter en selvstændig kopi i Klip.")
                if transfer != nil {
                    ProgressView("Åbner i Klip…")
                } else if let failure {
                    FadedDetailText(failure).accessibilityAddTraits(.updatesFrequently)
                } else {
                    FadedDetailText("Første gang gemmes en kopi i Klip. Du kan slette den dér uden at ændre originalen.")
                }
            }
            .task(id: transfer) {
                guard let id = transfer else { return }
                defer { if transfer == id { transfer = nil } }
                do {
                    let clip = try await library.openStudioClip(url, title: title)
                    guard !Task.isCancelled, transfer == id else { return }
                    editing = clip
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, transfer == id else { return }
                    failure = "Videoen kunne ikke åbnes i Klip. Tjek ledig plads og prøv igen."
                }
            }
            .onChange(of: url) { _, _ in transfer = nil; failure = nil; editing = nil }
            .fullScreenCover(item: $editing) { clip in GamingClipEditor(clip: clip) }
        }
    }
}

struct GamingClipsView: View {
    let onBack: () -> Void
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var library = GamingClipLibrary.shared
    @State private var photo: PhotosPickerItem?
    @State private var showFiles = false
    @State private var showMontage = false
    @State private var chatClip: ClipChatSelection?
    @State private var previewClip: GamingClip?
    @State private var deletingClip: GamingClip?
    @State private var editing: GamingClip?
    @State private var importingPhoto = false
    @State private var showCredits = false
    @State private var loadingLibrary = true

    private var busy: Bool { library.working || importingPhoto }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.l) {
                    clipsHero
                    libraryStatus
                    clipShelf
                }
                .frame(maxWidth: 740)
                .padding(FadedSpacing.edge)
                .frame(maxWidth: .infinity)
            }
            .background { FadedBackground(variant: .clips) }.foregroundStyle(palette.text)
            .navigationTitle("Klip").navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true).toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Tilbage", systemImage: "chevron.left", action: onBack) }
                ToolbarItem(placement: .topBarTrailing) { Button("Om Klip", systemImage: "info.circle") { showCredits = true } }
            }
        }
        .task {
            loadingLibrary = library.clips.isEmpty
            await library.refresh()
            loadingLibrary = false
        }
        .task(id: photo) {
            guard let photo else { return }
            importingPhoto = true
            defer {
                importingPhoto = false
                self.photo = nil
            }
            do {
                guard let transfer = try await photo.loadTransferable(type: GamingClipTransfer.self) else { throw GamingClipError.invalidVideo }
                defer { try? FileManager.default.removeItem(at: transfer.url.deletingLastPathComponent()) }
                try Task.checkCancellation()
                await library.importClip(transfer.url)
            } catch is CancellationError {
                return
            } catch {
                library.notice = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .video]) { result in
            switch result {
            case .success(let url): Task { await library.importClip(url) }
            case .failure(let error): library.notice = error.localizedDescription
            }
        }
        .confirmationDialog("Slet klip fra FadedAI?", isPresented: Binding(
            get: { deletingClip != nil }, set: { if !$0 { deletingClip = nil } }),
            titleVisibility: .visible, presenting: deletingClip) { clip in
            Button("Slet klip", role: .destructive) { Task { await library.remove(clip) } }
            Button("Annuller", role: .cancel) {}
        } message: { clip in
            Text("»\(clip.title)«, gemte redigeringer og eventuelle undertekster fjernes fra FadedAI. Din kildefil i Fotos eller Filer og andre klip, herunder selvstændige montager, bevares.")
        }
        .fullScreenCover(item: $editing) { clip in GamingClipEditor(clip: clip) }
        .sheet(isPresented: $showMontage) { GamingMontageView() }
        .sheet(item: $chatClip) { selection in
            GamingClipChat(clip: selection.clip, initialHighlights: selection.highlights)
        }
        .sheet(item: $previewClip) { clip in
            let latest = GamingClipStorage.shared.playback(clip)
            let available = FileManager.default.fileExists(atPath: latest.path)
            Preview(media: Media(url: available ? latest : GamingClipStorage.shared.original(clip), demo: false),
                    inspectionTitle: clip.title,
                    inspectionOriginal: clip.edited == nil || !available ? nil : GamingClipStorage.shared.original(clip))
        }
        .sheet(isPresented: $showCredits) { ArcadeCredits() }
    }

    private var clipsHero: some View {
        FadedCard(size: .hero) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 16) {
                        heroTitle
                        Spacer(minLength: 0)
                        Image(systemName: "timeline.selection").font(.system(size: 34, weight: .medium))
                            .foregroundStyle(palette.isDark ? FadedBrand.sky : palette.text)
                            .frame(width: 76, height: 76)
                            .background { ChatGlassSurface(radius: 23, colors: [FadedBrand.blue, FadedBrand.sky]) }
                            .accessibilityHidden(true)
                    }
                    heroTitle
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { importActions }
                    VStack(alignment: .leading, spacing: 8) { importActions }
                }
                .disabled(busy)
            }
        }
    }

    private var heroTitle: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Gamingklip").font(FadedTypography.title).accessibilityAddTraits(.isHeader)
            Text("Klip til, brug slowmotion eller læg speak på. Alt redigeres på iPhone.")
                .font(.subheadline).foregroundStyle(palette.secondary)
        }
    }

    @ViewBuilder private var importActions: some View {
        PhotosPicker(selection: $photo, matching: .videos) {
            Label("Vælg fra Fotos", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
        }
        .buttonStyle(FadedButtonStyle(kind: .primary))
        FadedSecondaryButton("Fra Filer", icon: "folder") { showFiles = true }
    }

    @ViewBuilder private var libraryStatus: some View {
        if loadingLibrary || busy {
            let stage = library.working ? (library.notice ?? "Arbejder med dit klip…")
                : importingPhoto ? "Henter video fra Fotos…" : "Åbner dit klipbibliotek…"
            FadedCard(size: .compact) {
                ProgressView(stage).font(.subheadline).accessibilityAddTraits(.updatesFrequently)
            }
        } else if let notice = library.notice {
            FadedCard(size: .compact) {
                HStack(spacing: 10) {
                    Label(notice, systemImage: "info.circle").font(.subheadline)
                    Spacer(minLength: 0)
                    Button("Skjul besked", systemImage: "xmark.circle") { library.notice = nil }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
            }
        }
    }

    @ViewBuilder private var clipShelf: some View {
        if !loadingLibrary || !library.clips.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack { FadedSectionLabel("Dine klip"); Spacer(minLength: 8); montageAction }
                    VStack(alignment: .leading, spacing: 6) { FadedSectionLabel("Dine klip"); montageAction }
                }
                if library.clips.isEmpty {
                    FadedEmptyState(icon: "film.stack", title: "Tilføj dit første klip",
                                    detail: "Vælg en video ovenfor. Når du gemmer en redigering, bliver originalen bevaret.")
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(library.clips) { clip in clipCard(clip) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var montageAction: some View {
        if library.clips.count >= 2 {
            FadedSecondaryButton("Lav montage", icon: "rectangle.stack") { showMontage = true }
                .disabled(busy)
        }
    }

    private func clipCard(_ clip: GamingClip) -> some View {
        let duration = Int(clip.duration)
        let length = "\(duration / 60):\(String(format: "%02d", duration % 60))"
        return VStack(alignment: .leading, spacing: 0) {
            Button { editing = clip } label: {
                HStack(spacing: 12) {
                    if !typeSize.isAccessibilitySize {
                        ClipThumbnail(clip: clip).frame(width: 98, height: 70).clipped()
                            .clipShape(.rect(cornerRadius: 12)).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(clip.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        Text("\(length) · \(clip.edited == nil ? "Original" : "Redigeret")")
                            .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                        if let revisions = clip.revisions, !revisions.isEmpty {
                            Text("\(revisions.count + 1) versioner gemt · originalen bevaret")
                                .font(.caption).foregroundStyle(palette.secondary)
                            // Runde D (07F): fortryd virker også efter genåbning,
                            // fordi versionerne ligger i klippets gemte revisioner.
                            Button("Fortryd sidste klipning", systemImage: "arrow.uturn.backward") {
                                Task { await library.restorePrevious(clip) }
                            }.font(.caption.weight(.semibold)).frame(minHeight: 44)
                        } else if clip.parentID != nil {
                            Button("Gå tilbage til originalklippet", systemImage: "arrow.uturn.backward") {
                                Task { await library.restorePrevious(clip) }
                            }.font(.caption.weight(.semibold)).frame(minHeight: 44)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.secondary).accessibilityHidden(true)
                }
                .padding(12).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Åbn videoredigeringen")
            Divider().padding(.horizontal, 12)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { clipActions(clip) }
                VStack(alignment: .leading, spacing: 0) { clipActions(clip) }
            }
            .padding(.horizontal, 12)
            if let file = GamingClipStorage.shared.subtitleURL(clip), FileManager.default.fileExists(atPath: file.path) {
                ShareLink(item: file) {
                    Label("Del undertekster · SRT", systemImage: "captions.bubble")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }.padding(.horizontal, 12)
            }
            Divider().padding(.horizontal, 12)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button {
                    if publishAgentClipSelection([clip.id]) {
                        library.notice = "Klip klar til agentchatten i 15 minutter. Skriv, hvad agenten skal lave."
                    }
                } label: {
                    Label("Giv til agent", systemImage: "paperclip")
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityHint("Gør " + clip.title + " tilgængeligt for agenten. Starter ikke en opgave.")
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Button(role: .destructive) { deletingClip = clip } label: {
                    Label("Slet klip", systemImage: "trash")
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .foregroundStyle(.red)
                .accessibilityLabel("Slet \(clip.title)")
                .accessibilityHint("Viser en bekræftelse før sletning")
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.plain)
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 12)
        }
        .fadedGlassSurface(radius: 20)
        .disabled(busy)
    }

    @ViewBuilder private func clipActions(_ clip: GamingClip) -> some View {
        let storage = GamingClipStorage.shared
        let latestAvailable = FileManager.default.fileExists(atPath: storage.playback(clip).path)
        if latestAvailable || FileManager.default.fileExists(atPath: storage.original(clip).path) {
            Button(latestAvailable ? "Forhåndsvis" : "Vis original", systemImage: "play.rectangle") { previewClip = clip }
                .buttonStyle(.plain).font(.subheadline.weight(.semibold))
                .frame(minHeight: 44).contentShape(Rectangle()).accessibilityHint(clip.title)
        }
        Button("Ret i chat", systemImage: "bubble.left.and.text.bubble.right") {
            chatClip = ClipChatSelection(clip: clip, highlights: false)
        }
            .buttonStyle(.plain).font(.subheadline.weight(.semibold))
            .frame(minHeight: 44).contentShape(Rectangle()).accessibilityHint(clip.title)
        Button("Højdepunkter", systemImage: "sparkles") {
            chatClip = ClipChatSelection(clip: clip, highlights: true)
        }
        .buttonStyle(.plain).font(.subheadline.weight(.semibold))
        .frame(minHeight: 44).contentShape(Rectangle()).accessibilityHint("Find forslag i " + clip.title)
    }
}

/// Only explicit user selection publishes context; import and playback never do.
@MainActor private func publishAgentClipSelection(_ ids: [UUID]) -> Bool {
    guard (1...3).contains(ids.count), Set(ids).count == ids.count else { return false }
    let stamp = ids.map(\.uuidString).joined(separator: ",")
    let title = ids.count == 1 ? "1 valgt gamingklip" : "\(ids.count) valgte gamingklip"
    AssistantContextStore.shared.publish(.init(id: "gaming-selection:" + UUID().uuidString,
        kind: .clip, title: title,
        fields: [.init(name: GamingAssistantClip.contextField, value: stamp)]))
    return true
}

private struct ClipChatSelection: Identifiable {
    let clip: GamingClip
    let highlights: Bool
    var id: UUID { clip.id }
}

/// One source for the continuation strip in Skab and Video. No preview assets
/// or duplicate imports. The editor keeps ownership in GamingClipLibrary.
@MainActor struct StudioRecentClips: View {
    @ObservedObject private var library = GamingClipLibrary.shared
    @State private var selected: GamingClip?
    var body: some View {
        let recent = library.clips.sorted { $0.updated > $1.updated }
        VStack(alignment: .leading, spacing: 12) {
            if let clip = recent.first {
                Text("Fortsæt").font(.title2.bold())
                Button { selected = clip } label: {
                    Color.clear.aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .overlay { ClipThumbnail(clip: clip) }
                        .overlay { LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom) }
                        .overlay(alignment: .bottomLeading) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(clip.title).font(.headline).lineLimit(2)
                                    Text("\(Int(min(clip.duration, 99999999))) sek. · \(clip.edited == nil ? "Original" : "Redigeret")").font(.caption)
                                }
                                Spacer()
                                Label("Åbn i Klip", systemImage: "pencil").font(.subheadline.bold()).padding(10)
                                    .foregroundStyle(Color.black).background(Color(red: 0.83, green: 0.75, blue: 1), in: Capsule())
                            }.foregroundStyle(.white).padding(14)
                        }.clipShape(.rect(cornerRadius: 22))
                }.buttonStyle(.plain)
                if recent.count > 1 {
                    Text("Seneste klip").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 8)], spacing: 8) {
                        ForEach(Array(recent.dropFirst().prefix(6))) { item in
                            Button { selected = item } label: {
                                Color.clear.aspectRatio(1, contentMode: .fit)
                                    .overlay { ClipThumbnail(clip: item) }
                                    .overlay(alignment: .bottomTrailing) {
                                        Text("\(Int(min(item.duration, 99999999))) s").font(.caption.monospacedDigit())
                                            .foregroundStyle(.white).padding(5).background(.black.opacity(0.72), in: Capsule()).padding(5)
                                    }.clipShape(.rect(cornerRadius: 14))
                            }.buttonStyle(.plain).accessibilityLabel("Rediger " + item.title)
                        }
                    }
                }
            }
        }
        .task { if !library.working { await library.refresh() } }
        .fullScreenCover(item: $selected) { clip in GamingClipEditor(clip: clip) }
    }
}

private struct ClipThumbnail: View {
    let clip: GamingClip
    @Environment(\.fadedPalette) private var palette
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            LinearGradient(colors: [FadedBrand.blue.opacity(0.25), palette.raised], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "play.rectangle.fill").font(.title2).foregroundStyle(palette.isDark ? FadedBrand.sky : palette.text) }
        }.clipped().task(id: "\(clip.id)-\(clip.thumbnail ?? "")") {
            image = nil
            guard let name = clip.thumbnail else { image = nil; return }
            let path = GamingClipStorage.shared.folder(clip).appendingPathComponent(name).path
            let data = await Task.detached(priority: .utility) { try? Data(contentsOf: URL(fileURLWithPath: path)) }.value
            guard !Task.isCancelled, let data else { return }
            image = UIImage(data: data)
        }
    }
}

struct GamingClipEditor: View {
    let clip: GamingClip
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = GamingClipLibrary.shared
    @State private var share: ClipShareFile?
    @State private var saveFailure: String?
    var body: some View {
        VideoEditorView(clip.title, sourceVideoURL: GamingClipStorage.shared.original(clip), editingConfiguration: GamingClipStorage.shared.configuration(clip),
                        configuration: .init(tools: ToolEnum.all.filter { $0 != .transcript }.map { .enabled($0) }), onSavedVideo: { result in
            Task {
                await library.save(result, for: clip.id)
                if library.notice?.hasPrefix("Redigeringen kunne ikke") == true { saveFailure = library.notice }
            }
        }, onDismissed: { dismiss() }, onExportedVideoURL: { url in share = ClipShareFile(url: url) })
            .tint(Color(red: 0.81, green: 0.73, blue: 1))
            .overlay { if library.working { ProgressView("Gemmer projekt …").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20)) } }
            .disabled(library.working).interactiveDismissDisabled(library.working)
            .sheet(item: $share) { file in ClipShareSheet(url: file.url) }
            .alert("Kunne ikke gemme", isPresented: Binding(get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } })) {
                Button("OK", role: .cancel) { saveFailure = nil }
            } message: { Text(saveFailure ?? "") }
    }
}

private struct ClipShareFile: Identifiable { let id = UUID(); let url: URL }
private struct ClipShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Plan 5 (07D): henter ét rigtigt frame fra klippets afspilningsfil med
/// AVAssetImageGenerator (samme teknik som billedstrimlen i GamingClipChat)
/// og viser det med fill, klippet af montageformatets ramme. Falder tilbage
/// til miniaturen, hvis et frame ikke kan hentes.
private struct MontageFramePreview: View {
    let clip: GamingClip
    let format: GamingMontageFormat
    @State private var frame: UIImage?
    private var ratio: CGFloat { format == .portrait ? 9.0 / 16.0 : format == .square ? 1.0 : 16.0 / 9.0 }
    var body: some View {
        Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                if let frame {
                    Image(uiImage: frame).resizable().scaledToFill()
                } else {
                    ClipThumbnail(clip: clip)
                }
            }
            .clipped()
            .clipShape(.rect(cornerRadius: 10))
            .task(id: clip.id.uuidString + format.rawValue) {
                frame = nil
                let url = GamingClipStorage.shared.playback(clip)
                let asset = AVURLAsset(url: url)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 640, height: 640)
                generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
                generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
                let at = CMTime(seconds: min(1, max(0, clip.duration / 2)), preferredTimescale: 600)
                if let found = try? await generator.image(at: at), !Task.isCancelled {
                    frame = UIImage(cgImage: found.image)
                }
            }
    }
}

private struct GamingMontageView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var library = GamingClipLibrary.shared
    @StateObject private var montage = GamingMontage()
    @StateObject private var soundtrack = GamingSoundtrack()
    @State private var selected: [UUID] = []
    @State private var format = GamingMontageFormat.landscape
    @State private var matchMusic = false
    private var ordered: [GamingClip] { selected.compactMap { id in library.clips.first { $0.id == id } } }
    var body: some View {
        NavigationStack {
            List {
                Section("1. Vælg klip i den rækkefølge, de skal vises") {
                    ForEach(library.clips) { clip in
                        Button {
                            if let index = selected.firstIndex(of: clip.id) { selected.remove(at: index) }
                            else if selected.count < 12 { selected.append(clip.id) }
                        } label: {
                            HStack {
                                Text(clip.title)
                                Spacer()
                                if let index = selected.firstIndex(of: clip.id) { Text("\(index + 1)").bold() }
                                else { Image(systemName: "circle") }
                            }
                        }.disabled(montage.working)
                    }
                }.museRowSurface()
                Section("Brug i agentchatten") {
                    Button("Giv agenten de valgte klip", systemImage: "bubble.left.and.bubble.right") {
                        guard ordered.map(\.id) == selected, publishAgentClipSelection(selected) else { return }
                        library.notice = "Klip klar til agentchatten i 15 minutter. Skriv, hvad agenten skal lave."
                        dismiss()
                    }.disabled(!(1...3).contains(selected.count) || montage.working || ordered.count != selected.count)
                    Text("Skriv fx: Lav et kort klip med danske undertekster fra mine valgte klip. Din markering er tilgængelig i 15 minutter.").font(.footnote)
                }.museRowSurface()
                Section("2. Vælg format") {
                    Picker("Format", selection: $format) { ForEach(GamingMontageFormat.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                        .disabled(montage.working)
                    // Runde D (07D): se rammens form på det første valgte klip,
                    // før montagen eksporteres. Hele billedet bevares med kanter.
                    if let first = ordered.first {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Forhåndsvisning · " + format.rawValue).font(.caption.weight(.semibold))
                            // Plan 5 (07D): et rigtigt frame fra første
                            // valgte klip, beskåret af formatrammen med
                            // fill — ikke klippets miniature — så man ser,
                            // hvad der falder uden for rammen.
                            MontageFramePreview(clip: first, format: format)
                                .frame(maxHeight: 220)
                            Text("Forhåndsvisningen viser et rigtigt billede fra klippet, beskåret til formatets ramme.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("Klippene samles med deres lyd. Hele billedet bevares, også når klippene har forskellige formater. Montagen gemmes i 1080p ved 30 billeder i sekundet.").font(.footnote)
                }.museRowSurface()
                Section("3. Musik og speak") {
                    GamingSoundtrackView(audio: soundtrack).disabled(montage.working)
                    if soundtrack.mix.music != nil, soundtrack.mix.voice == nil {
                        Toggle("Klip til musikken", isOn: $matchMusic).disabled(montage.working)
                        if matchMusic {
                            Text("Finder tydelige slag i dit musikuddrag. Højst 0,35 sek. klippes af slutningen af hvert klip. Sidste klip og originalerne bevares.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }.museRowSurface()
                Section {
                    if montage.working {
                        ProgressView(value: montage.fraction)
                        if !montage.backgroundHint.isEmpty {
                            Text(montage.backgroundHint).font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("Stop", role: .destructive) { montage.cancel() }
                    } else {
                        Button("Saml \(selected.count) klip", systemImage: "film.stack") {
                            soundtrack.stopPreview()
                            montage.start(clips: ordered, format: format, mix: soundtrack.mix,
                                          matchMusic: matchMusic && soundtrack.mix.music != nil && soundtrack.mix.voice == nil)
                        }.disabled(!(2...12).contains(selected.count) || soundtrack.busy || soundtrack.recording)
                    }
                    if !montage.status.isEmpty { Text(montage.status).font(.callout) }
                    if let result = montage.result { ShareLink(item: result) { Label("Del montage", systemImage: "square.and.arrow.up") } }
                    Text("Montagen gemmes som et nyt klip. Dine originale klip og redigeringer bliver bevaret.").font(.footnote).foregroundStyle(.secondary)
                }.museRowSurface()
            }.musePageSurface().navigationTitle("Din montage").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Færdig") { dismiss() }.disabled(montage.working) } }
                .interactiveDismissDisabled(montage.working)
        }.onChange(of: scenePhase) { _, phase in if phase == .background { montage.enteredBackground() } }
            .onDisappear { montage.cancel() }
    }
}
