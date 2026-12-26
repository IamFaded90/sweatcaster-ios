import SwiftUI

@MainActor struct MusicMixView: View {
    @ObservedObject private var session = MusicRadioSession.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var library = MusicLibrary.shared
    @ObservedObject private var pack = AgentVoiceDownload.shared
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var showVoices = false
    @State private var showLicense = false
    @State private var deletingDraft = false
    @State private var playbackNotice: String?
    @AppStorage("fadedai.music.host.enabled.v1") private var host = false
    @AppStorage("fadedai.music.host.voice.v1") private var voice = ""
    private var missingRequest: Bool { session.draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var missingRevision: Bool { session.draft.revision.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let image = MuseTool.radio.artwork {
                        MuseThumbnail(image: image, height: 164, radius: 18).accessibilityHidden(true)
                    }
                    requestCard
                    if session.busy {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 12) {
                                ProgressView(session.status)
                                Button("Stop og behold mit mix", systemImage: "stop.circle") { session.cancel() }
                            }
                        }
                    } else if !session.status.isEmpty { Text(session.status).font(.footnote).foregroundStyle(palette.secondary) }
                    if let notice = session.notice { Text(notice).font(.footnote).foregroundStyle(palette.secondary) }
                    if !session.draft.tracks.isEmpty { mixCard; revisionCard; trackList }
                    if session.draft.plan != nil || !session.draft.prompt.isEmpty {
                        Button("Slet mixforslaget", systemImage: "trash", role: .destructive) { deletingDraft = true }
                            .frame(minHeight: 44)
                    }
                    hostCard
                    if let playbackNotice { Text(playbackNotice).font(.footnote).foregroundStyle(palette.secondary) }
                    Button("Musikradio bygger på Mixtape · MIT", systemImage: "info.circle") { showLicense = true }
                        .font(.footnote).foregroundStyle(palette.secondary)
                }.padding(FadedSpacing.edge)
            }.foregroundStyle(palette.text).background { MusicBackdrop() }
                .navigationTitle("Dit mix").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
                .sheet(isPresented: $showVoices) { NavigationStack { SettingsDownloadedVoices() } }
                .confirmationDialog("Slet mixforslaget?", isPresented: $deletingDraft, titleVisibility: .visible) {
                    Button("Slet mixforslaget", role: .destructive) { session.deleteDraft() }
                } message: { Text("Sletter ønsket og sangforslaget her. Gemte playlister, hentede sange og den aktuelle afspilningskø bevares.") }
                .sheet(isPresented: $showLicense) {
                    NavigationStack {
                        ScrollView { Text(license).font(.footnote).textSelection(.enabled).padding() }
                            .musePageSurface()
                            .navigationTitle("Mixtape").toolbar { Button("Luk") { showLicense = false } }
                    }
                }
                .onAppear {
                    if DownloadedAgentVoice.selected(voice) == nil { voice = DownloadedAgentVoice.playable.first?.id ?? "" }
                }
                .onChange(of: session.draft.offline) { _, value in
                    if value { session.draft.tracks.removeAll { library.localURL($0) == nil } }
                }
        }.tint(MusicEdition.accent(palette))
    }
    private var requestCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Hvad vil du høre?").font(.headline)
                TextField("Genre, kunstner eller stemning", text: $session.draft.prompt, axis: .vertical)
                    .textFieldStyle(.fadedTask).lineLimit(1...5).accessibilityLabel("Dit ønske til mixet")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                    genreChoice("Pop", .pop)
                    genreChoice("Rock", .rock)
                    genreChoice("Lo-fi", .lofi)
                }
                Toggle("Kun hentet musik", isOn: $session.draft.offline)
                Label(session.draft.offline ? "Kun på iPhone" : "Søgning bruger internet", systemImage: session.draft.offline ? "iphone" : "globe")
                    .font(.caption).foregroundStyle(palette.secondary)
                if session.model == nil { FadedDetailText("Uden en telefonmodel søger vi direkte med dine ord.") }
                if let seed = session.draft.seed {
                    HStack {
                        MusicLinkedCover(url: seed.artwork, side: 46).accessibilityHidden(true)
                        Text(seed.title).lineLimit(2)
                        Spacer()
                        Button("Fjern referencesang", systemImage: "xmark.circle") { session.draft.seed = nil }
                            .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }
                }
                DisclosureGroup("Favoritter og model") {
                    VStack(alignment: .leading, spacing: 10) {
                        seedMenu
                        Text("Favoritter · \(Int(session.draft.familiar * 100)) %").font(.subheadline)
                        Slider(value: $session.draft.familiar, in: 0...1, step: 0.1).accessibilityLabel("Andel favoritter")
                        HStack { Text("Opdag nyt"); Spacer(); Text("Mere velkendt") }.font(.caption).foregroundStyle(palette.secondary)
                        Picker("AI på iPhone", selection: $session.draft.modelID) {
                            Text("Auto · lokal AI").tag("auto")
                            ForEach(session.readyModels) { Text($0.name).tag($0.id) }
                            if session.draft.modelID != "auto", !session.readyModels.contains(where: { $0.id == session.draft.modelID }) {
                                Text("Valgt model er ikke klar").tag(session.draft.modelID)
                            }
                        }
                        if let model = session.model { Label(model.name, systemImage: "iphone").font(.caption).foregroundStyle(palette.secondary) }
                    }
                }
                FadedPrimaryButton(session.draft.tracks.isEmpty ? "Lav mit mix" : "Lav et nyt forslag", icon: "music.note.list") {
                    session.prepare(revising: false)
                }.disabled(missingRequest)
            }.disabled(session.busy)
        }
    }
    private func genreChoice(_ title: String, _ art: MuseTool) -> some View {
        MusicPictureButton(title: title, art: art, symbol: "music.note", height: 96) {
            let existing = session.draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !existing.split(separator: ",").contains(where: {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines).localizedCaseInsensitiveCompare(title) == .orderedSame
            }) else { return }
            session.draft.prompt = existing.isEmpty ? title : existing + ", " + title
        }.accessibilityHint("Tilføj genren til dit ønske")
    }
    private var seedMenu: some View {
        Menu {
            Button("Ingen referencesang") { session.draft.seed = nil }
            if let current = player.current { Button("Som sangen, der spiller") { session.draft.seed = current } }
            ForEach(seeds) { track in Button(track.title) { session.draft.seed = track } }
        } label: {
            Label(session.draft.seed.map { "Med udgangspunkt i: \($0.title)" } ?? "Vælg en sang som udgangspunkt", systemImage: "dot.radiowaves.left.and.right")
                .multilineTextAlignment(.leading).frame(minHeight: 44)
        }
    }
    private var seeds: [MusicTrack] {
        var seen = Set<String>()
        return Array((library.saved.favorites + library.saved.downloads + library.recent).filter { seen.insert($0.id).inserted }.prefix(30))
    }
    private var mixCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Dit forslag · \(session.draft.tracks.count) sange").font(.headline)
                if let plan = session.draft.plan { Text(plan.query).font(.subheadline).foregroundStyle(palette.secondary) }
                FadedPrimaryButton("Start mit mix", icon: "play.fill") { start(upcoming: false) }
                if player.current != nil {
                    Button("Brug som de næste sange", systemImage: "text.line.first.and.arrowtriangle.forward") { start(upcoming: true) }.frame(minHeight: 44)
                    Text("Sangen, der spiller nu, fortsætter. Kun resten af køen udskiftes.").font(.caption).foregroundStyle(palette.secondary)
                }
                Button("Gem som playliste", systemImage: "text.badge.plus") { session.savePlaylist() }.frame(minHeight: 44)
            }.disabled(session.busy)
        }
    }
    private var revisionCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Justér retningen").font(.headline)
                TextField("Fx mere house, mindre vokal", text: $session.draft.revision, axis: .vertical)
                    .textFieldStyle(.fadedTask).lineLimit(2...4).accessibilityLabel("Ændring til dit mix")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(["Mere energi", "Mindre vokal", "Start roligere"], id: \.self) { change in
                            Button(change) { session.draft.revision = change }.buttonStyle(.bordered).frame(minHeight: 44)
                        }
                    }
                }
                if missingRequest { FadedDetailText("Udfyld musikønsket øverst, før du ændrer mixet.") }
                else if missingRevision { FadedDetailText("Skriv en ændring, eller vælg et af forslagene ovenfor.") }
                Button("Opdatér forslaget", systemImage: "arrow.triangle.2.circlepath") { session.prepare(revising: true) }
                    .frame(minHeight: 44).disabled(missingRequest || missingRevision)
            }.disabled(session.busy)
        }
    }
    private var trackList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rækkefølgen er din").font(.headline)
            ForEach(Array(session.draft.tracks.enumerated()), id: \.element.id) { index, track in
                HStack(spacing: 10) {
                    MusicLinkedCover(url: track.artwork, side: 48)
                        .overlay(alignment: .bottomLeading) {
                            Text("\(index + 1)").font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                                .padding(4).background(.black.opacity(0.8), in: Capsule())
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Text(track.artist).font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button("Flyt op", systemImage: "arrow.up") {
                        guard index > 0, session.draft.tracks.indices.contains(index) else { return }
                        session.draft.tracks.swapAt(index, index - 1)
                    }.disabled(index == 0).labelStyle(.iconOnly).frame(width: 44, height: 44)
                    Button("Fjern \(track.title)", systemImage: "minus.circle") {
                        session.draft.tracks.removeAll { $0.id == track.id }
                    }.labelStyle(.iconOnly).frame(width: 44, height: 44)
                }.padding(12).fadedGlassSurface(radius: 18, tint: MusicEdition.surface(palette))
            }
        }.disabled(session.busy)
    }
    private var hostCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Korte danske værtsindslag", isOn: $host)
                if host {
                    if !DownloadedAgentVoice.playable.isEmpty {
                        Picker("Værtens stemme", selection: $voice) {
                            Text("Vælg stemme").tag("")
                            ForEach(DownloadedAgentVoice.playable) { Text($0.name).tag($0.id) }
                        }
                    }
                    Button("Vælg og hør stemmer") { showVoices = true }
                    Text("Musikken starter med det samme. Værten taler kort over musikken, hvis stemmen når at blive klar.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
            }
        }
    }
    private func start(upcoming: Bool) {
        let tracks = session.draft.offline ? session.draft.tracks.filter { library.localURL($0) != nil } : session.draft.tracks
        guard !tracks.isEmpty else { playbackNotice = "Sangene er ikke længere hentet. Hent dem igen eller lav et nyt mix."; return }
        var messages: [String: String] = [:]
        let hostReady = DownloadedAgentVoice.selected(voice).map { AgentVoiceDownload.available($0) } ?? false
        if host && hostReady, let first = tracks.first {
            messages[first.id] = "Her er dit mix. \(String(first.title.prefix(70))) af \(String(first.artist.prefix(40)))."
        }
        if upcoming { player.replaceUpcoming(tracks, announcements: messages, voice: voice) }
        else { player.playMix(tracks, announcements: messages, voice: voice) }
        playbackNotice = host && !hostReady ? "Mixet er klar uden vært. Vælg en hentet stemme for at få oplæsning." : (upcoming ? "Den næste del af køen er opdateret." : "Mixet er sendt til afspilleren.")
    }
    private var license: String {
        guard let url = Bundle.main.url(forResource: "Mixtape-LICENSE", withExtension: "txt"), let text = try? String(contentsOf: url, encoding: .utf8) else { return "Mixtape · https://github.com/alexcding/Mixtape · MIT" }
        return text
    }
}
