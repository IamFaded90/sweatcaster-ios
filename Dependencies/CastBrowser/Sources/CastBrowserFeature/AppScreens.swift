import SwiftUI
import GoogleCast
import WebKit

// Presentation only: media discovery, authentication and HLS proxying stay in CastAppModel.
struct HomeScreen: View {
    @ObservedObject var model: CastAppModel
    var openFilmAdvisor: (() -> Void)? = nil
    @State private var showAddFavorite = false
    @State private var showVidora = false
    @State private var filmQuery = ""
    @FocusState private var filmSearchFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("castbrowser.filmSearchSite") private var searchSite = "https://cinejoy.pk/"
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 250 : 146), spacing: Style.space)]
    }

    var body: some View {
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: Style.space) {
                    if model.hasActiveMedia {
                        playingCard
                    } else if let last = resumeItem {
                        resumeCard(last.item, position: last.position)
                    }
                    filmSearch
                    if let openFilmAdvisor {
                        Button(action: openFilmAdvisor) {
                            HStack(spacing: 14) {
                                Image(systemName: "sparkles").font(.title2).foregroundStyle(Style.accent)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Find noget med Film-AI").font(.headline)
                                    Text("Få filmforslag ud fra din stemning").font(Style.meta).foregroundStyle(Style.muted)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").foregroundStyle(Style.muted)
                            }.padding(16).filmSurface(radius: Style.radius)
                        }.buttonStyle(.plain)
                    }
                    Button { showVidora = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Style.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Åbn filmlink").font(.headline)
                                Text("Afspil direkte i Film").font(Style.meta).foregroundStyle(Style.muted)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                        }.padding(16).filmSurface(radius: Style.radius)
                    }.buttonStyle(.plain)
                    ConnectionCard(model: model)

                    HStack {
                        Text("Favoritsider").font(Style.title)
                        Spacer()
                        Button { showAddFavorite = true } label: {
                            Image(systemName: "plus").frame(width: 44, height: 44)
                        }.accessibilityLabel("Tilføj favoritside")
                    }
                    if model.bookmarks.isEmpty {
                        EmptyCard(icon: "star", title: "Dine favoritter starter her",
                                  message: "Tryk på plus for at gemme en hjemmeside.")
                    } else {
                        LazyVGrid(columns: columns, spacing: Style.space) {
                            ForEach(model.bookmarks) { link in
                                FavoriteTile(link: link, open: { model.open(link) },
                                             remove: { model.removeBookmark(link) })
                            }
                        }
                    }

                    Button { model.selectedTab = .browser } label: {
                        Label("Åbn browser", systemImage: "safari")
                            .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                    }.buttonStyle(.borderedProminent).controlSize(.large)

                    let remaining = model.recentCasts.filter { $0.id != resumeItem?.item.id }
                    if !remaining.isEmpty {
                        Text("Seneste castede").font(Style.title).padding(.top, Style.small)
                        ForEach(remaining) { item in
                            RecentCastRow(item: item) { model.castRecent(item) }
                        }
                    }
                }
                .padding(Style.space)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .sheet(isPresented: $showAddFavorite) { AddFavoriteSheet(model: model).filmPresentation() }
            .sheet(isPresented: $showVidora) {
                VidoraOpenSheet { model.open(BrowserLink(title: "Afspiller", url: $0.absoluteString)) }
                    .filmPresentation()
            }
        }
    }

    private var resumeItem: (item: RecentCast, position: Double)? {
        guard !model.hasActiveMedia, !model.canRetryCast, model.castFeedback == nil else { return nil }
        return model.lastResumableCast
    }

    private var playingCard: some View {
        Button { model.selectedTab = .remote } label: {
            HStack(spacing: Style.space) {
                MediaArtwork(poster: model.currentPoster)
                    .frame(width: 64, height: 86).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: Style.small) {
                    Text(model.nowPlayingTitle).font(Style.body.weight(.semibold)).lineLimit(2)
                    Label(model.isPlaying ? "Afspiller nu" : "Åbn fjernbetjening",
                          systemImage: model.isPlaying ? "waveform" : "slider.horizontal.3")
                        .font(Style.meta).foregroundStyle(Style.accent)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Style.muted)
            }
            .padding(Style.space)
            .filmSurface(radius: Style.radius)
        }.buttonStyle(.plain)
    }

    private func resumeCard(_ item: RecentCast, position: Double) -> some View {
        HStack(spacing: Style.space) {
            if !typeSize.isAccessibilitySize {
                MediaArtwork(poster: item.video.poster)
                    .frame(width: 84, height: 126).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Style.small) {
                Label("Fortsæt på TV · " + position.clockString, systemImage: "play.tv.fill")
                    .font(Style.meta).foregroundStyle(Style.accent)
                Text(item.video.title).font(Style.title).lineLimit(2)
                if item.video.duration.isFinite, item.video.duration > position {
                    ProgressView(value: position, total: item.video.duration).tint(Style.accent)
                        .accessibilityLabel("Sidste gemte position")
                }
                if model.hasSession {
                    Button("Fortsæt", systemImage: "play.fill") {
                        model.castRecent(item)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    Button("Vælg TV", systemImage: "tv") {
                        let context = GCKCastContext.sharedInstance()
                        context.discoveryManager.startDiscovery()
                        context.presentCastDialog()
                    }.buttonStyle(.bordered).controlSize(.large)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(Style.space).filmSurface(radius: Style.radius)
    }

    private var filmSearch: some View {
        VStack(alignment: .leading, spacing: Style.small) {
            HStack(spacing: Style.small) {
                Text("Din næste filmaften")
                    .font(Style.title)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "play.rectangle.on.rectangle").font(.title2).accessibilityHidden(true)
                }
            }
            .foregroundStyle(Style.heroInk)
            HStack(spacing: Style.small) {
                Image(systemName: "magnifyingglass").foregroundStyle(Style.muted).accessibilityHidden(true)
                TextField("Find en film eller serie", text: $filmQuery)
                    .textFieldStyle(.plain)
                    .focused($filmSearchFocused)
                    .submitLabel(.search).onSubmit(searchFilm)
                Button("Søg", systemImage: "arrow.right", action: searchFilm)
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    .disabled(filmQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.leading, 12).frame(minHeight: 50)
            .filmSurface(radius: 14)
            if let site = selectedSearchSite {
                Menu {
                    ForEach(model.filmLaunch.availableSites) { link in
                        Button { searchSite = link.url } label: {
                            Label(link.title, systemImage: link.url == site.url ? "checkmark" : "globe")
                        }
                    }
                } label: {
                    HStack {
                        Label("Søg hos " + site.title, systemImage: "globe")
                        Image(systemName: "chevron.down").font(.caption)
                    }.font(.subheadline.weight(.semibold))
                        .foregroundStyle(Style.heroInk)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            } else {
                Button("Tilføj en søgeside", systemImage: "plus.circle") { showAddFavorite = true }
                    .foregroundStyle(Style.heroInk).frame(minHeight: 44)
            }
        }
        .padding(Style.space)
        .background(LinearGradient(colors: [Style.heroStart, Style.heroEnd], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: Style.radius))
    }

    private func searchFilm() {
        let text = filmQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        filmSearchFocused = false
        if let reference = VidoraReference(input: text) {
            model.open(BrowserLink(title: "Afspiller", url: reference.playerURL.absoluteString))
        } else if selectedSearchSite == nil {
            showAddFavorite = true
        } else {
            model.filmLaunch.begin(.init(title: text))
        }
    }

    private var selectedSearchSite: BrowserLink? {
        let sites = model.filmLaunch.availableSites
        let selected = FilmSiteSearch.preferredSite(in: sites.map(\.url), saved: searchSite)
        return sites.first { $0.url == selected }
    }
}

struct FavoriteTile: View {
    let link: BrowserLink
    let open: () -> Void
    let remove: () -> Void
    @ObservedObject private var previews = FavoritePreviewStore.shared

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if let preview = previews.images[link.url] {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            Rectangle().fill(Style.canvas)
                            Image(systemName: "globe")
                                .font(.system(size: 30))
                                .foregroundStyle(Style.accent)
                        }
                    }
                }
                .frame(height: 112)
                .frame(maxWidth: .infinity)
                .clipped()
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Style.small) {
                    Text(link.title).font(Style.body.weight(.semibold)).lineLimit(1)
                    Text(URL(string: link.url)?.host ?? "Hjemmeside")
                        .font(Style.meta).foregroundStyle(Style.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Style.space)
            }
            .filmSurface(radius: Style.radius)
            .clipShape(RoundedRectangle(cornerRadius: Style.radius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Åbn " + link.title)
        .onAppear { previews.request(link.url) }
        .contextMenu {
            Button(action: open) { Label("Åbn", systemImage: "safari") }
            Button(role: .destructive, action: remove) { Label("Fjern favorit", systemImage: "star.slash") }
        }
    }
}

struct RecentCastRow: View {
    let item: RecentCast
    let castAgain: () -> Void

    var body: some View {
        Button(action: castAgain) {
            HStack(spacing: Style.space) {
                MediaArtwork(poster: item.video.poster)
                    .frame(width: 64, height: 80).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: Style.small) {
                    Text(item.video.title).font(Style.body.weight(.semibold)).lineLimit(2)
                    Text(item.castAt.formatted(date: .abbreviated, time: .shortened))
                        .font(Style.meta).foregroundStyle(Style.muted)
                    Label("Cast igen", systemImage: "tv").font(Style.meta).foregroundStyle(Style.accent)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill").foregroundStyle(Style.accent)
            }
            .padding(Style.space)
            .filmSurface(radius: Style.radius)
        }.buttonStyle(.plain).accessibilityLabel("Cast " + item.video.title + " igen")
    }
}

struct ConnectionCard: View {
    @ObservedObject var model: CastAppModel

    var body: some View {
        Button {
            let context = GCKCastContext.sharedInstance()
            context.discoveryManager.startDiscovery()
            context.presentCastDialog()
        } label: {
            HStack(spacing: Style.space) {
                Image(systemName: model.hasActiveMedia ? "play.tv.fill" : (model.hasSession ? "tv.fill" : "tv"))
                    .font(.system(size: 24))
                    .frame(width: 48, height: 48)
                    .foregroundStyle(model.hasSession ? Style.accent : Style.muted)
                    .background(Style.accent.opacity(model.hasSession ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: Style.small) {
                    Text(model.connectionTitle).font(Style.body.weight(.semibold))
                    Text(model.deviceName ?? "Tryk for at vælge din Chromecast")
                        .font(Style.meta).foregroundStyle(Style.muted).lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Style.muted)
            }
            .padding(Style.space)
            .filmSurface(radius: Style.radius)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.connectionTitle + ". " + (model.deviceName ?? "Vælg enhed"))
    }
}

struct VideosScreen: View {
    @ObservedObject var model: CastAppModel

    var body: some View {
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: Style.space) {
                    Text("Klar til dit TV").font(Style.title)
                    Text("Kun videoer med registreret lyd. Dubletter er samlet.")
                        .font(Style.body).foregroundStyle(Style.muted)
                    if model.displayVideos.isEmpty {
                        EmptyCard(icon: "play.rectangle", title: "Start videoen i browseren",
                                  message: "Når video og lyd er fundet, vises filmen her.")
                        Button { model.selectedTab = .browser } label: {
                            Label("Åbn browser", systemImage: "safari")
                                .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        ForEach(model.displayVideos) { video in VideoCard(video: video, model: model) }
                    }
                }.padding(Style.space)
            }
        }
    }
}

