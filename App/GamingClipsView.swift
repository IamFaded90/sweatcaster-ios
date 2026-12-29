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
                library.notice = "Klippet kunne ikke importeres. " + error.localizedDescription
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .video]) { result in
            switch result {
            case .success(let url): Task { await library.importClip(url) }
            case .failure(let error): library.notice = "Klippet kunne ikke vælges. " + error.localizedDescription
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
        .sheet(item: $previewClip) { clip in GamingClipPlayback(clip: clip) }
        .sheet(isPresented: $showCredits) { ArcadeCredits() }
    }

    private var clipsHero: some View {
        VStack(alignment: .leading, spacing: 12) {
            if library.clips.isEmpty {
                if palette.theme == .faded, let art = MuseBoardPhoto.racing {
                    MuseThumbnail(image: art, height: 120)
                        .overlay(alignment: .bottomLeading) {
                            Text("Gamingklip").font(.title2.bold()).foregroundStyle(.white)
                                .padding(10).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 10)).padding(8)
                        }
                } else {
                    MuseIllustratedHeader("Gamingklip", pose: .arcade)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 210 : 132), spacing: 10)], spacing: 10) {
                PhotosPicker(selection: $photo, matching: .videos) {
                    Text("Fra Fotos").font(.headline).foregroundStyle(.white)
                        .padding(12).frame(maxWidth: .infinity, minHeight: 116, alignment: .bottomLeading)
                        .background {
                            palette.card.overlay {
                                if let image = MuseTool.photo.artwork {
                                    image.resizable().scaledToFill()
                                } else { Image(systemName: "photo.on.rectangle").font(.title2) }
                            }.overlay {
                                LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .center, endPoint: .bottom)
                            }.accessibilityHidden(true)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(palette.border) }
                        .contentShape(Rectangle())
                }.buttonStyle(MusePress()).accessibilityHint("Vælg en video fra Fotos")
                MusicPictureButton(title: "Fra Filer", art: .camera, symbol: "folder", height: 116) {
                    showFiles = true
                }
            }.disabled(busy)
        }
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
                    Text("Originalen bevares, når du redigerer.").font(.footnote).foregroundStyle(palette.secondary)
                    DisclosureGroup("Det kan du gøre med dit klip") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 210 : 98), spacing: 10)], spacing: 10) {
                            editExample(.video, "Klip", "scissors")
                            editExample(.cinema, "Slowmotion", "slowmo")
                            editExample(.music, "Speak", "mic.fill")
                        }
                    }
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(library.clips) { clip in clipCard(clip) }
                    }
                }
            }
        }
    }

    private func editExample(_ scene: MusePlace, _ title: String, _ symbol: String) -> some View {
        VStack(spacing: 7) {
            if let picture = palette.theme == .faded ? scene.darkArtwork : scene.artwork {
                MuseThumbnail(image: picture, height: 94)
            }
            Label(title, systemImage: symbol).font(.caption.weight(.medium))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity)
    }

    @ViewBuilder private var montageAction: some View {
        if library.clips.count >= 2 {
            FadedSecondaryButton("Lav montage", icon: "rectangle.stack") { showMontage = true }
                .disabled(busy)
        }
    }

    private func clipCard(_ clip: GamingClip) -> some View {
        let length = clip.museDurationLabel
        return VStack(alignment: .leading, spacing: 0) {
            Button { editing = clip } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 164)
                        .overlay { ClipThumbnail(clip: clip) }
                        .clipped()
                        .overlay(alignment: .bottomLeading) {
                            Label("Redigér", systemImage: "scissors").font(.subheadline.bold()).foregroundStyle(.white)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(.black.opacity(0.72), in: Capsule()).padding(10)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16)).accessibilityHidden(true)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(clip.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            Text("\(length) · \(clip.edited == nil ? "Original" : "Redigeret")")
                                .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                            if let revisions = clip.revisions, !revisions.isEmpty {
                                Text("\(revisions.count + 1) versioner gemt · originalen bevaret")
                                    .font(.caption).foregroundStyle(palette.secondary)
                                // Runde D (07F): fortryd virker også efter genåbning,
                                // fordi versionerne ligger i klippets gemte revisioner.
                            }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.secondary).accessibilityHidden(true)
                    }
                    .padding(12).frame(minHeight: 44).contentShape(Rectangle())
                }
            }
            .buttonStyle(MusePress())
            .accessibilityHint("Åbn videoredigeringen")
            if clip.revisions?.isEmpty == false || clip.parentID != nil {
                Button(clip.revisions?.isEmpty == false ? "Fortryd sidste klipning" : "Gå tilbage til originalklippet",
                       systemImage: "arrow.uturn.backward") {
                    Task { await library.restorePrevious(clip) }
                }.font(.caption.weight(.semibold)).frame(minHeight: 44).padding(.horizontal, 12)
            }
            // Plan 11 (05B): versionsliste — kladden øverst (den er ikke en
            // gemt version), derefter hver gemt version med tidspunkt, når
            // det kendes; ældre versioner uden savedAt vises uden tid.
            if clip.draftSettings != nil || clip.revisions?.isEmpty == false {
                VStack(alignment: .leading, spacing: 2) {
                    if clip.draftSettings != nil {
                        Label(clip.draftUpdated.map { "Ugemt kladde · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "Ugemt kladde",
                              systemImage: "pencil.circle")
                            .font(.caption.weight(.semibold)).frame(minHeight: 32)
                    }
                    ForEach(Array((clip.revisions ?? []).enumerated()), id: \.offset) { index, revision in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(revision.savedAt.map { "Version fra " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "Tidligere version")
                                    .font(.caption.weight(.semibold))
                                Text(String(format: "Varighed %.1f sek.", revision.duration))
                                    .font(.caption).foregroundStyle(palette.secondary)
                            }
                            Spacer(minLength: 0)
                            Button("Gendan denne version") {
                                Task { await library.restoreRevision(at: index, for: clip) }
                            }.font(.caption.weight(.semibold)).frame(minHeight: 44)
                        }
                    }
                }.padding(.horizontal, 12).padding(.bottom, 6)
            }
            Divider().padding(.horizontal, 12)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { clipActions(clip) }
                VStack(alignment: .leading, spacing: 0) { clipActions(clip) }
            }
            .padding(.horizontal, 12)
            if let file = GamingClipStorage.shared.subtitleURL(clip), FileManager.default.fileExists(atPath: file.path) {
                ShareLink(item: file) {
                    Label("Del originale undertekster · SRT", systemImage: "captions.bubble")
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
private extension GamingClip {
    var museDurationLabel: String {
        guard duration.isFinite, duration >= 0, let seconds = Int(exactly: duration.rounded(.down)) else {
            return "Ukendt længde"
        }
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

@MainActor struct StudioRecentClips: View {
    var compact = false
    @ObservedObject private var library = GamingClipLibrary.shared
    @State private var selected: GamingClip?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        let recent = library.clips.sorted { $0.updated > $1.updated }
        VStack(alignment: .leading, spacing: 12) {
            if compact, !recent.isEmpty {
                FadedSectionLabel("Dine klip")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(Array(recent.prefix(8))) { clip in
                            Button { selected = clip } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Color.clear.aspectRatio(16.0 / 9.0, contentMode: .fit)
                                        .overlay { ClipThumbnail(clip: clip) }
                                        .overlay(alignment: .bottomTrailing) {
                                            Label(clip.museDurationLabel, systemImage: "pencil")
                                                .font(.caption).padding(7).foregroundStyle(.white)
                                                .background(.black.opacity(0.75), in: Capsule()).padding(6)
                                        }.clipShape(.rect(cornerRadius: 16))
                                    Text(clip.title).font(.subheadline.bold()).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                }.frame(width: typeSize.isAccessibilitySize ? 226 : 168)
                            }.buttonStyle(MusePress()).accessibilityLabel("Rediger " + clip.title)
                        }
                    }
                }
            } else if let clip = recent.first {
                Text("Fortsæt").font(.title2.bold())
                Button { selected = clip } label: {
                    Color.clear.aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .overlay { ClipThumbnail(clip: clip) }
                        .overlay { LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom) }
                        .overlay(alignment: .bottomLeading) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(clip.title).font(.headline).lineLimit(2)
                                    Text("\(clip.museDurationLabel) · \(clip.edited == nil ? "Original" : "Redigeret")").font(.caption)
                                }
                                Spacer()
                                Label("Åbn i Klip", systemImage: "pencil").font(.subheadline.bold()).padding(10)
                                    .foregroundStyle(palette.isDark ? Color.black : Color.white)
                                    .background(palette.isDark ? palette.cyan : palette.text, in: Capsule())
                            }.foregroundStyle(.white).padding(14)
                        }.clipShape(.rect(cornerRadius: 22))
                }.buttonStyle(MusePress())
                if recent.count > 1 {
                    Text("Seneste klip").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 8)], spacing: 8) {
                        ForEach(Array(recent.dropFirst().prefix(6))) { item in
                            Button { selected = item } label: {
                                Color.clear.aspectRatio(1, contentMode: .fit)
                                    .overlay { ClipThumbnail(clip: item) }
                                    .overlay(alignment: .bottomTrailing) {
                                        Text(item.museDurationLabel).font(.caption.monospacedDigit())
                                            .foregroundStyle(.white).padding(5).background(.black.opacity(0.72), in: Capsule()).padding(5)
                                    }.clipShape(.rect(cornerRadius: 14))
                            }.buttonStyle(MusePress()).accessibilityLabel("Rediger " + item.title)
                        }
                    }
                }
            }
        }
        .task { if !library.working { await library.refresh() } }
        .fullScreenCover(item: $selected) { clip in GamingClipEditor(clip: clip) }
    }
}

