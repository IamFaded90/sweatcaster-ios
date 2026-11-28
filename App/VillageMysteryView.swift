import SwiftUI

@MainActor struct LegacyVillageMysteryView: View {
    @State private var session: VillageMystery?
    @State private var bots: [VillageBot] = []
    @State private var notice: String?
    @State private var pendingAccusation: Int?
    @State private var replacing = false
    @State private var paused = false
    @State private var showTranscript = false
    @State private var showEvidence = false
    @State private var spokenLine = ""
    @State private var lineRole: Int?
    @AppStorage("village.mystery.autoRead.v1") private var autoRead = true
    @StateObject private var speech = ChristelPlayer()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.villagePlannerAPI) private var api
    let storage = VillageMystery.Store()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let game = session {
                        Text(game.title).font(.title.bold())
                        locationPicker(game)
                        stage(game)
                        if game.finished {
                            Text("Sagen er afsluttet").font(.headline)
                        } else { sceneActions(game) }
                        playback(game)
                        evidence(game)
                        if game.canAccuse { accusationChoices(game) }
                        if game.finished {
                            Button("Spil en ny sag", systemImage: "arrow.clockwise") { replacing = true }
                                .frame(minHeight: 44)
                        }
                    } else {
                        VillageInteriorArtwork(name: "room-media-studio", label: "En nat i landsbyen").frame(height: 250)
                        Text("En nat fuld af hemmeligheder").font(.title.bold())
                        Text("Undersøg rummene, lyt til beboerne, og find sporene. Dine agenter spiller roller i en fiktiv krimi.")
                            .foregroundStyle(.secondary)
                        FadedPrimaryButton("Start mysteriet", icon: "play.fill") { start() }
                    }
                    if let notice = notice ?? speech.notice {
                        Text(notice).font(.footnote).foregroundStyle(.secondary)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }.padding().frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .background { FadedBackground(variant: .village) }
            .navigationTitle("Landsbyens mysterier").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu("Spilvalg", systemImage: "ellipsis") {
                        Toggle("Læs scener og svar op", isOn: $autoRead)
                        Button(paused ? "Fortsæt bevægelser" : "Sæt bevægelser på pause",
                               systemImage: paused ? "play" : "pause") {
                            paused.toggle()
                            if paused { speech.stop() }
                        }
                        Button("Ny sag") { replacing = true }
                        Button("Slet gemt spil", role: .destructive) {
                            do { try storage.remove(); session = nil; speech.stop(); spokenLine = "" }
                            catch { notice = "Spillet kunne ikke slettes." }
                        }
                    }
                }
            }
            .onAppear(perform: load)
            .onDisappear { speech.stop() }
            .onChange(of: phase) { _, value in if value != .active { speech.stop() } }
            .onChange(of: autoRead) { _, enabled in if !enabled { speech.stop() } }
            .confirmationDialog("Afslut den nuværende sag og start en ny?", isPresented: $replacing, titleVisibility: .visible) {
                Button("Start ny sag") { start() }
                Button("Behold sagen", role: .cancel) {}
            }
            .confirmationDialog("Vil du fremsætte denne anklage?", isPresented: Binding(
                get: { pendingAccusation != nil }, set: { if !$0 { pendingAccusation = nil } }), titleVisibility: .visible) {
                if let index = pendingAccusation {
                    Button("Fremsæt anklagen") {
                        if change({ _ = $0.accuse(index) }), let verdict = session?.verdict { deliver(verdict) }
                        pendingAccusation = nil
                    }
                    Button("Undersøg videre", role: .cancel) { pendingAccusation = nil }
                }
            }
        }
    }

    private func locationPicker(_ game: VillageMystery) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(0..<3) { index in
                    Button {
                        guard change({ $0.move(to: index) }) else { return }
                        deliver("Du er i " + game.locations[index] + ". Undersøg sporet, eller tal med en af beboerne.")
                    } label: {
                        Label(game.locations[index], systemImage: locationIcon(index))
                            .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 44)
                            .background(game.currentLocation == index ? Color.blue.opacity(0.24) : Color.primary.opacity(0.05), in: Capsule())
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(game.currentLocation == index ? .isSelected : [])
                }
            }
        }
    }

    private func stage(_ game: VillageMystery) -> some View {
        let location = game.currentLocation
        return VillageInteriorArtwork(name: ["room-media-studio", "room-research-lab", "room-cafe"][location],
            label: game.locations[location], residents: cast(game), animateResidents: !paused,
            speakingID: speech.playing || speech.loading ? lineRole.map { game.roles[$0].id.uuidString } : nil,
            onHear: { bot, _ in
                if let index = game.roles.firstIndex(where: { $0.id.uuidString == bot.id }) {
                    if (speech.playing || speech.loading) && lineRole == index { speech.stop() }
                    else { question(index) }
                }
            }, ambienceScene: VillageAmbience.zone(zone(location).rawValue), showNames: true)
            .frame(height: 310)
            .overlay(alignment: .topTrailing) {
                Button { inspect(location) } label: {
                    Label(game.clues.contains(location) ? "Se sporet" : "Undersøg", systemImage: clueIcon(location))
                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 44)
                        .foregroundStyle(.white).background(.black.opacity(0.72), in: Capsule())
                }.buttonStyle(.plain).padding(10)
            }
            .modifier(VillageAmbienceLifecycle(scene: VillageAmbience.zone(zone(location).rawValue)))
            .id(location)
    }

    private func sceneActions(_ game: VillageMystery) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tal med en beboer").font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { roleButtons(game) }
                VStack(alignment: .leading, spacing: 8) { roleButtons(game) }
            }
        }
    }

    @ViewBuilder private func roleButtons(_ game: VillageMystery) -> some View {
        ForEach(Array(game.roles.enumerated()), id: \.element.id) { index, role in
            Button { question(index) } label: {
                Label(role.name, systemImage: game.questioned.contains(index) ? "checkmark.bubble" : "bubble.left")
                    .font(.subheadline).padding(.horizontal, 12).frame(minHeight: 44)
                    .background(.blue.opacity(game.currentRole == index ? 0.22 : 0.08), in: Capsule())
            }.buttonStyle(.plain)
        }
    }

    private func playback(_ game: VillageMystery) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    if speech.playing || speech.loading { speech.stop() } else { readCurrentLine() }
                } label: {
                    Label(speech.playing || speech.loading ? "Stop oplæsning" : "Hør igen",
                          systemImage: speech.playing || speech.loading ? "stop.fill" : "speaker.wave.2.fill")
                        .frame(minHeight: 44)
                }
                Spacer()
                Text(lineRole.map { game.roles[$0].name } ?? "Fortæller").font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("Vis teksten", isExpanded: $showTranscript) {
                Text(spokenLine).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            }
        }.padding(14).background(.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
    }

    private func evidence(_ game: VillageMystery) -> some View {
        DisclosureGroup(isExpanded: $showEvidence) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(game.clues.sorted(), id: \.self) { index in
                    Button { deliver(game.clue(index)) } label: {
                        Label(game.locations[index], systemImage: clueIcon(index)).frame(minHeight: 44)
                    }
                    Text(game.clue(index)).font(.subheadline).foregroundStyle(.secondary)
                }
                if game.clues.isEmpty { Text("Undersøg et rum for at finde det første spor.") }
            }.padding(.top, 8)
        } label: { Label("Spor \(game.clues.count)/3 · Alibier \(game.questioned.count)/3", systemImage: "folder") }
    }

    private func accusationChoices(_ game: VillageMystery) -> some View {
        Menu {
            ForEach(Array(game.roles.enumerated()), id: \.element.id) { index, role in
                Button(role.name) { pendingAccusation = index }
            }
        } label: { Label("Jeg ved, hvem det var", systemImage: "hand.raised").frame(minHeight: 48) }
    }

    private func cast(_ game: VillageMystery) -> [VillageLifeBot] {
        game.roles.enumerated().map { index, role in
            let profile = bots.first { $0.id == role.botID }
            let talking = (speech.playing || speech.loading) && lineRole == index
            return VillageLifeBot(id: role.id.uuidString, displayName: role.name, archetype: .logic,
                spriteID: profile?.villageFigure ?? VillageCharacterCatalog.initial(name: role.name, id: role.id.uuidString),
                zoneID: zone(game.currentLocation), activity: talking ? .talk : .idle, pose: talking ? .talk : .idle,
                needs: .balanced, pathProgress: 0, updatedAt: game.updated)
        }
    }

    private func zone(_ index: Int) -> VillageZoneID { [.video, .research, .cafe][index] }
    private func locationIcon(_ index: Int) -> String { ["film", "gearshape.2", "cup.and.saucer"][index] }
    private func clueIcon(_ index: Int) -> String { ["clock", "key.horizontal", "video"][index] }

    private func load() {
        guard session == nil else { return }
        bots = ((try? MigratedAppData.shared.loadBots().get()) ?? []).filter { $0.id != VillageBot.lumiID }
        VillageCharacterCatalog.index(bots)
        do {
            session = try storage.load()
            if let session { spokenLine = session.resumeLine; lineRole = nil }
        } catch { notice = "Det gemte spil kunne ikke læses. Du kan slette det eller prøve igen." }
    }

    private func start() {
        let roles = bots.prefix(3).map { VillageMystery.Role(id: $0.id, name: $0.name, botID: $0.id) }
        let next = VillageMystery.start(roles: roles)
        do {
            try storage.save(next); session = next; notice = nil; paused = false
            showEvidence = false; deliver(next.introduction)
        } catch { notice = "Sagen kunne ikke gemmes. Prøv igen." }
    }

    @discardableResult private func change(_ action: (inout VillageMystery) -> Void) -> Bool {
        guard var next = session else { return false }
        action(&next)
        do { try storage.save(next); session = next; notice = nil; return true }
        catch { notice = "Dit træk kunne ikke gemmes. Prøv igen."; return false }
    }

    private func inspect(_ index: Int) {
        guard change({ $0.visit(index) }), let session else { return }
        deliver(session.clue(index))
    }

    private func question(_ index: Int) {
        guard change({ $0.select(role: index); $0.question(index) }), let session else { return }
        deliver(session.dialogue(index), role: index)
    }

    private func deliver(_ text: String, role: Int? = nil) {
        speech.stop(); spokenLine = text; lineRole = role
        if autoRead { readCurrentLine() } else { showTranscript = true }
    }

    private func readCurrentLine() {
        guard let session, !spokenLine.isEmpty, phase == .active else { return }
        let index = lineRole ?? session.currentRole
        let role = session.roles[index]
        let profile = bots.first(where: { $0.id == role.botID })
        let identifier = profile.map { AgentVoiceSelection.identifier(for: $0) }
            ?? DownloadedAgentVoice.all.first?.id ?? "da-DK"
        let speakerID = lineRole == nil ? nil : role.botID
        let rate = profile?.voiceRate ?? 1
        if let voice = DownloadedAgentVoice.selected(identifier) {
            guard AgentVoiceDownload.available(voice) else {
                showTranscript = true
                notice = "Hent \(voice.name) på agentens profil for at høre historien uden PC."
                return
            }
            notice = nil; MusicPlayer.shared.pause()
            speech.playDownloaded(text: spokenLine, voice: voice, agentID: speakerID, language: "da-DK", rate: rate)
        } else if let voice = AgentPCVoice(rawValue: identifier), let botID = role.botID {
            guard let api else {
                showTranscript = true
                notice = "Forbind PC’en for at høre \(role.name)s valgte stemme, eller vælg en hentet telefonstemme på profilen."
                return
            }
            notice = nil; MusicPlayer.shared.pause()
            speech.playAgentVoice(text: spokenLine, voice: voice, agentID: botID, pc: api)
        } else if let voice = AgentVoiceSelection.resolve(identifier: identifier, language: "da-DK") {
            notice = nil; MusicPlayer.shared.pause()
            speech.playRoomVoice(LocalSpeechVoice.utterance(spokenLine, voice: voice, rate: rate), agentID: speakerID, pan: 0)
        } else {
            showTranscript = true
            notice = "Vælg en hentet telefonstemme til \(role.name) på agentens profil for at høre historien uden PC."
        }
    }
}

struct AgentMysteryShortcut: View {
    var body: some View { NavigationLink { VillageMysteryView() } label: { Label("Spil et mysterium i landsbyen", systemImage: "moon.stars").frame(minHeight: 48) } }
}
