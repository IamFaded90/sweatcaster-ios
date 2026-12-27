import CastBrowserFeature
// Agent hub screens, live status and local bot actions.

import Foundation
import SwiftUI
import PhoneAgentCore

@MainActor struct AgentHub: View {
    @Environment(\.scenePhase) var hubPhase
    @Environment(\.fadedPalette) var palette
    let api: LiveAPI?
    let isVisible: Bool
    @Binding var studioUnlocked: Bool
    let onPrivateSessionEnded: () -> Void
    let onBack: () -> Void
    var experimentalWork = ExperimentalVillageWork()
    var onExperimentalAction: (ExperimentalVillageAction) -> Void = { _ in }
    var villageOnly = false
    @State private var selectedRoom = "research"
    @State private var showOffice = false
    @State private var officeError: String?
    @State private var showCemetery = false
    @State private var showTasks = false
    @State private var showVillageSettings = false
    @State private var showVillagePanel = false
    @State private var showEverydayTools = false
    @State private var showBuilding = false
    @State private var visitingProject = false
    @State private var selectedBuilding: VillageZoneID = .research
    @AppStorage(AppStorageKeys.villageLightMode) private var villageLightMode = "auto"
    @AppStorage(AppStorageKeys.villageMapNames) private var villageShowNames = false
    @AppStorage(AppStorageKeys.villageMapZoom) private var villageZoom = 1.0
    @AppStorage(AppStorageKeys.villageExperimentalEnabled) private var experimentalVillageEnabled = false
    var localBotsData: Data { MigratedAppData.shared.villageBots }
    @State private var localBot: VillageBot?
    @State private var computerBot: VillageBot?
    @State private var villageChatBot: VillageBot?
    var villagePause: Bool { simulation.isPaused }
    @State private var basicBotID: UUID?
    @State private var basicRemoteAgentID: String?
    @State private var agentListExpanded = true
    @State private var agentQuery = ""
    @State private var cinematic = true
    @StateObject private var life = VillageLifeSimulator()
    @ObservedObject private var phoneAgent = PhoneAgentCoordinator.shared
    @State private var demoVillage = false
    @State private var creatorVisit: VillageCreatorVisit?
    @State private var requestedVillageRoom: VillageZoneID?
    // Startside foran landsbyen (Muse, 22. december 2026): ved indgangen
    // via Landsbyen (villageOnly) vises VillageStartView først; sat til
    // true kun ved indgang på kortet. Direkte besøg bevarer startsiden.
    @State private var villageEntered = false
    @State private var villageRosterReady = false
    /// 10E (Runde B): filtrér beboerlisten til agenter, der venter på
    /// brugeren (køstatus eller en iPhone-opgave i awaitingApproval).
    @State private var villageWaitingOnly = false
    /// 10D (Runde B): valgt modtager i overdragelses-forhåndsvisningen.
    @State private var handoverRecipientID: String?
    @State private var handoverPreview: String?
    @State private var handoverTarget: UUID?
    // Decode profile photos on roster changes, never on every simulation tick.
    // Re-read the live roster before a private workspace opens.
    @State private var renderedBots: [VillageBot] = []
    @State private var residentsVisit: VillageCreatorVisit?
    @State private var readVillageHistory = false
    @State private var inspectedLifeBot: VillageLifeBot?
    @State private var showBuilder = false
    @State var offline = false
    @State private var completions = 0
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) var calmMotion = false
    @AppStorage(AppStorageKeys.qolHaptics) private var haptics = true
    @State var details: V2Hub.Agent?
    @State private var achievements = false

    @State private var remoteTarget: String?
    @State private var storedSnapshot: V2Hub?
    var snapshot: V2Hub? { hasCurrentRemote ? storedSnapshot : nil }
    private var hasCurrentRemote: Bool {
        guard let api else { return false }
        return api.queueTargetID == remoteTarget
    }
    @State private var failure: String?
    @State private var attempt = 0
    @State private var history: [V2History] = []
    @State private var memory: [V2Memory] = []
    @State private var badges: [V2Achievements.Item] = []
    @State private var detailError: String?
    @State private var badgeError: String?
    @State private var detailsLoading = false
    @State private var badgesLoading = false
    @State private var detailAgentID: String?
    @State private var detailRequest: UUID?
    @State private var badgeRequest: UUID?
    @State private var observedBotTarget: String?
    @State private var botStatusNotice: String?

    private struct BotActivityRequest: Equatable {
        let targetID: String?
        let ids: [UUID]
        let visible: Bool
        let attempt: Int
    }

    private var simulation: SimulationEngine { .shared }
    @State private var visibleVillageSurfaces = Set<String>()

    private var hubSurfaceActive: Bool {
        isVisible && hubPhase == .active && !visibleVillageSurfaces.isEmpty &&
            computerBot == nil && localBot == nil && villageChatBot == nil &&
            !showBuilder && details == nil && !achievements && inspectedLifeBot == nil
    }

    private var lifeVisible: Bool {
        villageOnly && hubSurfaceActive && (demoVillage || !simulation.unreadableSnapshot)
    }

    private var showingVillageDemo: Bool { villageOnly && demoVillage }

    private var botActivityRequest: BotActivityRequest {
        let visible = !showingVillageDemo && lifeVisible
        return BotActivityRequest(targetID: api?.queueTargetID, ids: visible ? renderedBots.prefix(10).map(\.id) : [],
                                  visible: visible, attempt: attempt)
    }

    var body: some View {
        let request = botActivityRequest
        NavigationStack {
            VStack(spacing: 0) {
                if !villageOnly {
                    basicAgentWorkspace
                } else if !demoVillage && simulation.unreadableSnapshot {
                    ContentUnavailableView {
                        Label("Landsbyen kunne ikke læses", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("Dine gemte data er bevaret. Du kan prøve igen eller besøge demoen imens.")
                    } actions: {
                        Button("Prøv igen") { simulation.handle(.active) }
                        Button("Åbn demo") { demoVillage = true }
                    }
                } else if !villageEntered && !demoVillage {
                    villageStartPage
                } else {
                    villageScene
                }
            }
            .background { FadedBackground(variant: .village) }
            .foregroundStyle(palette.text)
            .navigationTitle(villageOnly ? (palette.theme == .faded && !demoVillage && !simulation.unreadableSnapshot && !villageEntered ? "" : "Landsbyen") : "Agenter")
            .toolbarVisibility(villageOnly && (demoVillage || (villageEntered && !simulation.unreadableSnapshot)) ? .hidden : .visible, for: .navigationBar)
            .navigationBarBackButtonHidden(true)
            .onAppear { visibleVillageSurfaces.insert("map") }
            .onDisappear { visibleVillageSurfaces.remove("map") }
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showOffice) { if !showingVillageDemo { office } }
            .navigationDestination(isPresented: $showCemetery) {
                if !showingVillageDemo { VillageCemeteryView().toolbarVisibility(.visible, for: .navigationBar) }
            }
            .navigationDestination(isPresented: $showEverydayTools) {
                if !showingVillageDemo {
                    EverydayToolsView(api: api, showAppleApps: true)
                        .toolbarVisibility(.visible, for: .navigationBar)
                }
            }
            .navigationDestination(isPresented: $showTasks) {
                if !showingVillageDemo {
                    VillageTaskDeskView(bots: renderedBots, onOpenComputer: openBotComputer)
                        .toolbarVisibility(.visible, for: .navigationBar)
                }
            }
            .navigationDestination(isPresented: $showVillageSettings) {
                VillageSettingsView(lightMode: $villageLightMode,
                                    showNames: $villageShowNames,
                                    reduceMotion: $calmMotion, zoom: $villageZoom)
                    .toolbarVisibility(.visible, for: .navigationBar)
            }
            .navigationDestination(isPresented: $showBuilding) {
                VillageBuildingRoomView(zone: $selectedBuilding, life: life, onOpenProfile: openLifeProfile,
                                        onOpenComputer: openLifeComputer, visitingProject: visitingProject)
                    .onAppear { visibleVillageSurfaces.insert("room") }
                    .onDisappear { visibleVillageSurfaces.remove("room") }
            }
            .sensoryFeedback(.success, trigger: completions) { _, _ in haptics }
            .sheet(isPresented: $showBuilder) { botLibrary }
            .sheet(item: $residentsVisit, onDismiss: { readVillageHistory = false }) { visit in
                LivingVillageView(life: life, selectedID: visit.residentID, showHistory: readVillageHistory)
                    .onAppear { visibleVillageSurfaces.insert("residents") }
                    .onDisappear { visibleVillageSurfaces.remove("residents") }
            }
            .sheet(item: $localBot, content: botProfile)
            .sheet(item: $computerBot, content: botComputer)
            .sheet(item: $inspectedLifeBot, content: lifeBotInspector)
            .sheet(item: $creatorVisit, onDismiss: openRequestedVillageRoom) { visit in
                VillageCreatorView(life: life, focus: visit.residentID,
                                   onGive: giveVillageGift, onReset: resetVillageChronicle,
                                   onCommunity: changeCommunity, onOpenPlace: requestVillageRoom)
                    .onAppear { visibleVillageSurfaces.insert("creator") }
                    .onDisappear { visibleVillageSurfaces.remove("creator") }
            }
            .sheet(item: $villageChatBot) { bot in
                if bot.id == VillageBot.lumiID { LumiStudio(api: api) }
                else { AgentPhoneChat(bot: bot, api: api) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 10) {
                        Button("Tilbage", systemImage: "chevron.left", action: onBack)
                        if !villageOnly {
                            Button(agentListExpanded ? "Skjul agentliste" : "Vælg agent", systemImage: "sidebar.left") {
                                agentListExpanded.toggle()
                            }.accessibilityValue(agentListExpanded ? "Åben" : "Lukket")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !showingVillageDemo {
                        // UX S1: kun én vej til Hverdagsværktøjer —
                        // knappen bruger den eksisterende
                        // navigationDestination(isPresented:
                        // $showEverydayTools) ovenfor i stedet for en
                        // parallel NavigationLink med anden tilbage-adfærd.
                        Button { showEverydayTools = true } label: {
                            Label("Hverdagsværktøjer", systemImage: "wrench.and.screwdriver")
                        }
                    }
                }
            }
            .sheet(item: $details) { agent in
                if hasCurrentRemote { agentDetails(agent) }
            }
            .sheet(isPresented: $achievements) {
                if hasCurrentRemote { achievementPage }
            }
        }
        .task(id: "\(attempt):\(hubSurfaceActive):\(showingVillageDemo):\(api?.queueTargetID ?? "offline")") {
            guard !showingVillageDemo else { return }
            resetRemoteIfNeeded()
            if hubSurfaceActive { await followHub() }
        }
        .task(id: request) { await followBotActivity(request) }
        .task(id: lifeVisible) {
            guard lifeVisible else { return }
            while !Task.isCancelled {
                if !demoVillage {
                    life.updateRoundSix(states: simulation.states, activeJobs: simulation.activeJobs,
                                        chatting: simulation.chattingBots, reduceMotion: reduceMotion || calmMotion)
                }
                life.tick(reduceMotion: reduceMotion || calmMotion)
                if !demoVillage {
                    if life.bots.contains(where: { $0.phoneTaskState == "running" && $0.pose != .work }) {
                        life.applyPhoneTasks(phoneAgent.records)
                    }
                    if villageRosterReady { simulation.captureSceneNeeds(life.bots, chronicle: life.chronicle) }
                }
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
        }
        .onChange(of: simulation.unreadableSnapshot) { _, _ in
            if !demoVillage { loadSavedLife() }
        }
        .onChange(of: localBotsData, initial: true) { _, _ in
            if !demoVillage { loadSavedLife() }
        }
        .onChange(of: api?.queueTargetID, initial: true) { _, target in
            life.setDemoClock(demoVillage)
        }
        .onChange(of: lifeVisible, initial: true) { _, visible in
            life.setActive(visible)
            if visible && !demoVillage { life.applyPhoneTasks(phoneAgent.records) }
            simulation.setVillageVisible(visible && !demoVillage)
        }
        .onChange(of: demoVillage) { _, demo in
            requestedVillageRoom = nil
            showVillagePanel = false
            creatorVisit = nil
            residentsVisit = nil
            if demo {
                life.resetDemo()
                life.setPaused(false)
            } else {
                loadSavedLife()
                life.setPaused(villagePause)
            }
            simulation.setVillageVisible(lifeVisible && !demo)
        }
        .onChange(of: phoneAgent.records) { _, records in
            if lifeVisible && !demoVillage { life.applyPhoneTasks(records) }
        }
        .onChange(of: villageOnly) { _, inVillage in
            if !inVillage { demoVillage = false }
            // Both dock entries share this stack. Leaving a village room
            // must reveal the agent list, not leave the room over that tab.
            showOffice = false; showCemetery = false; showTasks = false
            showVillagePanel = false; showEverydayTools = false
            requestedVillageRoom = nil
            showVillageSettings = false; showBuilding = false; creatorVisit = nil; residentsVisit = nil
            // Næste indgang via Landsbyen skal igen starte på startsiden.
            villageEntered = false
        }
        .onChange(of: villagePause, initial: true) { _, paused in
            if !demoVillage { life.setPaused(paused) }
        }
        .onDisappear {
            visibleVillageSurfaces.removeAll()
            life.setActive(false); simulation.setVillageVisible(false)
        }
    }

    private var basicAgentWorkspace: some View {
        let bots = renderedBots
        let remoteAgents = snapshot?.agents ?? []
        let selected = basicRemoteAgentID == nil ? VillageDeskIdentity.selection(basicBotID, in: bots) : nil
        let remoteSelection = remoteAgents.first { $0.id == basicRemoteAgentID }
            ?? (basicRemoteAgentID == nil && basicBotID == nil && bots.isEmpty ? remoteAgents.first : nil)
        return ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.edge) {
                if palette.isDark {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Agenter og hold").font(palette.theme == .faded ? FadedTypography.darkPage : .title.bold()).accessibilityAddTraits(.isHeader)
                            Text("Hukommelse og samarbejde").font(.subheadline).foregroundStyle(palette.secondary)
                        }
                        Spacer(minLength: 4)
                        Button { showBuilder = true } label: {
                            Image(systemName: "plus").font(.title3).foregroundStyle(palette.cyan)
                                .frame(width: 44, height: 44).fadedGlassSurface(radius: 22)
                        }.accessibilityLabel("Tilføj eller administrér agenter")
                    }
                } else {
                    MuseIllustratedHeader("Agenter og hold", pose: .network)
                }
                if !bots.isEmpty || !remoteAgents.isEmpty {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("Søg i dine agenter", text: $agentQuery).autocorrectionDisabled()
                        if !agentQuery.isEmpty {
                            Button("Ryd", systemImage: "xmark.circle.fill") { agentQuery = "" }
                                .labelStyle(.iconOnly).frame(width: 44, height: 44)
                        }
                    }.frame(minHeight: 48).padding(.horizontal, 14).fadedGlassSurface(radius: FadedRadius.card)
                }
                if !agentQuery.isEmpty {
                    agentSelector(bots: bots.filter { $0.name.localizedStandardContains(agentQuery) },
                                  remoteAgents: remoteAgents.filter { $0.name.localizedStandardContains(agentQuery) },
                                  selectedBot: selected?.id, selectedRemote: remoteSelection?.id)
                } else if let agent = remoteSelection {
                    agentCard(agent)
                } else if let bot = selected {
                    localAgentActions(bot)
                } else if basicBotID != nil || basicRemoteAgentID != nil {
                    FadedEmptyState(icon: "person.crop.circle.badge.questionmark", title: "Agenten er ikke tilgængelig",
                                    detail: "Vælg en anden agent for at åbne dens chat eller computer.",
                                    actionTitle: "Vælg agent") { agentListExpanded = true }
                } else {
                    FadedCard {
                        VStack(alignment: .leading, spacing: 12) {
                            FadedSectionHeader("Ingen agenter", detail: "Opret en agent, og vælg, hvad den skal hjælpe dig med.")
                            FadedPrimaryButton("Opret en agent", icon: "person.badge.plus") { showBuilder = true }
                        }
                    }
                }
                if agentListExpanded && agentQuery.isEmpty && (!bots.isEmpty || !remoteAgents.isEmpty) {
                    agentSelector(bots: bots, remoteAgents: remoteAgents, selectedBot: selected?.id, selectedRemote: remoteSelection?.id)
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.22), value: agentListExpanded)
    }

    private func localAgentActions(_ bot: VillageBot) -> some View {
        VStack(alignment: .leading, spacing: FadedSpacing.edge) {
            HStack(alignment: .center, spacing: FadedSpacing.edge) {
                VillageBotAvatar(bot: bot, size: 60, radius: 30).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(VillageDeskIdentity.title(for: bot, in: renderedBots)).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    if let specialty = bot.specialty, !specialty.isEmpty {
                        Text(specialty).font(.subheadline).foregroundStyle(palette.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !demoVillage, bot.id != VillageBot.lumiID, hubPhase == .active {
                agentWorkOverview(bot).privacySensitive()
            }
            Button { openBotComputer(bot) } label: {
                Label("Åbn computer", systemImage: "laptopcomputer").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(palette.isDark ? Color.black : Color.white)
                    .background(palette.iris, in: RoundedRectangle(cornerRadius: 16))
            }.buttonStyle(.plain)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FadedSpacing.s) { agentUtilities(bot) }
                VStack(alignment: .leading, spacing: FadedSpacing.s) { agentUtilities(bot) }
            }
        }.padding(16).fadedGlassSurface(radius: FadedRadius.hero)
    }

    private func agentWorkOverview(_ bot: VillageBot) -> some View {
        let own = AgentWorkProjection.ordered(phoneAgent.records.filter { $0.owner == bot.id && $0.isSharedExcerpt != true })
        let approvals = own.filter { $0.state == .awaitingApproval && $0.pending != nil }
        let current = own.first { $0.state != .completed && ($0.state != .awaitingApproval || $0.pending == nil) }
        let result = own.first { $0.state == .completed && !$0.answer.isEmpty && $0.deletedResults.isEmpty }
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(approvals.prefix(2)) { job in
                agentWorkLink(job, heading: "Venter på din godkendelse", icon: "hand.raised.fill", tint: palette.warning)
            }
            if let job = current {
                agentWorkLink(job, heading: job.state == .running ? "Arbejder nu" : job.state == .queued ? "I kø" :
                    job.state == .paused ? "På pause" : "Har brug for din hjælp",
                    icon: job.state == .running ? "waveform" : "clock", tint: palette.cyan)
            }
            if let job = result {
                agentWorkLink(job, heading: job.resultsChecked ? "Seneste bekræftede resultat" : "Seneste svar",
                              icon: job.resultsChecked ? "checkmark.seal.fill" : "text.bubble",
                              tint: job.resultsChecked ? palette.green : palette.iris)
            }
            NavigationLink {
                PhoneAgentTasksView(owner: bot.id, api: api)
            } label: {
                HStack {
                    Label("Alle opgaver", systemImage: "list.bullet")
                    Spacer()
                    if !approvals.isEmpty {
                        Text("\(approvals.count) afventer dit ja").foregroundStyle(palette.warning)
                    }
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(palette.cyan)
                .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(MusePress())
        }
        .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.2), value: current?.id)
    }

    private func agentWorkLink(_ job: AgentRecord, heading: String, icon: String, tint: Color) -> some View {
        NavigationLink {
            PhoneAgentTaskDetail(id: job.id, owner: job.owner)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(tint).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(heading).font(.subheadline.bold()).foregroundStyle(tint)
                    Text(job.goal).font(.headline).lineLimit(2).foregroundStyle(palette.text)
                    if job.state == .running, let plan = job.verifiedPlanProgress, plan.total > 0 {
                        ProgressView(value: Double(plan.done), total: Double(plan.total)).tint(tint)
                            .accessibilityLabel("Bekræftede trin")
                            .accessibilityValue("\(plan.done) af \(plan.total)")
                    }
                    Text(job.state == .completed ? job.answer : job.message)
                        .font(.subheadline).foregroundStyle(palette.secondary).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(tint).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading).frame(minHeight: 44).padding(.vertical, 6)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }.buttonStyle(MusePress())
    }

    @ViewBuilder private func agentUtilities(_ bot: VillageBot) -> some View {
        FadedSecondaryButton("Chat", icon: FadedActionSymbol.chat) { villageChatBot = bot }
        FadedSecondaryButton("Profil", icon: "person.crop.circle") { localBot = bot }
    }

    private func agentSelector(bots: [VillageBot], remoteAgents: [V2Hub.Agent], selectedBot: UUID?, selectedRemote: String?) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("Mine agenter")
                ForEach(bots) { bot in
                    agentSelectionRow(VillageDeskIdentity.title(for: bot, in: bots), selected: selectedBot == bot.id,
                                      specialty: bot.specialty) {
                        VillageBotAvatar(bot: bot, size: palette.isDark ? 56 : 46, radius: palette.isDark ? 28 : 13)
                    } action: {
                        basicRemoteAgentID = nil
                        basicBotID = bot.id
                        agentQuery = ""
                    }
                }
                if !remoteAgents.isEmpty {
                    Divider()
                    FadedSectionLabel("På din PC")
                    ForEach(remoteAgents) { agent in
                        agentSelectionRow(agent.name, selected: selectedRemote == agent.id) {
                            Image(systemName: icon(agent.icon)).frame(width: 34, height: 34)
                        } action: {
                            basicBotID = nil
                            basicRemoteAgentID = agent.id
                            agentQuery = ""
                        }
                    }
                }
                Divider()
                FadedSecondaryButton("Administrér agenter", icon: "person.badge.plus") { showBuilder = true }
            }
        }
    }

    private func agentSelectionRow<Avatar: View>(_ title: String, selected: Bool, specialty: String? = nil, @ViewBuilder avatar: () -> Avatar,
                                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: FadedSpacing.m) {
                avatar().accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(palette.isDark ? .headline : .subheadline.weight(.semibold))
                    if palette.isDark, let specialty, !specialty.isEmpty {
                        Text(specialty).font(.subheadline).foregroundStyle(palette.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).accessibilityHidden(true) }
            }
            .padding(.horizontal, FadedSpacing.s).frame(minHeight: palette.isDark ? 68 : 48)
            .background(selected && !palette.isDark ? palette.raised : Color.clear, in: RoundedRectangle(cornerRadius: FadedRadius.medium))
            .overlay(alignment: .leading) {
                if palette.isDark {
                    Capsule().fill(palette.cyan).frame(width: 3, height: 36)
                        .opacity(selected ? 1 : 0).allowsHitTesting(false)
                        .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.18), value: selected)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // Startsiden bundet til hubbens egne indgange (Muse, 22. december
    // 2026): "Gå ind i landsbyen" afslører kortet; en zone bruger samme
    // selectedBuilding + showBuilding som kortets eget bygningstryk;
    // kontoret bruger samme showOffice som "Kontor"-knappen på kortet.
    // Destinationerne ($showBuilding/$showOffice) sidder på stakken
    // ovenfor, så de virker, mens startsiden vises.
    // PRIORITET 2: lukningerne er påkrævede i VillageStartView — ingen
    // tomme standardhandlinger — og denne binding er det eneste
    // kaldested i kopien og binder alle tre. Beboerlisten læser
    // startsiden selv reaktivt fra MigratedAppData.shared.villageBots.
    private var villageStartPage: some View {
        VillageStartView(
            onEnterVillage: { villageEntered = true },
            onOpenZone: openVillageRoom,
            onOpenOffice: {
                showOffice = true
            },
            // 10C (Runde B): beboerrækken åbner præcis denne bot i
            // landsbyen via hubbens eksisterende localBot-ark — samme vej
            // som landsbyens egne profilåbninger. Rumvalget bevares,
            // fordi hverken selectedBuilding eller showOffice røres.
            onOpenBot: { bot in localBot = bot },
            onManageResidents: { showBuilder = true },
            deskCount: villageRosterReady ? officeWorkers.count : nil,
            chronicle: villageRosterReady ? life.chronicle : nil
        )
        .accessibilityAction(.escape) { onBack() }
    }

    private var villageScene: some View {
        villageMap
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { villageControls }
            .overlay(alignment: .bottom) {
                if !demoVillage, !life.paused, !showVillagePanel, let story = life.living.stories.first {
                    VillageMomentButton(story: story) {
                        readVillageHistory = true
                        residentsVisit = VillageCreatorVisit(residentID: story.ids.first)
                    }
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 62)
                }
            }
            .accessibilityAction(.escape) { leaveMap() }
            .accessibilityHidden(showVillagePanel)
            .overlay {
                if showVillagePanel {
                    ZStack(alignment: .bottom) {
                        Color.black.opacity(0.35)
                            .ignoresSafeArea()
                            .onTapGesture { showVillagePanel = false }
                            .accessibilityHidden(true)
                        villagePanel
                            .frame(maxWidth: 640)
                            .background(palette.card, in: RoundedRectangle(cornerRadius: 22))
                            .clipShape(RoundedRectangle(cornerRadius: 22))
                            .padding(.horizontal, 8)
                            .padding(.top, 56)
                            .padding(.bottom, 8)
                            .accessibilityAddTraits(.isModal)
                            .accessibilityAction(.escape) { showVillagePanel = false }
                    }
                    .transition(reduceMotion || calmMotion ? .identity : .opacity)
                }
            }
    }

    private func leaveMap() {
        if showVillagePanel { showVillagePanel = false }
        else if demoVillage { demoVillage = false }
        else if villageEntered { villageEntered = false }
        else { onBack() }
    }

    private var villageControls: some View {
        HStack(spacing: 8) {
            mapControl("Tilbage", icon: "chevron.left", action: leaveMap)
            if demoVillage {
                Text("Demo")
                    .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
                    .padding(.horizontal, 10).frame(height: 32)
                    .fadedGlassSurface(tint: palette.card)
                    .accessibilityLabel("Demo med simulerede beboere")
            }
            Spacer(minLength: 0)
            if !demoVillage, let botStatusNotice {
                mapControl(botStatusNotice, icon: "exclamationmark.triangle.fill") { showVillagePanel = true }
            } else if !demoVillage && phoneAgent.records.contains(where: { $0.state == .running || $0.state == .awaitingApproval }) {
                mapControl("Se aktive iPhone-opgaver", icon: "checklist") { showVillagePanel = true }
            }
            if !demoVillage && villageRosterReady {
                mapControl("Den levende landsby", icon: "person.3.fill") {
                    residentsVisit = VillageCreatorVisit(residentID: nil)
                }
            }
            if life.paused {
                mapControl("Fortsæt landsbylivet", icon: "play.fill", action: toggleVillagePause)
            }
            villageMenu
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
    }

    private func toggleVillagePause() {
        if demoVillage { life.setPaused(!life.paused) }
        else { simulation.setPaused(!villagePause) }
    }

    private var villageMenu: some View {
        Menu {
            if !demoVillage && villageRosterReady {
                Button("Den levende landsby", systemImage: "person.3.fill") {
                    residentsVisit = VillageCreatorVisit(residentID: nil)
                }
            }
            Button("Gaver og landsbybog", systemImage: "gift.fill") {
                creatorVisit = VillageCreatorVisit(residentID: nil)
            }
            Button(life.paused ? "Fortsæt landsbylivet" : "Sæt landsbylivet på pause",
                   systemImage: life.paused ? "play.fill" : "pause.fill",
                   action: toggleVillagePause)
                .accessibilityHint("Ændrer kun landsbylivet. Rigtige opgaver kører videre.")
            Button("Overblik og zoom", systemImage: "list.bullet") { showVillagePanel = true }
            if !demoVillage {
                Button("Kontoret", systemImage: "desktopcomputer") { showOffice = true }
                Button("Haven", systemImage: "leaf.fill") { openVillageRoom(.sleep) }
                Button("Kirkegård", systemImage: "leaf") { showCemetery = true }
                Button("Opgaver", systemImage: "tray.full") { showTasks = true }
                Button("Hverdagsværktøjer", systemImage: "wrench.and.screwdriver") { showEverydayTools = true }
            }
            Section("Visning") {
                Button("Indstillinger", systemImage: "slider.horizontal.3") { showVillageSettings = true }
                Toggle("Filmtilstand", isOn: $cinematic)
                Picker("Landsby", selection: $demoVillage) {
                    Text("Min landsby").tag(false)
                    Text("Demo · simuleret").tag(true)
                }
                .pickerStyle(.inline)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline)
                .frame(width: 44, height: 44)
                .foregroundStyle(palette.text)
                .fadedGlassSurface(tint: palette.card)
        }
        .accessibilityLabel("Landsbymenu")
    }

    private var villagePanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text(demoVillage ? "Demo · simuleret" : "Min landsby")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Luk", systemImage: "xmark") { showVillagePanel = false }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
            }
            .padding(.horizontal, FadedSpacing.edge)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.action) {
                    VillageZoomSlider(zoom: $villageZoom)
                    VillageCreatorBar(life: life) { creatorVisit = VillageCreatorVisit(residentID: nil) }
                    if !demoVillage {
                        VillagePhoneWorkPanel(bots: renderedBots, api: api)
                        if !showOffice && ExperimentalVillageGate.available && experimentalVillageEnabled {
                            ExperimentalVillageView(bots: renderedBots, api: api, work: experimentalWork,
                                                    paused: villagePause, isVisible: villageVisible,
                                                    openProfile: { localBot = $0 }, openWork: onExperimentalAction)
                        }
                        if offline {
                            Label("Forbindelsen til PC’en er afbrudt.", systemImage: "cloud.rain")
                                .font(.subheadline).foregroundStyle(palette.secondary)
                        }
                        villageActivity
                        hubAgents
                    }
                }
                .padding(FadedSpacing.edge)
            }
            .refreshable { if !demoVillage { attempt += 1 } }
        }
    }

    private func loadSavedLife() {
        life.setDemoClock(false)
        guard let roster = try? VillageBot.listRecovering(from: localBotsData) else {
            villageRosterReady = false
            renderedBots = []
            residentsVisit = nil
            life.detachHouseholds()
            life.mergeLocalProfiles([], keepDemoFounders: false)
            return
        }
        renderedBots = roster
        guard !simulation.unreadableSnapshot else {
            villageRosterReady = false
            life.detachHouseholds()
            return
        }
        villageRosterReady = true
        life.mergeLocalProfiles(roster, keepDemoFounders: false)
        let store = simulation
        life.loadHouseholds(store.households) { [weak store] updated, immediate in
            store?.captureHouseholds(updated, immediately: immediate)
        }
        life.useChronicle(simulation.chronicle, births: VillageHistory.shared.births)
        life.applyPhoneTasks(phoneAgent.records)
    }

    private func giveVillageGift(_ gift: VillageChronicle.Gift, _ id: String) -> Bool {
        guard lifeVisible, demoVillage == life.isDemoClock, demoVillage || !villagePause else { return false }
        if !demoVillage {
            guard villageRosterReady, localVillageBots.contains(where: { $0.id.uuidString == id }) else { return false }
            life.updateRoundSix(states: simulation.states, activeJobs: simulation.activeJobs,
                                chatting: simulation.chattingBots, reduceMotion: reduceMotion || calmMotion)
        }
        guard life.grant(gift, to: id) else { return false }
        if !demoVillage { simulation.captureSceneNeeds(life.bots, chronicle: life.chronicle, immediately: true) }
        return true
    }

    private func changeCommunity(_ action: VillageLifeSimulator.CommunityAction, _ place: VillageZoneID) -> Bool {
        guard lifeVisible, demoVillage == life.isDemoClock, demoVillage || (!villagePause && villageRosterReady) else { return false }
        if !demoVillage {
            life.updateRoundSix(states: simulation.states, activeJobs: simulation.activeJobs,
                                chatting: simulation.chattingBots, reduceMotion: reduceMotion || calmMotion)
        }
        guard life.community(action, at: place) else { return false }
        if !demoVillage { simulation.captureSceneNeeds(life.bots, chronicle: life.chronicle, immediately: true) }
        return true
    }

    private func requestVillageRoom(_ place: VillageZoneID) {
        requestedVillageRoom = place
        creatorVisit = nil
    }

    private func openRequestedVillageRoom() {
        defer { requestedVillageRoom = nil }
        guard let requestedVillageRoom, demoVillage == life.isDemoClock else { return }
        openVillageRoom(requestedVillageRoom)
    }

    private func openVillageRoom(_ zone: VillageZoneID) {
        openVillageRoom(zone, project: false)
    }

    private func openVillageRoom(_ zone: VillageZoneID, project: Bool) {
        showVillagePanel = false
        visitingProject = project
        selectedBuilding = zone
        showBuilding = true
    }

    private func resetVillageChronicle() {
        if demoVillage { life.resetDemo() }
        else {
            simulation.resetChronicle()
            life.useChronicle(simulation.chronicle, births: VillageHistory.shared.births)
        }
    }

    private var villageMap: some View {
        let hour = Calendar.current.component(.hour, from: life.virtualClock)
        let night = villageLightMode == "night" || (villageLightMode == "auto" && (hour < 7 || hour >= 22))
        return VillageMapView(zoom: $villageZoom, bots: life.bots, night: night,
                              cinematic: cinematic, reduceMotion: reduceMotion || calmMotion,
                              offline: !demoVillage && (api == nil || offline), banner: life.banner, paused: life.paused,
                              onSelect: openLifeProfile,
                              onSelectBuilding: openVillageRoom,
                              onSelectProject: { openVillageRoom($0, project: true) },
                              onSelectCemetery: { if !demoVillage { showCemetery = true } },
                              onSelectCreator: {
                                  if demoVillage { creatorVisit = VillageCreatorVisit(residentID: nil) }
                                  else { showOffice = true }
                              },
                              demo: demoVillage, chronicle: life.chronicle,
                              onBless: { id in
                                  if life.living.people[id]?.isLocal == true {
                                      residentsVisit = VillageCreatorVisit(residentID: id)
                                  } else {
                                      creatorVisit = VillageCreatorVisit(residentID: id)
                                  }
                              },
                              walkSeconds: life.walkSeconds)
    }

    private func mapControl(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .foregroundStyle(palette.text)
                .fadedGlassSurface(tint: palette.card)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var officeWorkers: [VillageLifeBot] {
        // Households include simulated people without private computers. Only
        // saved profiles count towards the office limit and can open a desk.
        VillageDeskIdentity.workers(life.bots, in: renderedBots)
    }

    private var office: some View {
        VillageOfficeView(bots: officeWorkers, onOpenProfile: openLifeProfile,
                          onOpenComputer: openLifeComputer,
                          onCreateBot: { showBuilder = true },
                          onOpenCemetery: { showCemetery = true },
                          onRetireBot: retireLifeBot)
            .background { FadedBackground(variant: .village) }
            .foregroundStyle(palette.text)
            .toolbarVisibility(.visible, for: .navigationBar)
            .alert("Botten kunne ikke slettes", isPresented: Binding(
                get: { officeError != nil }, set: { if !$0 { officeError = nil } }
            )) {
                Button("OK") { officeError = nil }
            } message: { Text(officeError ?? "") }
            .onAppear { visibleVillageSurfaces.insert("office") }
            .onDisappear { visibleVillageSurfaces.remove("office") }
    }

    private func matchedLocalBot(_ bot: VillageLifeBot) -> VillageBot? {
        guard let id = UUID(uuidString: bot.id) else { return nil }
        return VillageDeskIdentity.profile(id, in: localVillageBots)
    }

    private func retireLifeBot(_ bot: VillageLifeBot) {
        let dataBefore = localBotsData
        guard !demoVillage, !life.isDemoClock, let local = matchedLocalBot(bot),
              let raw = try? JSONDecoder().decode([VillageBot].self, from: dataBefore),
              raw.filter({ $0.id == local.id }).count == 1,
              let data = try? JSONEncoder().encode(VillageCharacterCatalog.resolveRoster(raw).filter { $0.id != local.id }) else {
            officeError = "Profilen eller botlisten kunne ikke læses entydigt. Ingen bots blev slettet."
            return
        }
        do {
            try MigratedAppData.shared.saveVillageBots(data)
            VillageHistory.shared.retired(local)
            officeError = nil
        } catch {
            AppDiagnostics.record(error)
            officeError = "Ændringen kunne ikke gemmes på telefonen. Prøv igen."
        }
    }

    private func openLifeComputer(_ bot: VillageLifeBot) {
        guard !demoVillage, !life.isDemoClock, !bot.isVillageOnly else {
            botStatusNotice = "Figuren har intet privat arbejdsrum. Vælg en gemt bot i Min landsby."
            return
        }
        if let local = matchedLocalBot(bot) { openBotComputer(local) }
        else { botStatusNotice = "Figuren er ikke knyttet til en gemt bot. Intet andet arbejdsrum blev åbnet." }
    }

    private func openLifeProfile(_ bot: VillageLifeBot) {
        if demoVillage { inspectedLifeBot = bot; return }
        if bot.isVillageOnly {
            residentsVisit = VillageCreatorVisit(residentID: bot.id)
            return
        }
        if let local = matchedLocalBot(bot) { localBot = local }
        else if let agent = snapshot?.agents.first(where: { $0.id == bot.linkedAgentID }) { details = agent }
        else { inspectedLifeBot = bot }
    }

    private func lifeBotInspector(_ bot: VillageLifeBot) -> some View {
        NavigationStack {
            List {
                Section("Status") {
                    LabeledContent("Aktuel opgave", value: bot.poseLabel)
                    LabeledContent("Rum", value: (bot.destinationZoneID ?? bot.zoneID).title)
                    LabeledContent("Status opdateret", value: bot.updatedAt.formatted(date: .omitted, time: .shortened))
                    // 10F: årsagen bag statusen vises med det samme, fra
                    // bottens egne felter — taleanledning, ventende
                    // telefonopgave eller medbragt deling. Ingen gæt.
                    if let speech = VillageCopy.speech(bot.speechHint) {
                        LabeledContent("Årsag", value: speech)
                    }
                    if let phoneLabel = bot.phoneTaskLabel {
                        LabeledContent("Telefonopgave", value: phoneLabel)
                    }
                    if bot.pcJobQueued {
                        LabeledContent("Årsag", value: "En PC-opgave venter i køen")
                    }
                }.museRowSurface()
                Section("Overdragelse") {
                    // 10D: forhåndsvisningen viser præcis, hvad der deles
                    // (aktuel opgave, rum og evt. medbragt fil/klip), og
                    // hvem der modtager det — før noget deles. Selve
                    // delingen sker fortsat på bottens computer, hvor
                    // filen vælges; her sendes intet.
                    LabeledContent("Aktuel opgave", value: bot.poseLabel)
                    LabeledContent("Fra rum", value: bot.zoneID.title)
                    if let carrying = bot.carrying {
                        LabeledContent("Tidligere aktivitet", value: carrying.label)
                    }
                    Picker("Modtager", selection: $handoverRecipientID) {
                        Text("Vælg modtager").tag(String?.none)
                        ForEach(life.bots.filter { $0.id != bot.id }) { other in
                            Text(other.displayName).tag(String?.some(other.id))
                        }
                    }
                    if let recipientID = handoverRecipientID,
                       let recipient = life.bots.first(where: { $0.id == recipientID }) {
                        // Selvgennemgang S10 (tekstvarianten): den
                        // tidligere tekst lovede en konkret deling til
                        // den valgte modtager, men knappen sender intet
                        // videre — den åbner kun bottens computer. Teksten
                        // siger nu præcis det.
                        Text("Du har valgt \(recipient.displayName) som modtager. Vælg en fil på bottens computer og bekræft modtageren, før en kopi deles.")
                            .font(.footnote).foregroundStyle(palette.secondary)
                        if let local = matchedLocalBot(bot) {
                            Button("Åbn bottens computer") {
                                inspectedLifeBot = nil
                                let context = [recipient.displayName, bot.poseLabel, bot.carrying?.label].compactMap { $0 }.joined(separator: " · ")
                                openBotComputer(local, preview: context, target: matchedLocalBot(recipient)?.id)
                            }
                            .frame(minHeight: 44)
                        }
                    } else {
                        Text("Vælg en modtager for at se forhåndsvisningen. Intet deles, før du selv gennemfører det på bottens computer.")
                            .font(.footnote).foregroundStyle(palette.secondary)
                    }
                }.museRowSurface()
            }.musePageSurface()
            .navigationTitle(bot.displayName)
            .toolbar { Button("Luk") { inspectedLifeBot = nil } }
        }
    }

    private var villageActivity: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                FadedSectionLabel("Aktivitet i landsbyen")
                Toggle("Sæt dagsrytmen på pause", isOn: Binding(
                    get: { simulation.isPaused }, set: { simulation.setPaused($0) }
                )).tint(palette.lime)
                if villagePause {
                    FadedDetailText("Botternes dagsrytme og behov står stille. PC-opgaver kører videre.")
                }
                if let botStatusNotice {
                    FadedDetailText(botStatusNotice)
                }
                // 10E: ét tryk filtrerer til agenter, der venter på dig —
                // ingen ny menu, filteret bor i selve aktivitetskortet.
                Toggle("Vis kun agenter, der venter på mig", isOn: $villageWaitingOnly)
                    .font(.subheadline)
                villageBotRows
                FadedSecondaryButton("Mine bots", icon: "person.2") { showBuilder = true }
            }
        }
    }

    /// 10E: sand, når botten reelt venter på brugeren — enten med en
    /// PC-opgave i kø eller med en iPhone-opgave, der afventer godkendelse.
    /// Kun eksisterende tilstande bruges; der gættes ingen ventestatus.
    private func villageBotWaitsForUser(_ bot: VillageBot) -> Bool {
        if residentActivity(bot.id) == .queued { return true }
        return phoneAgent.records.contains {
            $0.owner == bot.id && $0.state == .awaitingApproval
        }
    }

    /// 10B: tre adskilte tilstande med hver sin tekst — aktuel opgave fra
    /// simulatorens poseLabel, sidst opdateret fra VillageLifeBot.updatedAt,
    /// og en udtrykkelig "Status ukendt", når der ingen levende data er.
    /// Der vises aldrig en opfundet aktivitet for en bot uden livsdata.
    private func villageLifeStatusLine(for bot: VillageBot) -> String {
        guard let lifeBot = life.bots.first(where: { $0.id == bot.id.uuidString }) else {
            return "Status ukendt · Ingen levende data for denne agent endnu"
        }
        return "\(lifeBot.poseLabel) · Status opdateret \(lifeBot.updatedAt.formatted(date: .omitted, time: .shortened))"
    }

    @ViewBuilder private var villageBotRows: some View {
        if renderedBots.isEmpty {
            Text("Opret en bot under Mine bots, så kan du følge dens hverdag her.")
                .font(.subheadline).foregroundStyle(palette.secondary)
        }
        let visibleBots = villageWaitingOnly ? renderedBots.filter(villageBotWaitsForUser) : renderedBots
        if villageWaitingOnly && visibleBots.isEmpty {
            Text("Ingen agenter venter på dig lige nu.")
                .font(.subheadline).foregroundStyle(palette.secondary)
        }
        ForEach(visibleBots) { bot in
            let activity = residentActivity(bot.id)
            let state = simulation.states[bot.id]
            Divider().overlay(palette.border)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    VillageBotAvatar(bot: bot, size: 44, radius: FadedRadius.small)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(VillageDeskIdentity.title(for: bot, in: renderedBots)).font(FadedTypography.section)
                        // Ekstra friktion (Runde B, område 10): selve
                        // statuslinjen er trykbar og går direkte til den
                        // præcise opgave på bottens computer — årsag og
                        // opgave nås uden først at åbne en menu (10F).
                        Button { openBotComputer(bot) } label: {
                            Label(activity.title, systemImage: activity.symbol)
                                .font(.subheadline).foregroundStyle(palette.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Se opgaven for \(bot.name): \(activity.title)")
                        Text(villageLifeStatusLine(for: bot))
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }
                if let state {
                    villageNeeds(state)
                }
                ViewThatFits(in: .horizontal) {
                    HStack { villageBotActions(bot) }
                    VStack(alignment: .leading) { villageBotActions(bot) }
                }
            }
        }
    }

    private func villageNeeds(_ state: BotSimulationState) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(state.mood.title, systemImage: state.mood.symbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(state.mood.tint(palette))
                .accessibilityLabel("Humør: \(state.mood.title)")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { villageNeedValues(state) }
                VStack(alignment: .leading, spacing: 4) { villageNeedValues(state) }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(palette.secondary)
        }
    }

    @ViewBuilder private func villageNeedValues(_ state: BotSimulationState) -> some View {
        Text("Energi \(state.energyDisplay) %")
        Text("Socialt \(state.socialDisplay) %")
        Text("Arbejdsglæde \(state.workJoyDisplay) %")
    }

    func residentActivity(_ id: UUID) -> PixelOfficeWorker.Status {
        if simulation.activeJobs[id] == .running { return .working }
        if simulation.chattingBots.contains(id) { return .chatting }
        if simulation.activeJobs[id] == .queued { return .queued }
        guard let state = simulation.states[id] else { return .loading }
        switch state.currentActivity {
        case .working, .idle: return .ready
        case .resting: return .resting
        case .sleeping: return .sleeping
        }
    }

    private func followBotActivity(_ request: BotActivityRequest) async {
        guard !showingVillageDemo else { return }
        if observedBotTarget != request.targetID {
            observedBotTarget = request.targetID
            simulation.clearActiveJobs()
            botStatusNotice = nil
        }
        guard request.visible, let target = request.targetID, let api, !request.ids.isEmpty else { return }
        let ids = Set(request.ids)
        var delay = 5
        while !Task.isCancelled && observedBotTarget == target {
            do {
                let activity = try await api.villageBotActivity(ids: request.ids)
                try Task.checkCancellation()
                guard observedBotTarget == target else { return }
                for bot in activity.bots where ids.contains(bot.id) {
                    simulation.ingestJobs(bot.jobs, for: bot.id, targetID: target)
                    life.observeJobs(bot.jobs, botID: bot.id, targetID: target)
                }
                let reported = Set(activity.bots.map(\.id))
                for id in ids.subtracting(reported) {
                    simulation.ingestJobs([], for: id, targetID: target)
                    life.observeJobs([], botID: id, targetID: target)
                }
                botStatusNotice = nil
                delay = 5
            } catch {
                guard !Task.isCancelled, observedBotTarget == target else { return }
                if case .http(404, _)? = error as? APIError {
                    simulation.clearActiveJobs()
                    botStatusNotice = "Opdatér FadedAI på PC’en for at se opgaver her."
                    return
                }
                simulation.clearActiveJobs()
                botStatusNotice = "Status for PC-opgaver er utilgængelig lige nu."
                delay = min(30, delay * 2)
            }
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return }
        }
    }

    @ViewBuilder private func villageBotActions(_ bot: VillageBot) -> some View {
        FadedSecondaryButton("Computer", icon: "desktopcomputer") { openBotComputer(bot) }
            .accessibilityLabel("Åbn computer for \(bot.name)")
        FadedSecondaryButton("Profil", icon: "person.crop.circle") { localBot = bot }
            .accessibilityLabel("Åbn profil for \(bot.name)")
        FadedSecondaryButton("Chat", icon: FadedActionSymbol.chat) { villageChatBot = bot }
            .accessibilityLabel("Chat med \(bot.name)")
    }

    @ViewBuilder private var hubAgents: some View {
        FadedSectionHeader("PC-agenter")
        if api == nil {
            FadedEmptyState(icon: "desktopcomputer", title: "Ingen PC-forbindelse",
                            detail: "Åbn Forbindelser på Hjem for at se PC’ens agenter.",
                            actionTitle: "Gå til Hjem", action: onBack)
        } else if hasCurrentRemote, let failure, snapshot == nil {
            RetryNotice(message: failure) { attempt += 1 }
        } else if let snapshot {
            if let failure { RetryNotice(message: failure) { attempt += 1 } }
            missionHUD(snapshot.summary)
            if !snapshot.rooms.isEmpty {
                Picker("Rum", selection: $selectedRoom) {
                    ForEach(snapshot.rooms) { room in Text(room.name).tag(room.id) }
                }.frame(minHeight: 48)
            }
            let agents = snapshot.rooms.isEmpty ? snapshot.agents : snapshot.agents.filter { $0.room_id == selectedRoom }
            if agents.isEmpty {
                FadedEmptyState(icon: "person.2", title: "Ingen agenter her",
                                detail: snapshot.rooms.count > 1 ? "Vælg et andet rum, eller opdatér listen." : "Opdatér listen for at se nye agenter.",
                                actionTitle: "Opdatér agenter") { attempt += 1 }
            }
            ForEach(agents) { agent in
                agentCard(agent)
            }
            FadedSecondaryButton("Bedrifter", icon: "trophy") { achievements = true }
        } else {
            LoadingSkeleton(label: "Henter agenter…")
        }
    }

    private var botLibrary: some View {
        VillageBotLibrary(api: api, studioUnlocked: $studioUnlocked,
                          onPrivateSessionEnded: onPrivateSessionEnded, onBack: { showBuilder = false })
    }

    private func botProfile(_ bot: VillageBot) -> some View {
        NavigationStack {
            VillageBotProfile(botID: bot.id, api: api, studioUnlocked: $studioUnlocked,
                              onPrivateSessionEnded: onPrivateSessionEnded, onFileShared: recordFileShare)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Tilbage", systemImage: "chevron.left") { localBot = nil }
                    }
                }
        }
    }

    func openBotComputer(_ bot: VillageBot) { openBotComputer(bot, preview: nil) }

    private func openBotComputer(_ bot: VillageBot, preview: String?, target: UUID? = nil) {
        guard !showingVillageDemo, let saved = VillageDeskIdentity.profile(bot.id, in: localVillageBots) else {
            botStatusNotice = "Botten er ikke tilgængelig. Intet andet arbejdsrum blev åbnet."
            return
        }
        handoverTarget = target
        handoverPreview = preview
        computerBot = saved
    }

    private func botComputer(_ bot: VillageBot) -> some View {
        NavigationStack {
            let roster = localVillageBots
            Group {
                if !showingVillageDemo, let saved = VillageDeskIdentity.profile(bot.id, in: roster) {
                    BotComputerView(bot: saved, roster: roster, api: api, suggestedRecipient: handoverTarget, transferSummary: handoverPreview, clearTransfer: { handoverPreview = nil; handoverTarget = nil }, onFileShared: recordFileShare)
                } else {
                    ContentUnavailableView("Botten er ikke tilgængelig", systemImage: "lock")
                }
            }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Tilbage", systemImage: "chevron.left") { computerBot = nil }
                    }
                }
        }
    }

    private func recordFileShare(_ source: UUID, _ recipient: UUID, _ copyID: UUID) {
        guard let target = api?.queueTargetID else { return }
        life.recordFileShare(source: source, recipient: recipient, copyID: copyID, targetID: target)
    }

    private func missionHUD(_ summary: V2Hub.Summary) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 8) {
                FadedSectionLabel("Status på PC’en")
                Label("Aktive agenter · \(summary.active_agents)", systemImage: "person.2")
                Label("Aktive jobs · \(summary.active_jobs)", systemImage: "film")
                Label("XP i alt · \(summary.total_xp)", systemImage: "bolt")
                Label("Streak · \(summary.streak_days) dage", systemImage: "flame")
            }
        }
    }

    private func agentCard(_ agent: V2Hub.Agent) -> some View {
        let state = offline ? V2Hub.Agent.Status.offline : agent.status
        let accent = agentAccent(state)
        let ratio = Double(agent.xp_in_level) / Double(max(1, agent.xp_for_next_level))
        let quests = agent.recent_quests.sorted { $0.updated_at > $1.updated_at }
        return FadedCard(accent: accent) {
            VStack(alignment: .leading, spacing: 10) {
                Label(agent.name, systemImage: icon(agent.icon)).font(FadedTypography.section)
                    .accessibilityAddTraits(.isHeader)
                Text(status(state)).font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.isDark ? accent : palette.text)
                Text("Niveau \(agent.level) · \(agent.xp_in_level) / \(agent.xp_for_next_level) XP")
                    .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                FadedProgress(value: ratio).accessibilityLabel("XP til næste niveau")
                if !quests.isEmpty {
                    FadedSectionLabel("Seneste opgaver")
                    ForEach(quests.prefix(3)) { quest in
                        Text(quest.title + (offline ? " · Sidst set · " : " · ") + questStatus(quest.state)).font(.subheadline).privacySensitive()
                    }
                }
                if palette.isDark {
                    Divider()
                    Button { details = agent } label: {
                        HStack {
                            MuseControlLabel(title: "Historik og hukommelse", icon: "brain")
                            Image(systemName: "chevron.right").foregroundStyle(palette.cyan)
                        }.contentShape(Rectangle())
                    }.buttonStyle(MusePress()).accessibilityLabel("Historik og hukommelse for \(agent.name)")
                } else {
                    FadedSecondaryButton("Historik og hukommelse", icon: "clock.arrow.circlepath") { details = agent }
                        .accessibilityLabel("Historik og hukommelse for \(agent.name)")
                }
            }
        }
    }

    private func agentAccent(_ state: V2Hub.Agent.Status) -> Color {
        switch state {
        case .working: palette.cyan
        case .thinking: palette.purple
        case .ready: palette.green
        case .offline: palette.muted
        }
    }

    private func agentDetails(_ agent: V2Hub.Agent) -> some View {
        let history = detailAgentID == agent.id ? self.history : []
        let memory = detailAgentID == agent.id ? self.memory : []
        let loading = detailAgentID != agent.id || detailsLoading
        return NavigationStack {
            List {
                if loading { LoadingSkeleton(label: "Henter agentdetaljer…").museRowSurface() }
                if detailAgentID == agent.id, let detailError {
                    RetryNotice(message: detailError) { Task { await loadDetails(agent.id) } }.museRowSurface()
                }
                Section("Status") {
                    let current = offline ? V2Hub.Agent.Status.offline : agent.status
                    HStack {
                        Circle().fill(agentAccent(current)).frame(width: 10, height: 10).accessibilityHidden(true)
                        Text(status(current)).font(.headline)
                        Spacer()
                        Text("\(agent.xp) XP").font(.subheadline.monospacedDigit())
                    }.accessibilityElement(children: .combine)
                }.museRowSurface()
                Section("Historik") {
                    if history.isEmpty && !loading { Text("Ingen historik at vise.") }
                    ForEach(history) { item in
                        VStack(alignment: .leading) {
                            Text(item.title).font(.headline)
                            Label(item.at.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                                .font(.caption).foregroundStyle(palette.secondary)
                            if let summary = item.summary { Text(summary) }
                        }
                    }
                }.museRowSurface()
                Section("Værktøjskald") {
                    let tools = history.filter { $0.kind == "tool_call" }
                    if tools.isEmpty && !loading { Text("Ingen værktøjskald at vise.") }
                    ForEach(tools) { item in Text(item.tool_name ?? item.title) }
                }.museRowSurface()
                Section("Hukommelse") {
                    if memory.isEmpty && !loading { Text("Ingen hukommelse at vise.") }
                    ForEach(memory) { item in
                        VStack(alignment: .leading) {
                            Text(item.title).font(.headline)
                            Text(item.summary)
                        }
                    }
                }.museRowSurface()
            }.musePageSurface().navigationTitle(agent.name)
                .toolbar { Button("Luk") { details = nil } }
                .task(id: agent.id) { await loadDetails(agent.id) }
        }
    }

    private var achievementPage: some View {
        NavigationStack {
            List {
                if badgesLoading { LoadingSkeleton(label: "Henter bedrifter…").museRowSurface() }
                if let badgeError { RetryNotice(message: badgeError) { Task { await loadBadges() } }.museRowSurface() }
                if badges.isEmpty && !badgesLoading && badgeError == nil { Text("Ingen bedrifter endnu.").museRowSurface() }
                ForEach(badges) { item in
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.headline)
                            Text(item.description)
                            Text(item.earned_at == nil ? "\(item.current) / \(item.target) · Låst" : "Optjent")
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: icon(item.icon))
                            .foregroundStyle(item.earned_at == nil ? Color.secondary : Color.orange)
                    }.frame(minHeight: 56).museRowSurface()
                }
            }.musePageSurface().navigationTitle("Bedrifter")
                .toolbar { Button("Luk") { achievements = false } }
                .task { await loadBadges() }
        }
    }

    private func followHub() async {
        failure = nil
        guard let api else { failure = "Forbind til din PC i Indstillinger."; return }
        let target = api.queueTargetID
        var delay = 2
        while !Task.isCancelled && remoteTarget == target {
            do {
                let initial = try await api.v2Hub()
                try Task.checkCancellation()
                guard remoteTarget == target else { return }
                apply(initial)
                failure = nil
                delay = 2
                try await api.v2HubEvents(after: initial.revision) { event in
                    guard !Task.isCancelled, let updated = try? await api.v2Hub() else { return }
                    await MainActor.run {
                        if !Task.isCancelled, remoteTarget == target,
                           event.type == .resync_required || updated.revision >= (snapshot?.revision ?? 0) {
                            apply(updated)
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled, remoteTarget == target else { return }
                AppDiagnostics.record(error)
                if let networkError = error as? URLError {
                    offline = [.notConnectedToInternet, .cannotConnectToHost, .networkConnectionLost,
                               .timedOut, .cannotFindHost].contains(networkError.code)
                    if offline { life.setPCOffline(true) }
                }
                failure = "Kunne ikke hente Agent-Hub. Tjek forbindelsen til PC’en."
            }
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { AppDiagnostics.record(error); return }
            delay = min(delay * 2, 30)
        }
    }

    private func resetRemoteIfNeeded() {
        let target = api?.queueTargetID
        guard remoteTarget != target else { return }
        remoteTarget = target
        storedSnapshot = nil
        life.resetPCProjection()
        offline = target == nil
        failure = nil
        details = nil
        achievements = false
        detailAgentID = nil
        detailRequest = nil
        badgeRequest = nil
        history = []
        memory = []
        badges = []
        detailError = nil
        badgeError = nil
        detailsLoading = false
        badgesLoading = false
    }

    private func apply(_ value: V2Hub) {
        if let snapshot {
            let previous = Set(snapshot.agents.flatMap(\.recent_quests).filter { $0.state == .completed }.map(\.id))
            let next = Set(value.agents.flatMap(\.recent_quests).filter { $0.state == .completed }.map(\.id))
            if !next.subtracting(previous).isEmpty { completions += 1 }
        }
        offline = false
        life.setPCOffline(false)
        storedSnapshot = value
        if !value.rooms.contains(where: { $0.id == selectedRoom }) {
            selectedRoom = value.rooms.first?.id ?? ""
        }
    }

    private func loadDetails(_ id: String) async {
        guard let api, hasCurrentRemote, details?.id == id else { return }
        let target = api.queueTargetID
        let request = UUID()
        detailAgentID = id
        detailRequest = request
        history = []; memory = []; detailError = nil; detailsLoading = true
        defer { if detailRequest == request { detailsLoading = false } }
        do {
            async let historyPage = api.v2History(agentID: id)
            async let memoryPage = api.v2Memory(agentID: id)
            let (h, m) = try await (historyPage, memoryPage)
            try Task.checkCancellation()
            guard remoteTarget == target, detailRequest == request, details?.id == id else { return }
            history = h.items; memory = m.items
        } catch {
            AppDiagnostics.record(error)
            if !Task.isCancelled, remoteTarget == target, detailRequest == request, details?.id == id {
                detailError = "Kunne ikke hente agentens detaljer."
            }
        }
    }

    private func loadBadges() async {
        guard let api, hasCurrentRemote else { return }
        let target = api.queueTargetID
        let request = UUID()
        badgeRequest = request
        badgeError = nil; badgesLoading = true
        defer { if badgeRequest == request { badgesLoading = false } }
        do {
            let items = try await api.v2Achievements().items
            try Task.checkCancellation()
            guard remoteTarget == target, badgeRequest == request, achievements else { return }
            badges = items
        } catch {
            AppDiagnostics.record(error)
            if !Task.isCancelled, remoteTarget == target, badgeRequest == request, achievements {
                badgeError = "Kunne ikke hente bedrifter."
            }
        }
    }

    func icon(_ value: String) -> String {
        value == "search" ? "magnifyingglass" : value
    }

    func status(_ value: V2Hub.Agent.Status) -> String {
        switch value {
        case .working: "Arbejder"
        case .thinking: "Tænker"
        case .ready: "Klar"
        case .offline: "Offline"
        }
    }

    private func questStatus(_ value: V2Hub.Quest.State) -> String {
        switch value {
        case .queued: "I kø"
        case .running: "I gang"
        case .completed: "Færdig"
        case .failed: "Fejlede"
        }
    }
}

/// A short invitation to the story, leaving the map free of a permanent news panel.
@MainActor private struct VillageMomentButton: View {
    let story: LivingVillage.Story
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var visible = false

    var body: some View {
        ZStack {
            if visible {
                Button(action: open) {
                    HStack(spacing: 9) {
                        Image(systemName: story.symbol).foregroundStyle(.yellow)
                        Text(story.text).font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.leading).lineLimit(3)
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 18))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(story.text)
                .accessibilityHint("Åbn landsbyens historie")
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .task(id: story.id) {
            let time = (voiceOver ? 18.0 : 7.0) - Date().timeIntervalSince(story.date)
            guard time > 0, time <= 18 else { visible = false; return }
            visible = true
            do { try await Task.sleep(for: .seconds(time)) } catch { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { visible = false }
        }
    }
}
