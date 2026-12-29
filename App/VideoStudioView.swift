// Viser Video Studio, spilmapper, klipvalg og start af videojobs.

import AVKit
import SwiftUI
import UIKit

struct Media: Identifiable {
    let id = UUID()
    let url: URL
    let demo: Bool
    var quality: VideoQualitySource? = nil

    func discardTemporaryCopy() throws {
        let name = url.deletingPathExtension().lastPathComponent
        guard !demo, url.pathExtension == "mp4", name.hasPrefix("Sweat-"),
              UUID(uuidString: String(name.dropFirst("Sweat-".count))) != nil else {
            throw LocalFileStore.Failure.invalidPath
        }
        try LocalFileStore(root: FileManager.default.temporaryDirectory).delete(url)
    }
}

extension Home {
    var videoStudio: some View {
        NavigationStack {
            videoPageContent
                .navigationTitle(openVideoFolder?.title ?? "Video Studio")
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(true)
                .toolbarBackground(.hidden, for: .navigationBar)
                .background { FadedBackground(variant: .standard) }
                .safeAreaInset(edge: .top, spacing: 0) { videoPageBar }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if videoPage == .recipe || !model.selected.isEmpty { videoBottomBar }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if openVideoFolder != nil {
                            Button("Spilmapper", systemImage: "chevron.left") { selectedGameFolder = nil }
                        } else {
                            Button("Tilbage", systemImage: "chevron.left", action: goBack)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink { VeoCloudVideo(api: model.api as? LiveAPI) } label: {
                            Label("Veo", systemImage: "video.badge.plus").labelStyle(.titleOnly)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                    }
                }
                .onChange(of: model.selected) { if !model.selected.isEmpty { videoStartNotice = nil } }
        }
        .navigationBarBackButtonHidden(true)
        .task(id: videoFolderScope) {
            guard let server = videoFolderScope, videoFolderServer != server else { return }
            await loadGameFolders(for: server)
        }
    }

    @ViewBuilder private var videoPageContent: some View {
        switch videoPage {
        case .clips:
            videoSection {
                if let folder = openVideoFolder {
                    clipSelectionSummary
                    videoFolderScreen(folder)
                } else {
                    if !model.isDemo, !savedVideoEntries.isEmpty {
                        SavedVideoStage(files: savedVideoEntries.map(\.file), active: space == .gallery && !showSavedVideos && media == nil,
                                        openLibrary: { reloadSavedVideos(); showSavedVideos = true }) {
                            videoQueueSpotlight
                        }
                    } else { videoQueueSpotlight }
                    videoStudioHeader
                    if !model.isDemo { StudioRecentClips(compact: true) }
                    clipSection
                }
            }
            .onAppear { if !model.isDemo { reloadSavedVideos() } }
            .onChange(of: showSavedVideos) { if !showSavedVideos && !model.isDemo { reloadSavedVideos() } }
            .refreshable { await refreshVideoStudio() }
        case .recipe:
            videoSection {
                videoStudioHeader
                moodSection
            }
            .refreshable { await model.refresh() }
        case .jobs:
            ScrollViewReader { scroll in
                videoSection {
                    VStack(alignment: .leading, spacing: FadedSpacing.section) {
                        videoOutboxSection
                        jobSection
                    }.id("video-jobs-top")
                }
                .refreshable { await model.refresh(); await refreshQualitySupport() }
                .task(id: model.connected ? (model.api as? LiveAPI)?.queueTargetID : nil) { await refreshQualitySupport() }
                .task(id: showJobs) { await revealVideoJob(scroll) }
            }
        }
    }

