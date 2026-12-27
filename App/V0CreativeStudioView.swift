// Klargør og eksporterer briefs til de eksisterende video- og billedværksteder.

import AVFoundation
import AVKit
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct V0CreativeStudioView: View {
    let openVideo: () -> Void
    let openImages: (String) -> Void
    var api: LiveAPI? = nil
    var showRecentClips = true

    private enum Page: String, CaseIterable, Identifiable {
        case video = "Video Studio", images = "Billedværksted"
        var id: Self { self }
    }

    private enum Format: String, CaseIterable, Identifiable {
        case portrait = "9:16", square = "1:1", landscape = "16:9"
        var id: Self { self }

        var ratio: CGFloat {
            switch self {
            case .portrait: 9.0 / 16
            case .landscape: 16.0 / 9
            case .square: 1
            }
        }
    }

    private enum Style: String, CaseIterable, Identifiable {
        case cinematic = "Cinematic", calm = "Rolig", hype = "Hype", documentary = "Dokumentar", minimal = "Minimal"
        var id: Self { self }
    }

    private struct Draft {
        var idea = ""
        var format: Format = .portrait
        var style: Style = .cinematic
        var material: [String] = []
    }

    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showingSong = false
    @State private var showingClips = false
    @State private var planning = false
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var page: Page = .video
    @State private var videoDraft = Draft()
    @State private var imageDraft = Draft()
    @State private var subtitles = true
    @State private var importing = false
    @State private var exporting = false
    @State private var document: V0StudioBriefDocument?
    @State private var prepared: String?
    @State private var notice: String?
    @FocusState private var editingIdea: Bool

    private var draft: Draft { page == .video ? videoDraft : imageDraft }
    private var draftBinding: Binding<Draft> { page == .video ? $videoDraft : $imageDraft }
    private var idea: String { draft.idea.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { prepared == brief }
    private var canPrepare: Bool { !idea.isEmpty && idea.count <= 2_000 }
    private var brief: String {
        var sections = ["# \(page.rawValue)", "## Din idé\n\(idea)"]
        if !draft.material.isEmpty {
            sections.append("## Materiale\n" + draft.material.map { "- \($0)" }.joined(separator: "\n"))
        }
        var expression = "## Udtryk\n- Format · \(draft.format.rawValue)\n- Stil · \(draft.style.rawValue)"
        if page == .video { expression += "\n- Ønske om undertekster (kun prompttekst) · \(subtitles ? "Ja" : "Nej")" }
        sections.append(expression)
        return sections.joined(separator: "\n\n") + "\n"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.l) {
                studioLaunchers
                Button(action: openVideo) {
                    HStack(spacing: 12) {
                        if let art = palette.isDark ? MusePlace.studio.darkArtwork : MusePlace.studio.artwork {
                            MuseThumbnail(image: art, height: 56).frame(width: 86)
                        }
                        Text("Video Studio").font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                    .fadedGlassSurface(radius: 18)
                }
                .buttonStyle(MusePress())
                if showRecentClips { StudioRecentClips() }
                DisclosureGroup(isExpanded: $planning) {
                    VStack(alignment: .leading, spacing: FadedSpacing.l) {
                        pagePicker
                        if page == .video { DisclosureGroup("Vis format") { compositionPreview } }
                        ideaCard
                        materialCard
                        expressionCard
                        if page == .video {
                            NavigationLink {
                                PCVideoGenerationView(api: api, initialPrompt: idea)
                            } label: {
                                Label("Brug idéen til AI-video", systemImage: "film")
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                            .buttonStyle(FadedButtonStyle(kind: .secondary))
                        }
                    }
                } label: {
                    Label("Planlæg et projekt", systemImage: "square.and.pencil")
                        .font(.headline).frame(minHeight: 44)
                }
                if let notice { FadedToast(notice, tone: .info) }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Skab")
        .sheet(isPresented: $showingSong) { SongStudioView(api: api) }
        .fullScreenCover(isPresented: $showingClips) { GamingClipsView { showingClips = false } }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if planning {
                Button("Eksportér brief", systemImage: "square.and.arrow.up", action: exportBrief)
                    .labelStyle(.iconOnly).disabled(!canPrepare)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if planning { primaryAction } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .image, .audio, .pdf, .plainText],
                      allowsMultipleSelection: true, onCompletion: importMaterial)
        .fileExporter(isPresented: $exporting, document: document, contentType: V0StudioBriefDocument.contentType,
                      defaultFilename: "fadedai-brief") { result in
            if case .failure(let error) = result {
                AppDiagnostics.record(error)
                notice = "Briefen kunne ikke gemmes. Prøv en anden placering."
            }
        }
    }

    @ViewBuilder private var pagePicker: some View {
        let picker = Picker("Værksted", selection: $page) { ForEach(Page.allCases) { Text($0.rawValue).tag($0) } }
        if typeSize.isAccessibilitySize { picker.pickerStyle(.menu).frame(minHeight: 44) }
        else { picker.pickerStyle(.segmented) }
    }

    private var studioLaunchers: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 12) {
            Button { openImages(imageDraft.idea) } label: {
                studioTile("Billeder", "photo", MuseTool.photo.artwork)
            }
            NavigationLink {
                PCVideoGenerationView(api: api, initialPrompt: videoDraft.idea.trimmingCharacters(in: .whitespacesAndNewlines))
            } label: {
                studioTile("AI-video", "film", palette.isDark ? MusePlace.video.darkArtwork : MusePlace.video.artwork)
            }
            Button { showingSong = true } label: {
                studioTile("Lav sang", "music.mic", MuseTool.mic.artwork)
            }
            if showRecentClips {
                Button { showingClips = true } label: {
                    studioTile("Klip", "scissors", palette.isDark ? MusePlace.arcade.darkArtwork : MusePlace.arcade.artwork)
                }
            }
            NavigationLink { FadedCaptureView() } label: {
                studioTile("Kamera", "camera", MuseTool.camera.artwork)
            }
            NavigationLink { PCMeshGenerationView(api: api) } label: {
                studioTile("3D på PC", "cube", palette.isDark ? MusePlace.models.darkArtwork : MusePlace.models.artwork)
            }
        }
        .buttonStyle(MusePress())
    }

    private func studioTile(_ title: String, _ symbol: String, _ artwork: Image?) -> some View {
        Label(title, systemImage: symbol)
            .font(.headline).foregroundStyle(.white)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(opaque ? Color.black : Color.black.opacity(0.52))
            .frame(maxWidth: .infinity, minHeight: 138, alignment: .bottomLeading)
            .background {
                if let artwork {
                    artwork.resizable().scaledToFill().accessibilityHidden(true)
                } else { palette.raised }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(palette.border)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18))
    }

    private var compositionPreview: some View {
        FadedCard(size: .hero) {
            VStack(spacing: FadedSpacing.m) {
                RoundedRectangle(cornerRadius: FadedRadius.medium)
                    .fill(LinearGradient(colors: [palette.raised, palette.cyan.opacity(0.18), palette.purple.opacity(0.20)],
                                         startPoint: .bottomLeading, endPoint: .topTrailing))
                    .aspectRatio(draft.format.ratio, contentMode: .fit)
                    .frame(maxWidth: 180, maxHeight: 150)
                    .overlay { Image(systemName: "viewfinder").font(.title2).foregroundStyle(palette.secondary) }
                    .accessibilityHidden(true)
                Label("\(draft.format.rawValue) · Kompositionspreview", systemImage: "aspectratio")
                    .font(.footnote.weight(.semibold))
            }.frame(maxWidth: .infinity)
        }
    }

    private var ideaCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("01 / Din idé")
                TextField(page == .video ? "Hvad skal videoen handle om?" : "Hvad skal billedet forestille?",
                          text: draftBinding.idea, axis: .vertical)
                    .lineLimit(3...6).focused($editingIdea)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var materialCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("02 / Materiale · valgfrit")
                FadedDetailText("Gem op til 10 filnavne i briefen som reference.")
                ForEach(draft.material, id: \.self) { name in
                    HStack {
                        Text(name).lineLimit(2).truncationMode(.middle)
                        Spacer(minLength: FadedSpacing.s)
                        Button("Fjern \(name)", systemImage: "xmark") {
                            draftBinding.material.wrappedValue = draft.material.filter { $0 != name }
                        }
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    }
                }
                FadedSecondaryButton("Tilføj filnavne · \(draft.material.count)/10", icon: "paperclip") {
                    editingIdea = false
                    importing = true
                }.disabled(draft.material.count >= 10)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var expressionCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("03 / Udtryk")
                FadedDetailText("Dine valg følger med, når du eksporterer briefen.")
                Picker("Format", selection: draftBinding.format) { ForEach(Format.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Stil", selection: draftBinding.style) { ForEach(Style.allCases) { Text($0.rawValue).tag($0) } }
                if page == .video { Toggle("Ønske: undertekster (kun prompttekst)", isOn: $subtitles) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var primaryAction: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if ready {
                FadedDetailText(page == .video
                                ? "Brief klar. Brug den som reference, når du vælger klip og opskrift i Video Studio."
                                : "Brief klar. Din idé følger med til billedværkstedet.")
            } else if !canPrepare {
                FadedDetailText(idea.isEmpty ? "Skriv din idé for at klargøre briefen." : "Forkort idéen til højst 2.000 tegn.")
            }
            FadedPrimaryButton(ready ? "Åbn \(page.rawValue)" : "Klargør brief", icon: ready ? "arrow.up.right" : "doc.text") {
                editingIdea = false
                if ready {
                    if page == .video { openVideo() }
                    else { openImages(idea) }
                } else { prepared = brief }
            }.disabled(!canPrepare)
        }
        .padding(FadedSpacing.edge)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(palette.background)
    }

    private func exportBrief() {
        guard canPrepare else { return }
        editingIdea = false
        document = V0StudioBriefDocument(text: brief)
        exporting = true
    }

    private func importMaterial(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var material = draft.material
            for url in urls where material.count < 10 {
                let name = url.lastPathComponent.components(separatedBy: .newlines).joined(separator: " ")
                if !name.isEmpty && !material.contains(name) { material.append(name) }
            }
            draftBinding.material.wrappedValue = material
        case .failure(let error):
            AppDiagnostics.record(error)
            notice = "Filnavnene kunne ikke tilføjes. Prøv at vælge dem igen."
        }
    }
}

