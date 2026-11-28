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

struct GamingClipsView: View {
    let onBack: () -> Void
    @Environment(\.fadedPalette) private var palette
    @ObservedObject private var library = GamingClipLibrary.shared
    @State private var photo: PhotosPickerItem?
    @State private var showFiles = false
    @State private var showMontage = false
    @State private var chatClip: GamingClip?
    @State private var editing: GamingClip?
    @State private var importingPhoto = false
    @State private var showCredits = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 14) {
                        Image(systemName: "timeline.selection").font(.largeTitle)
                        Text("Gør dit spiløjeblik\ntil et highlight.").font(.largeTitle.bold())
                        Text("Klip, slowmotion og din egen speak. Direkte på iPhone.").font(.callout)
                        HStack {
                            PhotosPicker(selection: $photo, matching: .videos) { Label("Vælg video", systemImage: "photo.on.rectangle") }
                                .buttonStyle(.borderedProminent)
                            Button("Filer", systemImage: "folder") { showFiles = true }.buttonStyle(.bordered)
                        }.disabled(library.working || importingPhoto)
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(Color(red: 0.07, green: 0.12, blue: 0.22))
                        .background(LinearGradient(colors: [Color(red: 0.74, green: 0.78, blue: 1), Color(red: 0.61, green: 0.83, blue: 0.98)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 26))
                    if importingPhoto { ProgressView("Henter video fra Fotos …") }
                    if library.working { ProgressView("Arbejder med dit klip …") }
                    if let notice = library.notice { Text(notice).font(.callout).foregroundStyle(palette.secondary) }
                    HStack {
                        Text("Dine klip").font(.title2.bold())
                        Spacer()
                        Button("Lav montage", systemImage: "rectangle.stack") { showMontage = true }.disabled(library.clips.count < 2 || library.working)
                    }
                    if library.clips.isEmpty {
                        ContentUnavailableView("Plads til dine bedste øjeblikke", systemImage: "film.stack", description: Text("Vælg en video fra Fotos eller Filer. Originalen bliver bevaret, når du gemmer din redigering."))
                    }
                    LazyVStack(spacing: 12) {
                        ForEach(library.clips) { clip in
                            Button { editing = clip } label: {
                                HStack(spacing: 16) {
                                    ClipThumbnail(clip: clip).frame(width: 92, height: 64).clipShape(RoundedRectangle(cornerRadius: 12))
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(clip.title).font(.headline).lineLimit(2)
                                        Text("\(Int(clip.duration) / 60):\(String(format: "%02d", Int(clip.duration) % 60)) · \(clip.edited == nil ? "Original" : "Redigeret")").font(.caption).foregroundStyle(palette.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                }.padding(14).fadedGlassSurface(radius: 20).foregroundStyle(palette.text)
                            }.buttonStyle(.plain).disabled(library.working)
                            Button("Ret i chat", systemImage: "bubble.left.and.text.bubble.right") { chatClip = clip }
                                .frame(maxWidth: .infinity, alignment: .trailing).padding(.bottom, 8).disabled(library.working)
                        }
                    }
                    Text("VideoEditorKit · Alt redigeres på telefonen. Fotos i iCloud skal hentes til telefonen før offline brug.").font(.footnote).foregroundStyle(palette.secondary)
                }.padding(FadedSpacing.edge)
            }.background { FadedBackground() }.foregroundStyle(palette.text)
                .navigationTitle("Klip").navigationBarBackButtonHidden(true).toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Tilbage", systemImage: "chevron.left", action: onBack) }
                    ToolbarItem(placement: .topBarTrailing) { Button("Om Klip", systemImage: "info.circle") { showCredits = true } }
                }
        }
        .task { await library.refresh() }
        .task(id: photo) {
            guard let photo else { return }
            importingPhoto = true
            defer { importingPhoto = false }
            do {
                guard let transfer = try await photo.loadTransferable(type: GamingClipTransfer.self) else { throw GamingClipError.invalidVideo }
                defer { try? FileManager.default.removeItem(at: transfer.url.deletingLastPathComponent()) }
                try Task.checkCancellation()
                await library.importClip(transfer.url)
            } catch { library.notice = error.localizedDescription }
            self.photo = nil
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .video]) { result in
            switch result {
            case .success(let url): Task { await library.importClip(url) }
            case .failure(let error): library.notice = error.localizedDescription
            }
        }
        .fullScreenCover(item: $editing) { clip in GamingClipEditor(clip: clip) }
        .sheet(isPresented: $showMontage) { GamingMontageView() }
        .sheet(item: $chatClip) { GamingClipChat(clip: $0) }
        .sheet(isPresented: $showCredits) { ArcadeCredits() }
    }
}

private struct ClipThumbnail: View {
    let clip: GamingClip
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo.opacity(0.7), .blue.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "play.rectangle.fill").font(.title).foregroundStyle(.white) }
        }.clipped().task(id: clip.thumbnail) {
            guard let name = clip.thumbnail else { return }
            image = UIImage(contentsOfFile: GamingClipStorage.shared.folder(clip).appendingPathComponent(name).path)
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
            .tint(.blue).accentColor(.blue)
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

private struct GamingMontageView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var library = GamingClipLibrary.shared
    @StateObject private var montage = GamingMontage()
    @StateObject private var soundtrack = GamingSoundtrack()
    @State private var selected: [UUID] = []
    @State private var format = GamingMontageFormat.landscape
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
                }
                Section("2. Vælg format") {
                    Picker("Format", selection: $format) { ForEach(GamingMontageFormat.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                        .disabled(montage.working)
                    Text("Klippene samles med deres lyd. Hele billedet bevares, også når klippene har forskellige formater. Montagen gemmes i 1080p ved 30 billeder i sekundet.").font(.footnote)
                }
                Section("3. Musik og speak") {
                    GamingSoundtrackView(audio: soundtrack).disabled(montage.working)
                }
                Section {
                    if montage.working {
                        ProgressView(value: montage.fraction)
                        Button("Stop", role: .destructive) { montage.cancel() }
                    } else {
                        Button("Saml \(selected.count) klip", systemImage: "film.stack") {
                            soundtrack.stopPreview(); montage.start(clips: ordered, format: format, mix: soundtrack.mix)
                        }.disabled(!(2...12).contains(selected.count) || soundtrack.busy || soundtrack.recording)
                    }
                    if !montage.status.isEmpty { Text(montage.status).font(.callout) }
                    if let result = montage.result { ShareLink(item: result) { Label("Del montage", systemImage: "square.and.arrow.up") } }
                    Text("Bliv i appen, mens montagen samles. Dine originale klip og redigeringer bliver bevaret.").font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("Din montage").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Færdig") { dismiss() }.disabled(montage.working) } }
                .interactiveDismissDisabled(montage.working)
        }.onChange(of: scenePhase) { _, phase in if phase == .background { montage.cancel() } }
            .onDisappear { montage.cancel() }
    }
}