private struct GamingClipPlayback: View {
    let clip: GamingClip
    var body: some View {
        let storage = GamingClipStorage.shared
        let latest = storage.playback(clip)
        let original = storage.original(clip)
        let hasLatest = FileManager.default.fileExists(atPath: latest.path)
        let hasOriginal = FileManager.default.fileExists(atPath: original.path)
        if hasLatest || hasOriginal {
            Preview(media: Media(url: hasLatest ? latest : original, demo: false),
                    inspectionTitle: hasLatest ? clip.title : clip.title + " · Original",
                    inspectionOriginal: clip.edited != nil && hasLatest && hasOriginal ? original : nil)
        } else {
            ContentUnavailableView("Klippet findes ikke længere", systemImage: "film")
        }
    }
}

@MainActor struct FilmGamingClipRow: View {
    @ObservedObject private var library = GamingClipLibrary.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.fadedPalette) private var palette
    @State private var selected: GamingClip?

    var body: some View {
        VStack(spacing: 0) {
            if let clip = library.clips.max(by: { $0.updated < $1.updated }) {
                let stacked = typeSize > .xLarge
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
                Button { selected = clip } label: {
                    layout {
                        Color.clear.aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .overlay { ClipThumbnail(clip: clip) }
                            .clipShape(.rect(cornerRadius: 10))
                            .frame(width: stacked ? nil : 114)
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(clip.title).font(.headline).lineLimit(stacked ? nil : 2)
                                Text(clip.museDurationLabel).font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                            }.multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "play.fill").font(.body.bold()).foregroundStyle(Color.black)
                                .frame(width: 40, height: 40).background(palette.cyan, in: Circle())
                        }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(MusePress()).disabled(library.working)
                .accessibilityLabel("Vis seneste gamingklip, " + clip.title)
                .accessibilityValue(clip.museDurationLabel)
            }
        }
        .task { if !library.working { await library.refresh() } }
        .sheet(item: $selected) { clip in GamingClipPlayback(clip: clip) }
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
        }.clipped().task(id: "\(clip.id)-\(clip.updated)-\(clip.thumbnail ?? "")") {
            image = nil
            let storage = GamingClipStorage.shared
            if let name = clip.thumbnail, ArcadeFilePolicy.isLeaf(name) {
                let file = storage.folder(clip).appendingPathComponent(name)
                let data = await Task.detached(priority: .utility) {
                    guard (try? LocalFileStore.checkedFileSize(file, maximumBytes: 4_000_000)) != nil else { return Data() }
                    return (try? Data(contentsOf: file)) ?? Data()
                }.value
                guard !Task.isCancelled else { return }
                if let saved = UIImage(data: data) { image = saved; return }
            }
            let video = storage.playback(clip)
            guard !Task.isCancelled, video.isFileURL,
                  (try? LocalFileStore.checkedFileSize(video, maximumBytes: Int.max)) != nil else { return }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 360)
            if let frame = try? await generator.image(at: .zero), !Task.isCancelled {
                image = UIImage(cgImage: frame.image)
            }
        }
    }
}