@MainActor struct FadedCaptureView: View {
    var modal = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var capturing = false
    @State private var requesting = false
    @State private var clip: URL?
    @State private var player: AVPlayer?
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                if let player {
                    StudioFittedVideo(player: player).id(ObjectIdentifier(player))
                        .clipShape(.rect(cornerRadius: FadedRadius.medium))
                }
                if let clip {
                    ShareLink(item: clip) { Label("Gem eller del optagelse", systemImage: "square.and.arrow.up") }
                        .frame(minHeight: 44)
                    Button("Kassér optagelse", role: .destructive, action: clear).frame(minHeight: 44)
                } else {
                    FadedDetailText("Optag op til ét minut. Gem klippet via delingsmenuen, før du lukker kameraet.")
                    FadedPrimaryButton("Åbn kamera", icon: "video", action: begin)
                        .disabled(requesting || !UIImagePickerController.isSourceTypeAvailable(.camera))
                }
                if let errorText { FadedDetailText(errorText) }
                if !UIImagePickerController.isSourceTypeAvailable(.camera) {
                    FadedDetailText("Denne enhed har intet tilgængeligt kamera.")
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 580)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .navigationTitle("FadedAI Kamera")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if modal { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
        .fullScreenCover(isPresented: $capturing) {
            FadedVideoCapture { result in
                capturing = false
                switch result {
                case .some(.success(let url)): clip = url; player = AVPlayer(url: url)
                case .some(.failure): errorText = "Optagelsen kunne ikke klargøres. Prøv igen med et kortere klip."
                case nil: break
                }
            }
            .ignoresSafeArea()
        }
        .onChange(of: phase) { _, phase in if phase != .active { player?.pause() } }
        .onDisappear { clear() }
    }