    private func videoSection<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.l) {
                videoFeedback
                content()
            }
            .padding(FadedSpacing.edge).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var videoPageBar: some View {
        Group {
            if videoTypeSize.isAccessibilitySize {
                videoPagePicker.pickerStyle(.menu).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            else {
                HStack(spacing: FadedSpacing.xs) {
                    ForEach(VideoPage.allCases) { page in
                        let title = videoPageTitle(page)
                        Button { videoPage = page } label: {
                            Text(title.visible).font(.subheadline.weight(.semibold))
                                .foregroundStyle(videoPage == page ? (palette.isDark ? Color.black : Color.white) : palette.text)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(videoPage == page ? palette.iris : .clear,
                                            in: RoundedRectangle(cornerRadius: FadedRadius.medium))
                        }
                        .buttonStyle(.plain).accessibilityLabel(title.spoken)
                        .accessibilityAddTraits(videoPage == page ? .isSelected : [])
                    }
                }
                .padding(FadedSpacing.xs)
                .fadedGlassSurface(radius: FadedRadius.card, tint: palette.raised)
            }
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, FadedSpacing.edge).padding(.bottom, FadedSpacing.s)
        .frame(maxWidth: .infinity)
    }

    private var videoPagePicker: some View {
        Picker("Sektion i Video Studio", selection: $videoPage) {
            ForEach(VideoPage.allCases) { page in
                let title = videoPageTitle(page)
                Text(title.visible).accessibilityLabel(title.spoken).tag(page)
            }
        }
    }

    private func videoPageTitle(_ page: VideoPage) -> (visible: String, spoken: String) {
        switch page {
        case .clips where !model.selected.isEmpty:
            let count = model.selected.count
            return ("Klip (\(count))", "Klip, \(count) valgt")
        case .jobs where model.connected || model.isDemo:
            let count = model.jobs.lazy.filter { $0.status.active }.count
            return count > 0 ? ("Kø (\(count))", "Jobs, \(count) aktive") : ("Kø", "Jobkø")
        case .clips: return ("Projekter", "Projekter og klip")
        case .recipe: return ("Opret", "Opret video fra klip")
        case .jobs: return ("Kø", "Jobkø")
        }
    }

    private func openVideoRecipe() {
        // The folder belongs to Projects. Keep it for Back from Create and Queue.
        // openVideoFolder revalidates it against the current PC when we return.
        videoPage = .recipe
    }

    private func refreshQualitySupport() async {
        guard model.connected, let api = model.api as? LiveAPI else {
            videoQualityTarget = nil
            videoQualityNotice = nil
            return
        }
        struct Service: Decodable { let available: Bool }
        do {
            let service: Service = try await api.moduleJSON("video-quality", timeout: 8)
            try Task.checkCancellation()
            guard (model.api as? LiveAPI)?.queueTargetID == api.queueTargetID else { return }
            videoQualityTarget = service.available ? api.queueTargetID : nil
            videoQualityNotice = service.available ? nil : "PC’en tilbyder endnu ingen filkontrol."
        } catch {
            guard !Task.isCancelled, (model.api as? LiveAPI)?.queueTargetID == api.queueTargetID else { return }
            videoQualityTarget = nil
            if case APIError.http(404, _) = error { videoQualityNotice = "Opdatér FadedAI på PC’en for at se filkontrol." }
            else { videoQualityNotice = "Filkontrollen kunne ikke hentes. Træk ned for at prøve igen." }
        }
    }

    private func revealVideoJob(_ scroll: ScrollViewProxy) async {
        let request = showJobs
        guard request > 0, handledVideoJobRequest != request else { return }
        let jobID = searchVideoJobID
        if let jobID {
            jobFilter = 0
            hiddenJobs.remove(jobID)
            revealArchivedVideoJob(jobID)
        }
        await Task.yield()
        guard !Task.isCancelled, videoPage == .jobs, request == showJobs else { return }
        handledVideoJobRequest = request
        searchVideoJobID = nil
        let target = jobID.flatMap { id in model.jobs.contains { $0.id == id } ? "video-job:\(id)" : nil }
        scroll.scrollTo(target ?? "video-jobs-top", anchor: .top)
        if target == nil { jobsFocus = true }
    }
    private var videoStudioHeader: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            FadedBadge(model.isDemo ? "Prøvevisning" : model.connected ? "PC tilsluttet" : "PC offline",
                       tone: model.connected && !model.isDemo ? .success : .info)
            NavigationLink {
                PCVideoGenerationView(api: model.api as? LiveAPI, initialPrompt: "", showsVeoLink: false)
            } label: {
                MuseIllustratedHeader("Skab med AI", pose: .video)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "video.badge.plus").font(.title2).foregroundStyle(.white)
                            .padding(12).background(.black.opacity(0.65), in: Circle()).padding(10)
                    }
            }
            .buttonStyle(MusePress())
        }
        .foregroundStyle(palette.text)
        .padding(FadedSpacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fadedGlassSurface(radius: FadedRadius.hero, tint: palette.raised, border: palette.cyan.opacity(0.28))
    }

    private var refreshClipLibrary: some View {
        FadedSecondaryButton(model.isDemo ? "Opdatér testklip" : "Opdatér spilmapper", icon: "arrow.clockwise") {
            Task { await refreshVideoStudio() }
        }.disabled(switchDisabled || catalogLoading != nil || pageLoading != nil)
    }

    @ViewBuilder private var videoFeedback: some View {
        if let notice = model.videoStorageNotice {
            FadedCard(accent: palette.coral) { Label(notice, systemImage: "externaldrive.badge.exclamationmark") }
        }
        if model.selected.isEmpty, let message = videoStartNotice ?? model.errorTitle {
            FadedCard(accent: palette.coral) {
                Label(message, systemImage: "exclamationmark.circle").font(.headline)
                    .accessibilityFocused($errorFocus)
            }
        }
    }

    var availableVideoMood: Mood? {
        let moods = videoMoods
        let preference = model.isDemo ? selectedVideoMood : model.lastVideoMood ?? .hype
        return moods.contains(preference) ? preference : moods.first
    }
    private var videoMoods: [Mood] {
        if let moods = model.capabilities?.moods { return moods }
        return model.connected ? [] : Mood.allCases
    }
    private var moodSection: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            FadedCard {
                VStack(alignment: .leading, spacing: FadedSpacing.m) {
                    FadedSectionLabel("Stil")
                    if !model.selected.isEmpty {
                        Label("\(model.selected.count) klip valgt", systemImage: "film")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                    if !videoMoods.isEmpty { videoMoodChoices }
                    if model.capabilities?.moods.isEmpty == true { FadedDetailText("PC’en tilbyder ingen stilarter lige nu.") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            FadedCard { framingSection.frame(maxWidth: .infinity, alignment: .leading) }
            FadedCard(size: .compact) {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    if !model.isDemo { commentaryOptions }
                    Toggle("Fjern støj", isOn: Binding(get: { model.options.denoise }, set: { model.options.denoise = $0 }))
                        .tint(palette.lime).disabled(model.busy)
                        .frame(minHeight: 44)
                }
            }
            FadedCard(size: .compact) {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    if let caps = model.capabilities {
                        if model.blocked {
                            Label("PC’en er ikke klar til at lave videoer.", systemImage: "exclamationmark.circle")
                                .font(.headline)
                        }
                        if !caps.dependencies.isEmpty {
                            DisclosureGroup("Status på PC’en") {
                                ForEach(caps.dependencies, id: \.name) { dependency in FadedDetailText(dependency.message) }
                            }.frame(minHeight: 44, alignment: .leading)
                        }
                    }
                    advanced(Binding(get: { model.options }, set: { model.options = $0 }))
                        .frame(minHeight: 44, alignment: .leading)
                        .disabled(model.busy)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var videoMoodChoices: some View {
        let columns = videoTypeSize.isAccessibilitySize ? [GridItem(.flexible(), alignment: .leading)] :
            [GridItem(.adaptive(minimum: 118), alignment: .leading)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: FadedSpacing.s) {
            ForEach(Mood.allCases.filter(videoMoods.contains)) { mood in
                moodChoice(mood)
            }
        }
    }

    private func moodChoice(_ mood: Mood) -> some View {
        let art: MuseTool = switch mood {
        case .roast: .mic
        case .hype: .rock
        case .sweaty: .headphones
        case .funnyNPC: .pop
        }
        let title: String = switch mood {
        case .roast: "Drilsk"
        case .hype: "Fuld energi"
        case .sweaty: "Intens"
        case .funnyNPC: "Fjollet"
        }
        let chosen = availableVideoMood == mood
        return MusicPictureButton(title: title, art: art, symbol: "video", height: 96) {
            if model.isDemo { selectedVideoMood = mood }
            else { model.rememberVideoMood(mood) }
        }
        .overlay {
            if chosen { RoundedRectangle(cornerRadius: 16).strokeBorder(palette.iris, lineWidth: 3).allowsHitTesting(false) }
        }
        .overlay(alignment: .topTrailing) {
            if chosen {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .black)
                    .padding(8).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityValue(mood.title)
        .disabled(model.busy)
    }

    private var commentaryOptions: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            Toggle("Kommentator", isOn: Binding(
                get: { model.options.commentary != false },
                set: { model.options.commentary = $0 ? nil : false }
            ))
            .tint(palette.lime).disabled(model.busy)
            .frame(minHeight: 44)
            FadedDetailText(model.options.commentary == false ? "Video uden tale og undertekster" : "Engelsk kommentarspor med undertekster")
            commentaryPreviewLink
        }
    }

    @ViewBuilder private var commentaryPreviewLink: some View {
        if model.connected, !model.isDemo, model.selected.count == 1,
           let api = model.api as? LiveAPI, let mood = availableVideoMood,
           model.options.commentary != false, !model.blocked, let clip = model.selected.first {
            NavigationLink {
                VideoReviewScreen(api: api, batch: Batch(clip_ids: [clip], mood: mood, options: model.options)) {
                    videoPage = .jobs
                    Task { await model.refresh() }
                }
            } label: {
                Label("Gennemgå speak og se prøve", systemImage: "play.rectangle")
            }
            .buttonStyle(FadedButtonStyle(kind: .secondary))
            .disabled(!model.options.roi.valid || model.busy)
        }
    }

    private var framingSection: some View {
        let crop = Binding(get: { model.options.crop_mode }, set: { model.options.crop_mode = $0 })
        return VStack(alignment: .leading, spacing: 6) {
            Label("Billedformat · 9:16", systemImage: "aspectratio")
                .font(FadedTypography.section)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: videoTypeSize.isAccessibilitySize ? 210 : 120), spacing: 12)]) {
                framingChoice(.auto, "Hele klippet", crop)
                framingChoice(.center, "Fyld skærmen", crop)
            }
        }
        .disabled(model.busy)
    }

    private func framingChoice(_ value: Crop, _ title: String, _ selection: Binding<Crop>) -> some View {
        let active = selection.wrappedValue == value
        let image = palette.isDark ? MusePlace.video.darkArtwork : MusePlace.video.artwork
        return Button {
            selection.wrappedValue = value
        } label: {
            VStack(spacing: 8) {
                Color.clear.frame(width: 81, height: 144)
                    .overlay {
                        if let image {
                            image.resizable().scaledToFill().blur(radius: value == .auto ? 8 : 0)
                        } else { Image(systemName: "film").font(.title2) }
                    }
                    .overlay {
                        if value == .auto, let image {
                            image.resizable().scaledToFill().frame(width: 81, height: 46).clipped()
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .topTrailing) {
                        if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .black).padding(5) }
                    }
                Text(title).font(.subheadline.weight(.semibold))
            }
            .padding(10).frame(maxWidth: .infinity)
            .fadedGlassSurface(radius: 16, border: active ? palette.iris : palette.border)
        }
        .buttonStyle(MusePress()).accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityLabel(title)
        .accessibilityHint(value == .auto ? "Hele billedet med sløret baggrund." : "Beskær siderne og fyld skærmen.")
    }

    private func advanced(_ options: Binding<Options>) -> some View {
        DisclosureGroup("Avancerede indstillinger") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Område til tekstlæsning").font(.headline)
                Text("Brug tal fra 0 til 1, målt fra øverste venstre hjørne.")
                coordinate("Fra venstre", options.roi.x)
                coordinate("Fra toppen", options.roi.y)
                coordinate("Bredde", options.roi.width)
                coordinate("Højde", options.roi.height)
                if !model.options.roi.valid {
                    Text("Området skal have en bredde og højde og ligge inden for billedet.")
                }
            }.padding(.top, 12)
        }
    }

    private func coordinate(_ title: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            TextField(title, value: value, format: .number.locale(Locale(identifier: "da_DK")))
                .keyboardType(.numbersAndPunctuation).textFieldStyle(.fadedTask)
        }
    }
    func heading(_ title: String) -> some View {
        Text(title).font(FadedTypography.title).tracking(-0.5).accessibilityAddTraits(.isHeader)
    }
    func action(_ title: String, _ work: @escaping () -> Void) -> some View {
        FadedSecondaryButton(title, action: work)
    }
}