struct VideoCard: View {
    let video: VideoCandidate
    @ObservedObject var model: CastAppModel

    private var active: Bool { model.hasActiveMedia && model.nowPlayingTitle == video.title }

    var body: some View {
        VStack(spacing: 0) {
            MediaArtwork(poster: video.poster)
                .frame(height: 176).clipped()
                .overlay(alignment: .topLeading) {
                    if active {
                        Label("På dit TV", systemImage: "play.tv.fill")
                            .font(Style.meta.weight(.semibold)).padding(Style.small)
                            .background(.regularMaterial, in: Capsule()).padding(Style.space)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if video.duration > 0 {
                        Text(video.duration.clockString).font(Style.meta.monospacedDigit())
                            .padding(Style.small).background(.black.opacity(0.75), in: Capsule())
                            .foregroundStyle(.white).padding(Style.space)
                    }
                }
            VStack(alignment: .leading, spacing: Style.space) {
                Text(video.title).font(Style.title).lineLimit(2)
                HStack(spacing: Style.small) {
                    Label("Med lyd", systemImage: "speaker.wave.2")
                    Spacer()
                    Text(URL(string: video.pageURL)?.host ?? video.pageTitle).lineLimit(1)
                }.font(Style.meta).foregroundStyle(Style.muted)
                Button {
                    if active { model.selectedTab = .remote } else { model.cast(video) }
                } label: {
                    Label(active ? "Åbn fjernbetjening" : "Cast til TV",
                          systemImage: active ? "slider.horizontal.3" : "tv")
                        .font(Style.body.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!video.isDirect)
            }.padding(Style.space)
        }
        .filmSurface(radius: Style.radius)
        .clipShape(RoundedRectangle(cornerRadius: Style.radius))
        .overlay(RoundedRectangle(cornerRadius: Style.radius).strokeBorder(Style.accent.opacity(active ? 1 : 0.10), lineWidth: active ? 2 : 1))
    }
}

struct RemoteScreen: View {
    @ObservedObject var model: CastAppModel
    @State private var filmPrompt: CastFilmCompanionPrompt?

    var body: some View {
        Group {
            ScrollView {
                VStack(spacing: Style.space) {
                    ConnectionCard(model: model)
                    if model.castFeedback != nil || model.canRetryCast {
                        VStack(alignment: .leading, spacing: Style.small) {
                            HStack(spacing: Style.space) {
                                if model.castFeedback != nil { ProgressView() }
                                Text(model.playbackMessage).font(Style.body)
                            }
                            if model.canRetryCast {
                                Button(model.retryPlaybackTitle, systemImage: "play.circle") { model.retryCast() }
                                    .buttonStyle(.borderedProminent).controlSize(.large)
                                if let video = model.retryTarget?.video, let url = URL(string: video.pageURL),
                                   CastMediaRoute.referringPage(url) != nil {
                                    Button("Åbn filmsiden igen", systemImage: "safari") {
                                        model.open(.init(title: video.title, url: video.pageURL))
                                    }.buttonStyle(.bordered).frame(minHeight: 44)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Style.space)
                        .filmSurface(radius: Style.radius)
                    }
                    RemoteArtworkCard(model: model)
                    if !model.hasActiveMedia, !model.canRetryCast, model.castFeedback == nil,
                       let last = model.lastResumableCast {
                        VStack(alignment: .leading, spacing: Style.small) {
                            Text(last.item.video.title).font(Style.body.weight(.semibold))
                            Button("Fortsæt fra " + last.position.clockString, systemImage: "play.circle") {
                                model.castRecent(last.item)
                            }.buttonStyle(.borderedProminent).controlSize(.large)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Style.space)
                        .filmSurface(radius: Style.radius)
                    }
                    RemoteTransport(model: model)
                    filmCompanionActions
                    RemoteVolume(model: model)
                    Text(model.screenOffMessage)
                        .font(Style.meta).foregroundStyle(Style.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if model.pcSwitchTarget != nil {
                        Button { Task { await model.switchPlaybackToPC() } } label: {
                            Label(model.pcSwitchID == nil ? "Skift til PC ved samme tidspunkt" : "Tjekker filmen på PC…", systemImage: "desktopcomputer")
                        }.buttonStyle(.bordered).controlSize(.large).disabled(model.pcSwitchID != nil)
                        if model.pcSwitchFailedForCurrentFilm {
                            Text("PC’en kunne ikke klargøre filmen. Du kan fortsætte via iPhone og prøve igen.")
                                .font(Style.meta).foregroundStyle(Style.muted)
                        }
                    }
                    if model.hasSubtitleTracks {
                        Button { model.toggleSubtitles() } label: {
                            Label("Slå undertekster til / fra", systemImage: "captions.bubble")
                                .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                        }.buttonStyle(.bordered).controlSize(.large)
                    }
                    if model.hasSession {
                        HStack(spacing: Style.space) {
                            Button { model.stopPlayback() } label: { Label("Stop", systemImage: "stop.fill") }
                                .buttonStyle(.bordered).controlSize(.large)
                            Spacer()
                            Button("Afbryd TV", role: .destructive) { model.endSession() }
                                .font(Style.body)
                        }
                    } else {
                        Text("Din iPhone og Chromecast skal være på samme Wi-Fi.")
                            .font(Style.meta).foregroundStyle(Style.muted).multilineTextAlignment(.center)
                    }
                }.padding(Style.space)
            }
            .sheet(item: $filmPrompt) { prompt in
                if let help = model.phoneFilmPrompt, prompt == .cast || prompt == .actor ||
                    (prompt == .scene && model.filmAnalysis == nil) {
                    help(prompt).filmPresentation()
                } else {
                    FilmCompanionView(model: model, initialPrompt: prompt).filmPresentation()
                }
            }
        }
    }

    private var filmCompanionActions: some View {
        VStack(alignment: .leading, spacing: Style.small) {
            if model.hasActiveMedia {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Style.small) { filmQuickPrompts }
                    VStack(alignment: .leading, spacing: Style.small) { filmQuickPrompts }
                }
            }
            Button { filmPrompt = .question } label: {
                Label(CastFilmCompanionPrompt.question.title, systemImage: CastFilmCompanionPrompt.question.icon)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
            }.buttonStyle(.bordered).controlSize(.regular)
        }
    }

    @ViewBuilder private var filmQuickPrompts: some View {
        let prompts: [CastFilmCompanionPrompt] = model.phoneFilmPrompt == nil ? [.scene] : [.cast, .actor, .scene]
        ForEach(prompts) { prompt in
            Button { filmPrompt = prompt } label: {
                Label(prompt.title, systemImage: prompt.icon)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityHint(prompt == .actor ? "Vælg en person fra rollelisten, eller skriv et navn." : "")
        }
    }
}

struct RemoteArtworkCard: View {
    @ObservedObject var model: CastAppModel
    var body: some View {
        VStack(spacing: Style.space) {
            MediaArtwork(poster: model.currentPoster)
                .frame(height: 192).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 16))
            Text(model.nowPlayingTitle).font(Style.title).multilineTextAlignment(.center).lineLimit(3)
            if let route = model.playbackRouteTitle {
                Label(route, systemImage: "arrow.triangle.branch")
                    .font(Style.meta.weight(.semibold)).foregroundStyle(Style.accent)
            }
            Text(model.playbackMessage).font(Style.meta).foregroundStyle(Style.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(Style.space)
        .filmSurface(radius: Style.radius)
    }
}

struct RemoteTransport: View {
    @ObservedObject var model: CastAppModel
    @State private var scrubbing = false
    @State private var draftPosition: Double = 0

    var body: some View {
        VStack(spacing: Style.space) {
            VStack(spacing: Style.small) {
                Slider(value: Binding(
                    get: { scrubbing ? draftPosition : min(model.playbackPosition, max(model.playbackDuration, 1)) },
                    set: {
                        draftPosition = $0
                        if !scrubbing { model.seek(to: $0) }
                    }
                ), in: 0...max(model.playbackDuration, 1), onEditingChanged: { editing in
                    if editing { draftPosition = model.playbackPosition; scrubbing = true }
                    else { scrubbing = false; model.seek(to: draftPosition) }
                })
                .disabled(!model.canControlConfirmedPlayback || model.playbackDuration <= 0)
                .accessibilityLabel("Afspilningsposition")
                HStack {
                    Text((scrubbing ? draftPosition : model.playbackPosition).clockString)
                    Spacer()
                    Text(model.playbackDuration.clockString)
                }.font(Style.meta.monospacedDigit()).foregroundStyle(Style.muted)
            }
            HStack(spacing: Style.space) {
                Button { model.seek(to: max(0, model.playbackPosition - 10)) } label: {
                    Image(systemName: "gobackward.10").font(.system(size: 28)).frame(width: 56, height: 56)
                }.accessibilityLabel("10 sekunder tilbage")
                Spacer(minLength: 0)
                Button { model.togglePlayback() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 28)).frame(width: 80, height: 80)
                        .background(Style.accent, in: Circle()).foregroundStyle(Style.actionInk)
                }.accessibilityLabel(model.isPlaying ? "Pause" : "Afspil")
                Spacer(minLength: 0)
                Button {
                    let next = model.playbackPosition + 10
                    model.seek(to: model.playbackDuration > 0 ? min(next, model.playbackDuration) : next)
                } label: {
                    Image(systemName: "goforward.10").font(.system(size: 28)).frame(width: 56, height: 56)
                }.accessibilityLabel("10 sekunder frem")
            }.buttonStyle(.plain).disabled(!model.canControlConfirmedPlayback).foregroundStyle(Color.primary)
        }
        .padding(Style.space)
        .filmSurface(radius: Style.radius)
    }
}

struct RemoteVolume: View {
    @ObservedObject var model: CastAppModel
    var body: some View {
        VStack(alignment: .leading, spacing: Style.small) {
            HStack {
                Text("TV-lyd").font(Style.body.weight(.semibold))
                Spacer()
                Text(model.receiverMuted ? "Lydløs" : "\(Int(model.receiverVolume * 100)) %")
                    .font(Style.meta.monospacedDigit()).foregroundStyle(Style.muted)
            }
            HStack(spacing: Style.small) {
                Button { model.toggleMute() } label: {
                    Image(systemName: model.receiverMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(model.receiverMuted ? "Slå TV-lyd til" : "Slå TV-lyd fra")
                Slider(value: Binding(get: { model.receiverVolume }, set: { model.setVolume($0) }), in: 0...1)
                    .accessibilityLabel("TV-lydstyrke")
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(Style.muted).accessibilityHidden(true)
            }.disabled(!model.hasSession)
        }
        .padding(Style.space)
        .filmSurface(radius: Style.radius)
    }
}

struct MediaArtwork: View {
    let poster: String?
    var body: some View {
        ZStack {
            Rectangle().fill(Style.accent.opacity(0.10))
            Image(systemName: "play.rectangle")
                .font(.system(size: 40, weight: .light)).foregroundStyle(Style.accent)
            if let poster, let url = URL(string: poster) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
        }
    }
}

struct EmptyCard: View {
    let icon: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: Style.space) {
            Image(systemName: icon).font(.system(size: 32)).foregroundStyle(Style.accent)
            Text(title).font(Style.title)
            Text(message).font(Style.body).foregroundStyle(Style.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(Style.space)
        .filmSurface(radius: Style.radius)
    }
}

struct LinkListSheet: View {
    let title: String
    let links: [BrowserLink]
    let onOpen: (BrowserLink) -> Void
    let onDelete: (BrowserLink) -> Void
    var allowsDelete = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if links.isEmpty { Text("Her er endnu ingen gemte sider.").foregroundStyle(Style.muted) }
                ForEach(links) { link in
                    Button { onOpen(link); dismiss() } label: {
                        VStack(alignment: .leading, spacing: Style.small) {
                            Text(link.title).font(Style.body.weight(.semibold))
                            Text(URL(string: link.url)?.host ?? link.url)
                                .font(Style.meta).foregroundStyle(Style.muted).lineLimit(1)
                        }.padding(.vertical, Style.small)
                    }
                    .listRowBackground(Rectangle().fill(Style.card))
                    .swipeActions {
                        if allowsDelete {
                            Button(role: .destructive) { onDelete(link) } label: { Label("Fjern", systemImage: "trash") }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Færdig") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}

struct AddFavoriteSheet: View {
    @ObservedObject var model: CastAppModel
    @State private var title = ""
    @State private var address = ""
    @State private var invalidAddress = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Favoritside") {
                    TextField("Navn", text: $title)
                    TextField("Webadresse", text: $address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                }.listRowBackground(Rectangle().fill(Style.card))
                if invalidAddress { Text("Indtast en gyldig webadresse, fx example.com.").foregroundStyle(Style.accent) }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Ny favorit").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Gem") {
                        if model.saveFavorite(title: title, address: address) { dismiss() }
                        else { invalidAddress = true }
                    }.disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }.presentationDetents([.medium, .large])
    }
}
