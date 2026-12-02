import CastBrowserFeature
import SwiftUI

@MainActor struct FadedContinueView: View {
    let api: LiveAPI?
    let open: (EveningPlan.Kind) -> Void
    @Environment(\.fadedPalette) private var palette
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var library = MusicLibrary.shared
    @ObservedObject private var arcade = ArcadeLibrary.shared
    @ObservedObject private var clips = GamingClipLibrary.shared
    @State private var bots: [VillageBot] = []
    @State private var turns: [PrivateChatTurn] = []
    @State private var jobs: [UUID: [AgentWorkspace.Job]] = [:]
    @State private var projects: [FadedProject] = []
    @State private var pages: [CastLibraryBridge.Item] = []
    @State private var chat: VillageBot?
    @State private var workspace: VillageBot?
    @State private var pendingChat: VillageBot?
    @State private var attachment: AgentShareAttachment?
    @State private var project: FadedProject?
    @State private var notice: String?
    @State private var cast = CastLibraryBridge.nowPlaying
    @State private var mystery: VillageMystery?
    @State private var villageStory: VillageStoryRecord?
    @State private var showMystery = false
    @State private var journeys: [UUID: AgentTaskJourney] = [:]
    @State private var journeyBot: VillageBot?
    @State private var creativeProjects: [CreativeProject] = []
    @State private var creative: CreativeProject?
    @State private var trackedCases: [UUID: [CaseTracker]] = [:]
    @State private var caseBot: VillageBot?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    NavigationLink { UnifiedTasksView(api: api) } label: {
                        continuationLabel("Opgaver og resultater", detail: "Se status og åbn det færdige arbejde", icon: "checklist")
                    }.buttonStyle(.plain)
                    SongActivityLink(api: api, includeFinished: true)
                    GamingContinuations()
                    if let villageStory, !villageStory.beat.finished {
                        row(villageStory.story.title, detail: "Landsbyens historie · \(villageStory.evidence.count) spor", icon: "book.pages") { showMystery = true }
                    } else if villageStory == nil, let mystery, !mystery.finished {
                        row(mystery.title, detail: "Landsbyens mysterium · \(mystery.clues.count)/3 spor", icon: "moon.stars") { showMystery = true }
                    }
                    if let cast {
                        row(cast.title, detail: cast.route + " · " + AudioTranscript.clock(cast.position), icon: "tv") {
                            CastLibraryBridge.showControls(); open(.film)
                        }
                    }
                    if let current = player.current {
                        row(current.title, detail: "Din aktuelle kø · " + AudioTranscript.clock(player.position), icon: "music.note") {
                            player.resume(); open(.music)
                        }
                    }
                    if !pages.isEmpty {
                        VStack(alignment: .leading, spacing: FadedSpacing.s) {
                            FadedSectionLabel("Film og serier")
                            ForEach(pages.prefix(6)) { page in
                                row(page.title, detail: "Åbn filmsiden", icon: "play.tv") {
                                    CastLibraryBridge.open(page.page); open(.film)
                                }
                            }
                        }
                    }
                    if !bots.isEmpty {
                        FadedSectionLabel("Samtaler og opgaver")
                        ForEach(bots) { bot in
                            AgentLocalContinuations(bot: bot)
                            ForEach((trackedCases[bot.id] ?? []).filter { $0.completedAt == nil }.prefix(4)) { record in
                                row(record.title, detail: bot.name + " · " + record.stateTitle, icon: "checkmark.bubble") { caseBot = bot }
                            }
                            if let journey = journeys[bot.id] {
                                row("Retursag · " + bot.name, detail: journey.subject.isEmpty ? journey.goal : journey.subject, icon: "shippingbox") { journeyBot = bot }
                            }
                            if let turn = turns.last(where: { $0.botID == bot.id }) {
                                row(bot.name, detail: String(turn.prompt.prefix(110)), icon: "bubble.left.and.bubble.right") { chat = bot }
                            }
                            ForEach((jobs[bot.id] ?? []).prefix(3)) { job in
                                row(job.prompt, detail: bot.name + " · " + job.state.title, icon: "tray") { workspace = bot }
                            }
                        }
                    }
                    if !projects.isEmpty {
                        FadedSectionLabel("Dine projekter")
                        ForEach(projects.prefix(6)) { item in
                            row(item.title.isEmpty ? "Projekt uden navn" : item.title,
                                detail: item.updatedAt.formatted(date: .abbreviated, time: .shortened), icon: "doc.text") { project = item }
                        }
                    }
                    if !creativeProjects.isEmpty {
                        FadedSectionLabel("Dit kreative hold")
                        ForEach(creativeProjects.prefix(6)) { item in
                            row(item.title.isEmpty ? item.kind.rawValue : item.title, detail: item.kind.rawValue, icon: "paintbrush.pointed") { creative = item }
                        }
                    }
                    if player.current == nil && !library.recent.isEmpty {
                        FadedSectionLabel("Hør igen")
                        ForEach(library.recent.prefix(4)) { track in
                            row(track.title, detail: track.artist, icon: "music.note") { player.play(track); open(.music) }
                        }
                    }
                    if showsEmptyOverview {
                        ContentUnavailableView("Her venter dit næste kapitel", systemImage: "play.circle",
                            description: Text("Når du starter en samtale, et projekt eller noget underholdning, finder du det igen her."))
                    }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                }
                .padding(FadedSpacing.edge)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { FadedBackground() }
                .navigationTitle("Fortsæt")
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar { Button("Opdatér", systemImage: "arrow.clockwise") { refresh() } }
                .onAppear { refresh() }
                .onReceive(NotificationCenter.default.publisher(for: CastLibraryBridge.playbackChanged)) { _ in cast = CastLibraryBridge.nowPlaying }
                .sheet(item: $chat, onDismiss: { attachment = nil; refresh() }) { AgentPhoneChat(bot: $0, api: api, sharedAttachment: attachment) }
                .sheet(item: $workspace, onDismiss: {
                    refresh(); if let pendingChat { chat = pendingChat; self.pendingChat = nil }
                }) { bot in
                    AgentWorkspaceView(bot: bot, api: api,
                        model: PhoneModels.readyTextModel(for: bot.id), useFile: { document in
                            attachment = .init(document: document, onUse: { attachment = nil })
                            pendingChat = bot; workspace = nil
                        })
                }
                .sheet(item: $project, onDismiss: refresh) { FadedProjectsView(initialProjectID: $0.id) }
                .sheet(isPresented: $showMystery, onDismiss: refresh) { VillageMysteryView() }
                .sheet(item: $journeyBot, onDismiss: refresh) { bot in
                    AgentTaskJourneyView(bot: bot, model: UserDefaults.standard.string(forKey: PhoneModels.agentModelKey(bot.id)) ?? "apple", api: api) { receipt, _ in
                        do {
                            guard let journey = try AgentTaskJourney.Store(botID: bot.id).load(), journey.readyForChat else { return }
                            var turn = PrivateChatTurn(prompt: journey.goal, reply: receipt, source: "iPhone", botID: bot.id)
                            turn.id = journey.id; turn.agentAction = .init(kind: .workflow("Retur og opfølgning"), receipt: receipt)
                            try MigratedAppData.shared.saveRegularStudioTurns(MigratedAppData.shared.regularStudioTurns().filter { $0.id != turn.id } + [turn])
                        } catch { notice = "Resultatet kunne ikke gemmes i chatten. Sagen er stadig gemt." }
                    }
                }
                .sheet(item: $creative, onDismiss: refresh) { item in
                    let bot = bots.first { $0.id == item.botID } ?? VillageBot(id: item.botID, name: "Tidligere agent")
                    CreativeProjectView(bot: bot, model: UserDefaults.standard.string(forKey: PhoneModels.agentModelKey(bot.id)) ?? "apple", initial: item)
                }
                .sheet(item: $caseBot, onDismiss: refresh) { bot in
                    CaseTrackerView(bot: bot, api: api, model: UserDefaults.standard.string(forKey: PhoneModels.agentModelKey(bot.id)) ?? "apple")
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { FadedBackground() }
    }
    private var showsEmptyOverview: Bool {
        bots.isEmpty && turns.isEmpty && projects.isEmpty && creativeProjects.isEmpty
            && pages.isEmpty && cast == nil && villageStory == nil && mystery == nil
            && player.current == nil && library.recent.isEmpty
            && arcade.games.allSatisfy { $0.lastPlayed == nil } && clips.clips.isEmpty
    }
    private func row(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            continuationLabel(title, detail: detail, icon: icon)
        }.buttonStyle(.plain)
    }

    private func continuationLabel(_ title: String, detail: String, icon: String) -> some View {
        FadedCard {
            HStack(spacing: FadedSpacing.m) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(palette.isDark ? FadedBrand.sky : palette.text)
                    .frame(width: 40, height: 40)
                    .background(palette.raised, in: RoundedRectangle(cornerRadius: FadedRadius.small))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(FadedTypography.action).foregroundStyle(palette.text).lineLimit(2)
                    FadedDetailText(detail)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
    }
    private func refresh() {
        bots = ((try? MigratedAppData.shared.loadBots().get()) ?? []).filter { $0.id != VillageBot.lumiID }
        turns = MigratedAppData.shared.regularStudioTurns().filter { $0.botID != VillageBot.lumiID }
        pages = CastLibraryBridge.items().filter { !$0.isSource }
        jobs = [:]; journeys = [:]; trackedCases = [:]; notice = nil
        villageStory = nil; mystery = nil
        do { villageStory = try VillageStoryRecord.Store().load() } catch { notice = "Den gemte landsbyhistorie kunne ikke læses. Den er ikke ændret." }
        do { mystery = try VillageMystery.Store().load() } catch { notice = "Det gemte mysterium kunne ikke læses." }
        for bot in bots {
            do { trackedCases[bot.id] = try CaseTracker.Store(botID: bot.id).list() }
            catch { notice = "En sagsoversigt kunne ikke læses. Den er ikke ændret." }
            do { journeys[bot.id] = try AgentTaskJourney.Store(botID: bot.id).load() }
            catch { notice = "En retursag kunne ikke læses. Den er ikke ændret." }
            do { jobs[bot.id] = Array(try AgentWorkspace(botID: bot.id).load().jobs.filter { $0.state != .completed && $0.state != .cancelled }.reversed()) }
            catch { notice = "Nogle agentopgaver kunne ikke læses. De er ikke ændret." }
        }
        do { projects = try FadedProjectStore.load().sorted { $0.updatedAt > $1.updatedAt } }
        catch { notice = "Projekterne kunne ikke læses. De er ikke ændret." }
        do { creativeProjects = try CreativeProject.Store().list().filter { $0.botID != VillageBot.lumiID } }
        catch { notice = "De kreative forløb kunne ikke læses." }
    }
}
