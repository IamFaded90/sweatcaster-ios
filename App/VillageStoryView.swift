import SwiftUI

@MainActor struct VillageMysteryView: View {
    @State private var legacy = (try? VillageStoryRecord.Store().load()) == nil && (try? VillageMystery.Store().load()) != nil
    var body: some View {
        if legacy {
            LegacyVillageMysteryView()
                .safeAreaInset(edge: .bottom) {
                    Button("Åbn de nye landsbyhistorier", systemImage: "book.pages") { legacy = false }
                        .frame(maxWidth: .infinity, minHeight: 48).background(.regularMaterial)
                }
        } else { VillageStoryView() }
    }
}

@MainActor struct VillageStoryView: View {
    @StateObject private var engine = VillageStoryEngine()
    @StateObject private var speech = ChristelPlayer()
    @State private var profiles: [VillageBot] = []
    @State private var selectingStory = false
    @State private var transcript = false
    @State private var evidence = false
    @State private var paused = false
    @State private var voiceNotice: String?
    @AppStorage("village.mystery.autoRead.v1") private var autoRead = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.villagePlannerAPI) private var api

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let record = engine.record {
                        Text(record.story.title).font(.title.bold())
                        scene(record)
                        HStack {
                            Button(speech.playing || speech.loading ? "Stop" : "Hør scenen",
                                   systemImage: speech.playing || speech.loading ? "stop.fill" : "speaker.wave.2") {
                                if speech.playing || speech.loading { speech.stop() } else { read(record) }
                            }.frame(minHeight: 44).disabled(paused)
                            Spacer()
                            Text(record.beat.speaker.map { record.cast[$0].name } ?? "Fortæller")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        DisclosureGroup("Vis teksten", isExpanded: $transcript) {
                            Text(record.beat.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if record.beat.finished {
                            Label("Historien er afsluttet", systemImage: "checkmark.seal").font(.headline)
                            Button("Vælg en ny historie") { selectingStory = true }.frame(minHeight: 48)
                        } else {
                            Text("Hvad gør du?").font(.headline)
                            ForEach(record.beat.choices) { choice in
                                Button {
                                    speech.stop(); engine.choose(choice)
                                    if engine.notice == nil, autoRead, let next = engine.record { read(next) }
                                } label: {
                                    HStack {
                                        Text(choice.text).multilineTextAlignment(.leading)
                                        Spacer(minLength: 12)
                                        Image(systemName: "chevron.right").font(.caption)
                                    }.padding(14).frame(maxWidth: .infinity, minHeight: 48)
                                        .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                                }.buttonStyle(.plain)
                            }
                        }
                        if !record.evidence.isEmpty {
                            DisclosureGroup("Dine spor · \(record.evidence.count)", isExpanded: $evidence) {
                                ForEach(record.evidence) { clue in
                                    Text(clue.text).font(.subheadline).padding(.vertical, 8)
                                }
                            }
                        }
                    } else { storyChoices }
                    if let notice = voiceNotice ?? engine.notice ?? speech.notice {
                        Text(notice).font(.footnote).foregroundStyle(.secondary)
                        if engine.notice != nil { Button("Prøv at åbne igen") { engine.retry() }.frame(minHeight: 44) }
                    }
                }.padding().frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .background { FadedBackground(variant: .village) }
            .navigationTitle("Landsbyens historier").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu("Historievalg", systemImage: "ellipsis") {
                        Toggle("Læs scener op", isOn: $autoRead)
                        Toggle("Pause bevægelser", isOn: $paused)
                        Button("Vælg en anden historie") { selectingStory = true }
                    }
                }
            }
            .sheet(isPresented: $selectingStory) {
                NavigationStack {
                    ScrollView { storyChoices.padding() }
                        .navigationTitle("Vælg historie")
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { selectingStory = false } } }
                        .background { FadedBackground(variant: .village) }
                }
            }
            .onAppear {
                profiles = ((try? MigratedAppData.shared.loadBots().get()) ?? []).filter { $0.id != VillageBot.lumiID }
                VillageCharacterCatalog.index(profiles)
                engine.load()
            }
            .onDisappear { speech.stop() }
            .onChange(of: phase) { _, value in if value != .active { speech.stop() } }
            .onChange(of: autoRead) { _, value in if !value { speech.stop() } }
            .onChange(of: paused) { _, value in if value { speech.stop() } }
        }
    }

    private var storyChoices: some View {
        VStack(alignment: .leading, spacing: 16) {
            VillageInteriorArtwork(name: "room-media-studio", label: "Landsbyens biograf").frame(height: 220)
            Text("Du vælger, hvad der sker").font(.title2.bold())
            Text("Beboerne spiller roller i historierne. Scenerne kan læses op, og dine valg gemmes på telefonen.")
                .foregroundStyle(.secondary)
            ForEach(VillageStoryID.allCases) { story in
                Button {
                    speech.stop(); engine.start(story, cast: residents()); selectingStory = false
                    transcript = !autoRead; evidence = false; voiceNotice = nil
                    if engine.notice == nil, autoRead, let record = engine.record { read(record) }
                } label: {
                    FadedCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(story.title, systemImage: story == .premiere ? "magnifyingglass" : "film").font(.headline)
                            Text(story.subtitle).font(.subheadline).foregroundStyle(.secondary)
                            Text("Spil på iPhone · uden PC").font(.caption)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.buttonStyle(.plain)
            }
        }
    }

    private func residents() -> [VillageStoryRecord.Resident] {
        var cast = profiles.prefix(3).map { VillageStoryRecord.Resident(id: $0.id, name: $0.name, figure: $0.villageFigure, botID: $0.id) }
        let defaults = [("Adam", "adam"), ("Eva", "eva"), ("Noah", "noah"), ("Luna", "luna"), ("Atlas", "atlas")]
        for (name, figure) in defaults where cast.count < 3 && !cast.contains(where: { $0.figure == figure }) {
            cast.append(.init(id: UUID(), name: name, figure: figure, botID: nil))
        }
        return cast
    }

    private func scene(_ record: VillageStoryRecord) -> some View {
        let zone = VillageZoneID(rawValue: record.beat.room) ?? .video
        let room = ["video": "room-media-studio", "research": "room-research-lab", "cafe": "room-cafe", "sleep": "room-sleeping-corner"][record.beat.room] ?? "room-media-studio"
        let cast = record.cast.enumerated().map { index, person in
            VillageLifeBot(id: person.id.uuidString, displayName: person.name, archetype: .logic,
                spriteID: person.figure, zoneID: zone, activity: record.beat.speaker == index ? .talk : .idle,
                pose: record.beat.speaker == index ? .talk : .idle, needs: .balanced, pathProgress: 0, updatedAt: record.updated)
        }
        return VillageInteriorArtwork(name: room, label: zone.title, residents: cast, animateResidents: !paused,
            speakingID: speech.playing || speech.loading ? record.beat.speaker.map { record.cast[$0].id.uuidString } : nil,
            onHear: { _, _ in read(record) }, ambienceScene: VillageAmbience.zone(zone.rawValue), showNames: true,
            figureOverrides: Dictionary(uniqueKeysWithValues: record.cast.map { ($0.id.uuidString, $0.figure) }))
            .frame(height: 310)
            .overlay(alignment: .topLeading) {
                Text(zone.title).font(.caption.weight(.semibold)).padding(10)
                    .background(.ultraThinMaterial, in: Capsule()).padding(10)
            }
            .modifier(VillageAmbienceLifecycle(scene: VillageAmbience.zone(zone.rawValue)))
            .id(record.beat.room)
    }

    private func read(_ record: VillageStoryRecord) {
        speech.stop(); voiceNotice = nil
        guard phase == .active, !paused else { return }
        let index = record.beat.speaker ?? 0
        let person = record.cast[index]
        let profile = profiles.first { $0.id == person.botID }
        let identifier = profile.map { AgentVoiceSelection.identifier(for: $0) } ?? DownloadedAgentVoice.all.first?.id ?? "da-DK"
        let actor = record.beat.speaker == nil ? nil : person.id
        if let local = DownloadedAgentVoice.selected(identifier) {
            guard AgentVoiceDownload.available(local) else {
                transcript = true; voiceNotice = "Hent \(local.name) i agentens stemmevalg for at høre historien uden PC."; return
            }
            speech.playDownloaded(text: record.beat.text, voice: local, agentID: actor, language: "da-DK", rate: profile?.voiceRate ?? 1)
        } else if let pcVoice = AgentPCVoice(rawValue: identifier), let api {
            speech.playAgentVoice(text: record.beat.text, voice: pcVoice, agentID: person.id, pc: api)
        } else if let voice = AgentVoiceSelection.resolve(identifier: identifier, language: "da-DK") {
            speech.playRoomVoice(LocalSpeechVoice.utterance(record.beat.text, voice: voice, rate: profile?.voiceRate ?? 1), agentID: actor, pan: 0)
        } else {
            transcript = true; voiceNotice = "Den valgte stemme er ikke tilgængelig. Forbind PC’en eller vælg en hentet telefonstemme."
        }
    }
}