/// Uses the same local multi-chunk Whisper engine as the audio journal.
/// The temporary audio is never inserted into the journal's index.
private struct GamingEditorTranscriber: VideoTranscriptionProvider {
    func transcribeVideo(input: VideoTranscriptionInput) async throws -> VideoTranscriptionResult {
        let locale = input.preferredLocale ?? "da-DK"
        let recording = AudioTranscript.Recording(title: "Klip")
        guard case let .fileURL(file) = input.source, file.isFileURL else { throw GamingClipError.invalidVideo }
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer {
            try? FileManager.default.removeItem(at: audio)
            try? FileManager.default.removeItem(at: AudioJournalNative.audio(recording.id))
        }
        let asset = AVURLAsset(url: file)
        guard !(try await asset.loadTracks(withMediaType: .audio)).isEmpty,
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A)
        else { throw GamingClipError.invalidAudio }
        try await export.export(to: audio, as: .m4a)
        try Task.checkCancellation()
        try await AudioJournalNative.importFile(audio, id: recording.id)
        let result = try await Self.captions(recording, locale: locale)
        try Task.checkCancellation()
        let segments = result.segments.compactMap { cue -> TranscriptionSegment? in
            let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, cue.start.isFinite, cue.end.isFinite, cue.start >= 0, cue.end > cue.start else { return nil }
            return TranscriptionSegment(id: cue.id, startTime: cue.start, endTime: cue.end, text: text)
        }
        guard !segments.isEmpty else { throw GamingAssistantClip.Failure.noSpeech }
        return VideoTranscriptionResult(segments: segments)
    }

    @MainActor private static func captions(_ recording: AudioTranscript.Recording, locale: String) async throws -> AudioTranscript.Recording {
        guard AgentWhisper.availableModels(for: locale).contains(where: { $0 != .danish }) else {
            throw GamingAssistantClip.Failure.noCaptionModel
        }
        return try await AudioJournalNative.transcribe(recording, locale: locale, requireTiming: true) { _ in
            try Task.checkCancellation()
        }
    }
}

