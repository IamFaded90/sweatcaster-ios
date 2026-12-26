import AVFoundation
import AVKit
import SwiftUI

@MainActor struct StudioVideoCameraButton: View {
    let source: URL
    let aspectRatio: CGFloat
    var beforeOpen: () -> Void = {}
    @State private var showingCamera = false

    var body: some View {
        FadedSecondaryButton("Justér kamerabevægelse", icon: "viewfinder") {
            beforeOpen()
            showingCamera = true
        }
        .sheet(isPresented: $showingCamera) {
            StudioVideoCameraSheet(source: source, aspectRatio: aspectRatio)
        }
    }
}

@MainActor private struct StudioVideoCameraSheet: View {
    private struct Version {
        let url: URL
        let move: StudioVideoCamera.Move
        let strength: StudioVideoCamera.Strength
        var title: String { "\(move.title) · \(strength.title)" }
    }

    let source: URL
    let aspectRatio: CGFloat
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @State private var coverFrame: CGImage?
    @State private var move = StudioVideoCamera.Move.dollyIn
    @State private var strength = StudioVideoCamera.Strength.subtle
    @State private var player: AVPlayer?
    @State private var version: Version?
    @State private var showingVersion = false
    @State private var renderTask: Task<Void, Never>?
    @State private var stopping = false
    @State private var saveTask: Task<Void, Never>?
    @State private var saved = false
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.m) {
                    if let player {
                        VideoPlayer(player: player)
                            .aspectRatio(aspectRatio, contentMode: .fit)
                            .frame(maxHeight: 420)
                            .clipShape(RoundedRectangle(cornerRadius: FadedRadius.card))
                            .accessibilityLabel(showingVersion ? "Video med kamerabevægelse" : "Original video")
                        if let file = (player.currentItem?.asset as? AVURLAsset)?.url {
                            StudioFrameTimeline(file: file, player: player).id(file)
                        }
                    }
                    if let version {
                        Picker("Forhåndsvisning", selection: Binding(
                            get: { showingVersion },
                            set: { show($0) }
                        )) {
                            Text("Original").tag(false)
                            Text("Ny version").tag(true)
                        }.pickerStyle(.segmented).disabled(saveTask != nil || renderTask != nil)
                        if showingVersion { FadedDetailText(version.title) }
                    }
                    controls
                    if let version { saveControls(version) }
                    if let notice { FadedDetailText(notice) }
                }
                .padding(FadedSpacing.edge)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background { FadedBackground() }
            .navigationTitle("Kamerabevægelse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() }.disabled(saveTask != nil) } }
        }
        .interactiveDismissDisabled(saveTask != nil)
        .onAppear { if player == nil { player = AVPlayer(url: source) } }
        .task(id: source) {
            coverFrame = nil
            guard source.isFileURL else { return }
            let image = AVAssetImageGenerator(asset: AVURLAsset(url: source))
            image.appliesPreferredTrackTransform = true
            image.maximumSize = CGSize(width: 520, height: 360)
            if let frame = try? await image.image(at: .zero), !Task.isCancelled {
                coverFrame = frame.image
            }
        }
        .onChange(of: phase) { _, value in
            if value != .active { player?.pause() }
            if value == .background { stop() }
        }
        .onDisappear {
            renderTask?.cancel()
            saveTask?.cancel()
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            if let version { Self.remove(version.url) }
        }
    }

    private func movementChoice(_ option: StudioVideoCamera.Move) -> some View {
        let selected = move == option
        return Button {
            move = option
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear.frame(height: 98)
                    .overlay {
                        if let coverFrame {
                            Image(decorative: coverFrame, scale: 1)
                                .resizable().scaledToFill()
                                .scaleEffect(option == .dollyIn ? CGFloat(strength.maximumZoom) : 1)
                        } else if let camera = MuseTool.camera.artwork {
                            camera.resizable().scaledToFill()
                        }
                    }
                    .clipped()
                    .overlay(alignment: .bottomLeading) {
                        Image(systemName: option == .dollyIn ? "plus.magnifyingglass" : "minus.magnifyingglass")
                            .font(.headline).foregroundStyle(.white).padding(7)
                            .background(.black.opacity(0.7), in: Circle()).padding(6)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 13)).accessibilityHidden(true)
                HStack {
                    Text(option.title).multilineTextAlignment(.leading).font(.subheadline.weight(.semibold))
                    if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                }.foregroundStyle(palette.text).padding(.horizontal, 4)
            }.padding(6).fadedGlassSurface(radius: 16, border: selected ? palette.iris : palette.border)
        }
        .buttonStyle(MusePress()).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var controls: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 8)], spacing: 8) {
                    ForEach(StudioVideoCamera.Move.allCases) { movementChoice($0) }
                }
                .disabled(renderTask != nil || saveTask != nil)
                .animation(reducedMotion || calmMotion ? nil : .easeInOut(duration: 0.22), value: strength)
                Picker("Styrke", selection: $strength) {
                    ForEach(StudioVideoCamera.Strength.allCases) { Text($0.title).tag($0) }
                }.frame(minHeight: 44).disabled(renderTask != nil || saveTask != nil)
                if renderTask != nil {
                    ProgressView(stopping ? "Stopper kamerabevægelsen…" : "Laver en ny videoversion…")
                    Button("Stop", systemImage: "stop.circle", action: stop).frame(minHeight: 44).disabled(stopping)
                } else {
                    FadedPrimaryButton(version == nil ? "Lav forhåndsvisning" : "Lav en ny forhåndsvisning",
                                       icon: "viewfinder", action: render)
                        .disabled(saveTask != nil || (version?.move == move && version?.strength == strength))
                }
            }
        }
    }

    private func saveControls(_ version: Version) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                if saveTask != nil { ProgressView("Gemmer i Klip…") }
                else if renderTask == nil {
                    if !showingVersion || move != version.move || strength != version.strength {
                        FadedDetailText("Den færdige prøve er \(version.title). Se den igen, eller lav en ny prøve med dine valgte indstillinger.")
                        FadedSecondaryButton("Vis den færdige prøve", icon: "play.rectangle") {
                            move = version.move; strength = version.strength
                            show(true)
                        }
                    } else {
                        if saved { Label("Gemt i Klip", systemImage: "checkmark.circle") }
                        else {
                            FadedDetailText("Den viste version gemmes som et nyt klip på iPhone. Originalen bevares.")
                            FadedSecondaryButton("Gem i Klip", icon: "film.stack") { save(version) }
                        }
                        ShareLink(item: version.url) { Label("Del den nye version", systemImage: "square.and.arrow.up") }
                            .frame(minHeight: 44)
                    }
                }
            }
        }
    }

    private func render() {
        guard renderTask == nil, saveTask == nil else { return }
        let chosenMove = move, chosenStrength = strength
        player?.pause()
        notice = nil
        renderTask = Task {
            defer { renderTask = nil; stopping = false }
            do {
                let url = try await StudioVideoCamera.render(chosenMove, source: source, strength: chosenStrength)
                var retained = false
                defer { if !retained { Self.remove(url) } }
                try Task.checkCancellation()
                let previous = version?.url
                version = .init(url: url, move: chosenMove, strength: chosenStrength)
                saved = false
                show(true, force: true)
                retained = true
                if let previous { Self.remove(previous) }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    notice = "Forsøget er stoppet. Dit klip er bevaret."
                } else {
                    AppDiagnostics.record(error)
                    notice = error.localizedDescription
                }
            }
        }
    }

    private func stop() {
        guard let renderTask, !stopping else { return }
        stopping = true
        renderTask.cancel()
    }

    private func show(_ requested: Bool, force: Bool = false) {
        guard let player, force || requested != showingVersion else { return }
        let url = requested ? version?.url : source
        guard let url else { return }
        let time = player.currentTime()
        player.pause()
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        if time.seconds.isFinite, time.seconds >= 0 {
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        showingVersion = requested
    }

    private func save(_ version: Version) {
        guard saveTask == nil, renderTask == nil, !saved, showingVersion,
              self.version?.url == version.url, move == version.move, strength == version.strength else { return }
        notice = nil
        saveTask = Task {
            defer { saveTask = nil }
            do {
                _ = try await GamingClipStorage.shared.importClip(version.url, title: "Video · " + version.move.title)
                saved = true
                await GamingClipLibrary.shared.refresh()
            } catch {
                guard !Task.isCancelled else { return }
                AppDiagnostics.record(error)
                notice = "Versionen kunne ikke gemmes i Klip. Du kan stadig afspille eller dele den."
            }
        }
    }

    private static func remove(_ url: URL) {
        try? Media(url: url, demo: false).discardTemporaryCopy()
    }
}