    private func begin() {
        guard !requesting, UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
        requesting = true
        Task {
            defer { requesting = false }
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                errorText = "Giv FadedAI kameraadgang i Indstillinger, og prøv igen."
                return
            }
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                errorText = "Giv FadedAI mikrofonadgang i Indstillinger for at optage med lyd."
                return
            }
            errorText = nil
            capturing = true
        }
    }

    private func clear() {
        player?.pause()
        player = nil
        if let clip { try? FileManager.default.removeItem(at: clip) }
        clip = nil
    }
}

@MainActor private struct FadedVideoCapture: UIViewControllerRepresentable {
    let completed: (Result<URL, Error>?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completed: completed) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.delegate = context.coordinator
        camera.sourceType = .camera
        camera.mediaTypes = [UTType.movie.identifier]
        camera.cameraCaptureMode = .video
        camera.videoMaximumDuration = 60
        camera.videoQuality = .typeHigh
        return camera
    }

    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completed: (Result<URL, Error>?) -> Void

        init(completed: @escaping (Result<URL, Error>?) -> Void) { self.completed = completed }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completed(nil) }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let source = info[.mediaURL] as? URL else {
                completed(.failure(LocalFileStore.Failure.invalidFile))
                return
            }
            let file = URL.temporaryDirectory.appending(path: "FadedAI-\(UUID().uuidString).mov")
            do {
                _ = try LocalFileStore.checkedFileSize(source, maximumBytes: 450_000_000)
                try FileManager.default.copyItem(at: source, to: file)
                try LocalFileStore.protectFile(file)
                completed(.success(file))
            } catch {
                try? FileManager.default.removeItem(at: file)
                completed(.failure(error))
            }
        }
    }
}

private struct V0StudioBriefDocument: FileDocument {
    static let contentType = UTType(filenameExtension: "md") ?? .plainText
    static let readableContentTypes = [contentType]
    let text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
        self.text = text
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