extension Home {
    private var clipSection: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                FadedSectionLabel("Dine klip")
                if !model.selected.isEmpty { clipSelectionSummary }
                if model.connected || model.isDemo {
                    videoFolderCatalog
                } else {
                    Text(model.selected.isEmpty ? "PC’en er offline. Forbind igen for at hente klip." :
                            "PC’en er offline. Du kan gemme de valgte klip til senere.")
                        .font(.subheadline).foregroundStyle(palette.secondary)
                    ForEach(model.clips.filter { model.selected.contains($0.id) }) { clip in
                        Label(clip.name, systemImage: "film").font(.subheadline)
                    }
                }
                if let folderNotice { Text(folderNotice).font(.caption).foregroundStyle(palette.secondary) }
                refreshClipLibrary
            }
        }
        .id("clips")
    }

    private var clipSelectionSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.capabilities.map { "\(model.selected.count) valgt af maks. \($0.limit)" }
                 ?? "\(model.selected.count) klip valgt")
                .font(.subheadline).foregroundStyle(palette.secondary)
            if !model.selected.isEmpty {
                let seconds = model.clips.filter { model.selected.contains($0.id) }.reduce(0) { $0 + $1.duration_seconds }
                Text("Valgt spilletid · \(durationLabel(seconds))").font(.caption.bold())
                    .foregroundStyle(palette.isDark ? palette.lime : palette.text)
                FadedSecondaryButton("Ryd klipvalg", icon: "xmark") { model.clearSelection() }.disabled(model.busy)
            }
        }
    }

    private var availableVideoFolders: [VideoFolderItem] {
        if model.isDemo {
            return [VideoFolderItem(id: "demo", title: "Testklip", subtitle: nil)]
        }
        guard let server = videoFolderScope, videoFolderServer == server else { return [] }
        if legacyClipCatalog {
            return [VideoFolderItem(id: "legacy", title: "PC’ens V1-klipliste", subtitle: "Ældre server uden spilmapper")]
        }
        return clipRoots.map { root in
            VideoFolderItem(id: root.id, title: root.label, subtitle: root.indexing || !root.ready
                            ? "PC’en indekserer klip" : "\(root.file_count) filer på PC’en")
        }
    }

    private var openVideoFolder: VideoFolderItem? {
        guard videoPage == .clips, let id = selectedGameFolder else { return nil }
        return availableVideoFolders.first { $0.id == id }
    }

    private var videoFolderCatalog: VideoFolderCatalog {
        VideoFolderCatalog(
            folders: availableVideoFolders,
            lastOpened: model.lastVideoFolder,
            loading: !model.isDemo && (catalogLoading != nil || (videoFolderServer != videoFolderScope && folderNotice == nil)),
            onOpen: showVideoFolder,
            onRowAppeared: { id in
                onScreenAppeared?(.videoFolders)
                guard onVideoFoldersAppeared?(id) == true else { return }
                Task { @MainActor in
                    guard videoPage == .clips, space == .gallery, selectedModuleTab == nil,
                          !privateStudioPresented, openVideoFolder == nil,
                          availableVideoFolders.contains(where: { $0.id == id }) else { return }
                    showVideoFolder(id)
                }
            }
        )
    }

    private func showVideoFolder(_ id: String) {
        selectedGameFolder = id
        model.rememberVideoFolder(id)
    }

    private func videoFolderScreen(_ folder: VideoFolderItem) -> VideoFolderScreen {
        let server = videoFolderScope
        let clips = model.isDemo ? model.clips : (folderPages[folder.id] ?? [])
        let list = !clips.isEmpty || model.isDemo ? VideoClipList(
            model: model, clips: clips, clipGame: $clipGame, shortClips: $shortClips,
            recentJobsFirst: $recentJobsFirst, clipDateRange: $clipDateRange,
            compactClipCards: compactClipCards, showClipDurations: showClipDurations,
            onDone: openVideoRecipe
        ) : nil
        return VideoFolderScreen(
            folderID: folder.id, server: server, list: list,
            loading: pageLoading != nil, didLoad: folderPages[folder.id] != nil,
            notice: folderPageNotices[folder.id],
            onLoad: { force in
                guard let server else { return }
                await loadFolderPage(folder.id, for: server, force: force)
            },
            onClipsAppeared: { if !clips.isEmpty { onScreenAppeared?(.videoFolderClips) } }
        )
    }

    var videoFolderScope: String? {
        guard !privateStudioPresented else { return nil }
        guard phase == .active, space == .gallery, videoPage == .clips, selectedModuleTab == nil, model.connected else { return nil }
        return model.isDemo ? "demo" : (model.api as? LiveAPI)?.queueTargetID
    }

    func refreshVideoStudio() async {
        if !model.isDemo { reloadSavedVideos() }
        guard catalogLoading == nil, pageLoading == nil else { return }
        videoStartNotice = nil
        await model.refresh()
        guard let server = videoFolderScope else { return }
        await loadGameFolders(for: server)
        if let id = selectedGameFolder { await loadFolderPage(id, for: server, force: true) }
    }

    func loadGameFolders(for server: String) async {
        guard videoFolderScope == server else { return }
        if videoFolderServer != server {
            clipRoots = []
            folderPages = [:]
            folderPageNotices = [:]
            folderNotice = nil
            selectedGameFolder = nil
            legacyClipCatalog = false
        }
        if model.isDemo { videoFolderServer = server; return }
        guard let api = model.api as? LiveAPI else { return }
        let ticket = UUID()
        catalogLoading = ticket
        defer { if catalogLoading == ticket { catalogLoading = nil } }
        do {
            let roots = try await api.v2ClipRoots().roots
            guard !Task.isCancelled, videoFolderScope == server, catalogLoading == ticket else { return }
            videoFolderServer = server
            legacyClipCatalog = false
            var seen = Set<String>()
            clipRoots = roots.filter { root in
                (root.label.localizedCaseInsensitiveContains("fortnite") || root.label.localizedCaseInsensitiveContains("finals")) &&
                    seen.insert(root.id).inserted
            }
            if let id = selectedGameFolder, !clipRoots.contains(where: { $0.id == id }) { selectedGameFolder = nil }
            folderNotice = clipRoots.isEmpty ? "Ingen Fortnite- eller The Finals-mapper er sat op på PC’en." : nil
        } catch V2Failure.http(let status, _, _) where [404, 405, 501].contains(status) {
            AppDiagnostics.record(V2Failure.http(status: status, code: nil, message: nil))
            guard !Task.isCancelled, videoFolderScope == server, catalogLoading == ticket else { return }
            videoFolderServer = server
            clipRoots = []
            legacyClipCatalog = true
            if selectedGameFolder != "legacy" { selectedGameFolder = nil }
            folderNotice = nil
        } catch {
            AppDiagnostics.record(error)
            guard !Task.isCancelled, videoFolderScope == server, catalogLoading == ticket else { return }
            folderNotice = "Spilmapperne kunne ikke hentes. Tryk på Opdatér spilmapper for at prøve igen."
        }
    }

    func loadFolderPage(_ id: String, for server: String, force: Bool = false) async {
        guard videoFolderScope == server, videoFolderServer == server, selectedGameFolder == id, !model.isDemo,
              let api = model.api as? LiveAPI,
              force || folderPages[id]?.isEmpty != false || folderPageNotices[id] != nil else { return }
        let ticket = UUID()
        pageLoading = ticket
        defer { if pageLoading == ticket { pageLoading = nil } }
        do {
            let clips: [Clip]
            let limit: Int
            let notice: String?
            if legacyClipCatalog && id == "legacy" {
                clips = try await api.clips().clips
                limit = 200
                notice = nil
            } else {
                guard clipRoots.contains(where: { $0.id == id }) else { return }
                let page = try await api.v2ClipPage(rootID: id, limit: 100)
                guard page.root_id == id else { throw V2Failure.invalidResponse }
                clips = page.clips
                limit = 100
                notice = page.ready && !page.indexing ? nil : "PC’en indekserer stadig klip. Opdatér mappen om lidt."
            }
            guard !Task.isCancelled, videoFolderScope == server, selectedGameFolder == id, pageLoading == ticket else { return }
            var seen = Set<String>()
            // Filter eagerly so index traversal cannot mark clips as seen before copying them.
            let pageClips = Array(clips.filter { validWireID($0.id) && seen.insert($0.id).inserted }.prefix(limit))
            // Register selectable clips before publishing the page that renders them.
            model.includeFolderClips(pageClips, folderID: id)
            folderPageNotices[id] = notice
            folderPages[id] = pageClips
        } catch {
            guard !Task.isCancelled, videoFolderScope == server, selectedGameFolder == id, pageLoading == ticket else { return }
            AppDiagnostics.record(error)
            folderPageNotices[id] = "Klip i denne mappe kunne ikke hentes. Tjek PC-forbindelsen, og opdatér mappen."
        }
    }
}