struct GamingClipEditor: View {
    let clip: GamingClip
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = GamingClipLibrary.shared
    @State private var share: ClipShareFile?
    @State private var saveFailure: String?
    @State private var splitPosition: Double?
    @State private var exportSource: URL?
    @State private var preparing = false
    var body: some View {
        VideoEditorView(clip.title, sourceVideoURL: GamingClipStorage.shared.original(clip), editingConfiguration: GamingClipStorage.shared.configuration(clip),
                        configuration: .init(transcription: .init(provider: GamingEditorTranscriber(), preferredLocale: "da-DK")), onSavedVideo: { result in
            Task {
                await library.save(result, for: clip.id)
                if library.notice?.hasPrefix("Redigeringen kunne ikke") == true { saveFailure = library.notice }
            }
        }, onDismissed: { dismiss() }, onExportedVideoURL: { url in exportSource = url },
        onEditingConfigurationChanged: { configuration in
            // Plan 11 (05B): ægte kladde-autosave fra editoren. Gemmer kun
            // en ugemt kladde; den renderede gemning er fortsat onSavedVideo.
            Task { await library.saveDraft(configuration, for: clip) }
        })
            .onSplitOriginal { splitPosition = $0 }
            .confirmationDialog("Del originalen ved markøren?", isPresented: Binding(
                get: { splitPosition != nil }, set: { if !$0 { splitPosition = nil } }
            ), titleVisibility: .visible, presenting: splitPosition) { position in
                Button("Opret to klip ved " + String(format: "%.2f sek.", position)) {
                    preparing = true
                    Task {
                        defer { preparing = false }
                        do {
                            _ = try await GamingClipStorage.shared.splitOriginal(clip, at: position)
                            await library.refresh()
                            library.notice = "Begge dele er gemt i Dine klip."
                            dismiss()
                        } catch { saveFailure = error.localizedDescription }
                    }
                }
                Button("Annuller", role: .cancel) {}
            } message: { _ in
                Text("Originalen og dine redigeringer bevares. Begge nye klip starter uden effekter. Lad mindst 0,1 sek. være på hver side.")
            }
            .confirmationDialog("Vælg filformat", isPresented: Binding(
                get: { exportSource != nil }, set: { if !$0 { exportSource = nil } }
            ), titleVisibility: .visible, presenting: exportSource) { url in
                Button("MP4") { prepareShare(url, type: .mp4) }
                Button("MOV") { prepareShare(url, type: .mov) }
                Button("Annuller", role: .cancel) {}
            }
            .tint(palette.cyan)
            .overlay { if library.working || preparing { ProgressView("Gemmer projekt …").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20)) } }
            .disabled(library.working || preparing).interactiveDismissDisabled(library.working || preparing)
            .sheet(item: $share) { file in
                ClipShareSheet(url: file.url).onDisappear {
                    if file.temporary { try? FileManager.default.removeItem(at: file.url) }
                }
            }
            .alert("Kunne ikke gemme", isPresented: Binding(get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } })) {
                Button("OK", role: .cancel) { saveFailure = nil }
            } message: { Text(saveFailure ?? "") }
    }

    private func prepareShare(_ url: URL, type: AVFileType) {
        let ext = type == .mov ? "mov" : "mp4"
        if url.pathExtension.lowercased() == ext { share = ClipShareFile(url: url); return }
        preparing = true
        Task {
            defer { preparing = false }
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            do {
                guard let session = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: AVAssetExportPresetPassthrough),
                      session.supportedFileTypes.contains(type) else { throw GamingClipError.exportFailed }
                try await session.export(to: target, as: type)
                guard !(try await AVURLAsset(url: target).loadTracks(withMediaType: .video)).isEmpty else {
                    throw GamingClipError.exportFailed
                }
                share = ClipShareFile(url: target, temporary: true)
            } catch {
                try? FileManager.default.removeItem(at: target)
                saveFailure = error.localizedDescription
            }
        }
    }
}

private struct ClipShareFile: Identifiable { let id = UUID(); let url: URL; var temporary = false }
private struct ClipShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Vis den samme centrering med kanter som GamingMontage bruger ved eksport.
private struct MontageFramePreview: View {
    let clip: GamingClip
    let format: GamingMontageFormat
    @State private var frame: UIImage?
    private var ratio: CGFloat { format == .portrait ? 9.0 / 16.0 : format == .square ? 1.0 : 16.0 / 9.0 }
    var body: some View {
        Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                Color.black
                if let frame {
                    Image(uiImage: frame).resizable().scaledToFit()
                } else {
                    ClipThumbnail(clip: clip)
                        .overlay(alignment: .bottomLeading) {
                            Text("Miniature").font(.caption).foregroundStyle(.white)
                                .padding(5).background(.black.opacity(0.75))
                        }
                }
            }
            .clipped()
            .clipShape(.rect(cornerRadius: 10))
            .task(id: "\(clip.id)-\(clip.updated)") {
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
    @ObservedObject private var montage = GamingMontage.shared
    @StateObject private var soundtrack = GamingSoundtrack()
    @State private var selected: [UUID] = []
    @State private var format = GamingMontageFormat.landscape
    @State private var matchMusic = false
    @State private var useCrossfade = false
    @State private var crossfadeSeconds = 0.5
    private var montageTransition: GamingMontageTransition { useCrossfade ? .crossfade(seconds: crossfadeSeconds) : .none }
    private var ordered: [GamingClip] { selected.compactMap { id in library.clips.first { $0.id == id } } }
    var body: some View {
        NavigationStack {
            List {
                Section("1. Tryk i afspilningsrækkefølge · \(selected.count)/12") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 10)], spacing: 14) {
                        ForEach(library.clips) { clip in
                            let number = selected.firstIndex(of: clip.id).map { $0 + 1 }
                            Button {
                                if let index = selected.firstIndex(of: clip.id) { selected.remove(at: index) }
                                else if selected.count < 12 { selected.append(clip.id) }
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Color.clear.frame(height: 92)
                                        .overlay { ClipThumbnail(clip: clip) }
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .overlay(alignment: .topLeading) {
                                            if let number {
                                                Text("\(number)").font(.headline.monospacedDigit())
                                                    .foregroundStyle(.white).padding(7)
                                                    .background(.black.opacity(0.8), in: Circle()).padding(5)
                                                    .accessibilityHidden(true)
                                            }
                                        }
                                    Text(clip.title).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                                }
                            }.buttonStyle(MusePress())
                                .accessibilityValue(number.map { "Nummer \($0)" } ?? "Ikke valgt")
                                .accessibilityAddTraits(number == nil ? [] : .isSelected)
                                .disabled(montage.working || (number == nil && selected.count >= 12))
                        }
                    }
                }.museRowSurface()
                Section("Brug i agentchatten") {
                    MusicPictureButton(title: "Giv agenten de valgte klip", art: .office, symbol: "bubble.left.and.bubble.right", height: 94) {
                        guard ordered.map(\.id) == selected, publishAgentClipSelection(selected) else { return }
                        library.notice = "Klip klar til agentchatten i 15 minutter. Skriv, hvad agenten skal lave."
                        dismiss()
                    }.disabled(!(1...3).contains(selected.count) || montage.working || ordered.count != selected.count)
                    Text("Vælg 1–3 klip. Agenten har adgang i 15 minutter.").font(.footnote)
                }.museRowSurface()
                Section("2. Vælg format") {
                    Picker("Format", selection: $format) { ForEach(GamingMontageFormat.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                        .disabled(montage.working)
                    Picker("Overgang", selection: $useCrossfade) {
                        Text("Ingen").tag(false)
                        Text("Crossfade").tag(true)
                    }.pickerStyle(.segmented)
                        .disabled(montage.working)
                    if useCrossfade {
                        Picker("Varighed", selection: $crossfadeSeconds) {
                            Text("0,3 sek.").tag(0.3)
                            Text("0,5 sek.").tag(0.5)
                            Text("1,0 sek.").tag(1.0)
                        }.pickerStyle(.segmented)
                            .disabled(montage.working)
                    }
                    // Runde D (07D): se rammens form på det første valgte klip,
                    // før montagen eksporteres. Hele billedet bevares med kanter.
                    if let first = ordered.first {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Forhåndsvisning · " + format.rawValue).font(.caption.weight(.semibold))
                            MontageFramePreview(clip: first, format: format)
                                .frame(maxHeight: 220)
                            Text("Hele billedet bevares med kanter.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("Med lyd · 1080p · 30 billeder i sekundet").font(.footnote)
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
                        MusicPictureButton(title: "Saml \(selected.count) klip", art: .camera, symbol: "film.stack", height: 104) {
                            soundtrack.stopPreview()
                            montage.start(clips: ordered, format: format, mix: soundtrack.mix,
                                          matchMusic: matchMusic && soundtrack.mix.music != nil && soundtrack.mix.voice == nil,
                                          transition: montageTransition)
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
