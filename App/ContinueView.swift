import CastBrowserFeature
import PhoneAgentCore
import SwiftUI
import UIKit

/// Reuse the studio cache. A missing file never gets another project's picture.
private struct DeskCover: View {
    let file: URL
    var height: CGFloat = 100
    @State private var bitmap: UIImage?
    var body: some View {
        Group {
            if let bitmap {
                MuseThumbnail(image: Image(uiImage: bitmap), height: height, radius: 11)
            } else {
                Image(systemName: "folder").frame(maxWidth: .infinity, minHeight: height)
            }
        }
        .accessibilityHidden(true)
        .task(id: file) {
            bitmap = nil
            let cached = await StudioGalleryThumbnailCache.shared.image(for: file, in: StudioImageFiles.library)
            guard !Task.isCancelled else { return }
            bitmap = cached.map { UIImage(cgImage: $0) }
        }
    }
}

private struct WorkSticker: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for i in 0..<32 {
            let angle = CGFloat(i) * .pi / 16
            let radius: CGFloat = i.isMultiple(of: 2) ? 0.5 : 0.405
            let point = CGPoint(x: rect.midX + cos(angle) * radius * rect.width,
                                y: rect.midY + sin(angle) * radius * rect.height)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

@MainActor struct FadedContinueView: View {
    let api: LiveAPI?
    let open: (EveningPlan.Kind) -> Void
    let onBack: () -> Void
    @Environment(\.fadedPalette) private var palette
    private let player = MusicPlayer.shared
    @ObservedObject private var library = MusicLibrary.shared
    @ObservedObject private var arcade = ArcadeLibrary.shared
    @ObservedObject private var clips = GamingClipLibrary.shared
    @State private var bots: [VillageBot] = []
    @State private var turns: [PrivateChatTurn] = []
    @State private var projects: [FadedProject] = []
    @State private var pages: [CastLibraryBridge.Item] = []
    @State private var chat: VillageBot?
    @State private var workspace: VillageBot?
    @State private var pendingChat: VillageBot?
    @State private var attachment: AgentShareAttachment?
    @State private var project: FadedProject?
    @State private var notice: String?
    @State private var actionIssue: String?
    @State private var cast = CastLibraryBridge.nowPlaying
    @State private var journeys: [UUID: AgentTaskJourney] = [:]
    @State private var journeyBot: VillageBot?
    @State private var creativeProjects: [CreativeProject] = []
    private struct ProjectCover: Identifiable {
        let project: CreativeProject
        let file: URL
        var id: UUID { project.id }
    }
    @State private var projectCovers: [ProjectCover] = []
    @State private var creative: CreativeProject?
    @State private var trackedCases: [UUID: [CaseTracker]] = [:]
    @State private var caseBot: VillageBot?
    private enum DeskSection: String, CaseIterable {
        case tasks = "Overblik", active = "Aktive", running = "Kører", waiting = "Venter"
        case outbox = "Udbakke", complete = "Færdige", people = "Mine AI’er", files = "Filer"

        func includes(_ group: DeskWorkItem.Group) -> Bool {
            switch self {
            case .tasks: true
            case .active: group != .done
            case .running: group == .working
            case .waiting: group != .working && group != .done
            case .complete: group == .done
            case .outbox, .people, .files: false
            }
        }

        var emptyTitle: String {
            switch self {
            case .active: "Ingen aktive opgaver"
            case .running: "Ingen opgaver kører nu"
            case .waiting: "Ingen opgaver venter"
            case .complete: "Ingen færdige opgaver"
            case .outbox: "Ingen opgaver i udbakken"
            default: "Ingen opgaver"
            }
        }
    }
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var journal = PhoneAgentCoordinator.shared
    @AppStorage(PhoneResultPin.key) private var pinnedResults = "{}"
    @State private var plannerBot: VillageBot?
    @State private var section = DeskSection.tasks
    @Environment(\.colorSchemeContrast) private var deskContrast
    @State private var deskHistory: [DeskSection] = []
    @State private var selectedWork: DeskWorkItem?
    @State private var selectedFile: DeskFileInfo?
    @State private var index = DeskWorkspaceIndex()
    @State private var indexRevision = UUID()
    @State private var showAllDone = false
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    private var progressAnimation: Animation? {
        reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.24)
    }
    @State private var showAllRows = false
    @State private var outboxOrigins: [PCChatOutbox.TaskOrigin] = []
    @State private var outboxTarget: String?
    @State private var outboxUnreadable = false
    // Plan 5 (05A/05B/05F): film-genoptagelse, Fortsæt-kø og lokalt skjulte
    // Fortsæt-poster på denne skærm.
    @State private var filmResumePoint: PhoneFilmResume.Point?
    @State private var resumePageKey: String?
    @State private var filmQueue: [String] = []
    @State private var hiddenContinue: Set<String> = []
    @State private var lastHiddenContinue: (id: String, title: String)?
    @State private var showSearch = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var owners: [UUID: String] {
        var values = [ChatView.mainPreferenceOwnerID: "FadedAI"]
        for bot in bots where bot.id != VillageBot.lumiID { values[bot.id] = bot.name }
        return values
    }
    private func matches(_ text: String) -> Bool { term.isEmpty || text.localizedCaseInsensitiveContains(term) }
    private var allWork: [DeskWorkItem] {
        let cases = trackedCases.values.flatMap { $0 }.map { DeskWorkItem($0) }
        let tasks = journal.records.filter { $0.isSharedExcerpt != true || $0.isTeamSummary == true }.map { DeskWorkItem($0) }
        return DeskWorkItem.visible(tasks + cases + index.tasks, owners: owners, excluding: VillageBot.lumiID, query: term)
    }
    var body: some View {
        NavigationStack {
            AnyView(deskContent)
                .navigationTitle("Arbejde")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
                .privacySensitive()
                .opacity(phase == .active ? 1 : 0).accessibilityHidden(phase != .active)
                .onAppear { refresh() }
                .onChange(of: api?.queueTargetID) { reloadOutbox() }
                .onReceive(NotificationCenter.default.publisher(for: PCChatOutbox.didChange)) { _ in reloadOutbox() }
                .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                    if phase == .active { refresh() }
                }
                .refreshable { refresh() }
                .onChange(of: phase) { _, value in if value == .active { refresh() } }
                .onReceive(NotificationCenter.default.publisher(for: AgentWorkspaceRunner.changed)) { _ in
                    indexRevision = UUID()
                }
                .alert("Arbejdet er bevaret", isPresented: Binding(
                    get: { actionIssue != nil && selectedWork == nil && caseBot == nil },
                    set: { if !$0 { actionIssue = nil } }
                )) { Button("OK") { actionIssue = nil } } message: { Text(actionIssue ?? "") }
                .task(id: indexRevision) { await updateFileIndex() }
                .sheet(item: $selectedWork, onDismiss: refresh) { work in
                    workDestination(work)
                }
                .sheet(item: $selectedFile, onDismiss: refresh) { entry in
                    NavigationStack {
                        DeskFileDestination(entry: entry)
                            .toolbar { Button("Luk") { selectedFile = nil } }
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { FadedBackground(variant: .agents) }
        .background { legacyPresentations }
    }

    private func updateFileIndex() async {
        let ids = Set(owners.keys)
        let revision = indexRevision
        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        guard phase == .active else { return }
        var running: [UUID: UUID] = [:]
        for id in ids { running[id] = AgentWorkspaceRunner.activeJob(for: id) }
        let currentRuns = running
        let browsing = AgentBrowserSession.activeJobIDs
        let snapshot = await Task.detached(priority: .utility) {
            DeskWorkspaceIndex.read(ids, running: currentRuns, browsing: browsing)
        }.value
        guard !Task.isCancelled, indexRevision == revision, ids == Set(owners.keys) else { return }
        index = snapshot
    }

    private var legacyPresentations: some View {
        Color.clear.frame(width: 0, height: 0)
                .onReceive(NotificationCenter.default.publisher(for: CastLibraryBridge.playbackChanged)) { _ in
                    cast = CastLibraryBridge.nowPlaying
                    // Plan 5 (05A): gem bekræftet genoptagelsespunkt også
                    // her på den egentlige Fortsæt-flade, ikke kun i filmvennen.
                    if let playing = CastLibraryBridge.nowPlaying {
                        PhoneFilmResume.remember(.init(filmID: playing.resumeID, title: playing.title,
                            episodeID: playing.episodeID, playerID: playing.route, position: playing.position,
                            confirmed: true, updated: .now))
                    } else {
                        refreshFilms()
                    }
                }
                .sheet(item: $plannerBot, onDismiss: refresh) { bot in DayPlanView(bot: bot) }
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
                .sheet(item: $journeyBot, onDismiss: refresh) { bot in
                    AgentTaskJourneyView(bot: bot, model: UserDefaults.standard.string(forKey: PhoneModels.agentModelKey(bot.id)) ?? "apple", api: api) { receipt, _ in
                        do {
                            guard let journey = try AgentTaskJourney.Store(botID: bot.id).load(), journey.readyForChat else { return }
                            var turn = PrivateChatTurn(prompt: journey.goal, reply: receipt, source: "iPhone", botID: bot.id)
                            turn.id = journey.id; turn.agentAction = .init(kind: .workflow("Retur og opfølgning"), receipt: receipt)
                            try MigratedAppData.shared.saveRegularStudioTurns(MigratedAppData.shared.regularStudioTurns().filter { $0.id != turn.id || $0.botID != bot.id } + [turn])
                        } catch { notice = "Resultatet kunne ikke gemmes i chatten. Sagen er stadig gemt." }
                    }
                }
                .sheet(item: $creative, onDismiss: refresh) { item in
                    let bot = bots.first { $0.id == item.botID } ?? VillageBot(id: item.botID, name: "Tidligere agent")
                    CreativeProjectView(bot: bot, model: UserDefaults.standard.string(forKey: PhoneModels.agentModelKey(bot.id)) ?? "apple", initial: item)
                }
                .sheet(item: $caseBot, onDismiss: refresh) { bot in
                    CaseTrackerView(bot: bot, api: api, model: PhoneModels.readyTextModel(for: bot.id)) { text in
                        saveCaseResult(text, for: bot, id: nil)
                    }
                }
    }

    private func reloadOutbox() {
        outboxOrigins = []
        outboxTarget = api?.queueTargetID
        outboxUnreadable = false
        guard let api, phase == .active else { return }
        do {
            // Only keep task keys. Ordinary chats, messages and replies stay out of this view.
            outboxOrigins = try PCChatOutbox().waitingEntries(for: api.server.address, targetID: api.queueTargetID)
                .compactMap(\.taskOrigin)
        } catch { outboxUnreadable = true }
    }

    private func selectDesk(_ next: DeskSection) {
        guard section != next else { return }
        if deskHistory.count >= 50 { deskHistory.removeFirst() }
        deskHistory.append(section)
        section = next
        query = ""
        showSearch = false
    }

    private func backFromDesk() {
        if showSearch {
            showSearch = false
            query = ""
        } else if let previous = deskHistory.popLast() {
            section = previous
        } else {
            onBack()
        }
    }

    private var deskContent: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Button(action: backFromDesk) {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel(showSearch ? "Luk søgning" : "Tilbage")
                .fadedGlassSurface(radius: 22, border: palette.border)
                Menu {
                    ForEach(DeskSection.allCases, id: \.self) { tab in
                        Button { selectDesk(tab) } label: {
                            Label(tab.rawValue, systemImage: tab == section ? "checkmark" : "tray")
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(section == .people || section == .files ? section.rawValue : "Arbejde")
                                .font(.title.bold()).lineLimit(1).minimumScaleFactor(0.7)
                            Image(systemName: "chevron.down").font(.caption.bold())
                        }
                        if section == .tasks {
                            Text(palette.isNormal ? "Dine opgaver" : palette.isDark ? dayLabel : "Følg dine opgaver").font(.subheadline).foregroundStyle(palette.secondary)
                        }
                    }.frame(minHeight: 44)
                }.accessibilityLabel("Vælg arbejdsområde")
                Spacer(minLength: 0)
                Button {
                    showSearch.toggle()
                    if !showSearch { query = "" }
                } label: {
                    Image(systemName: showSearch ? "xmark" : "magnifyingglass").frame(width: 44, height: 44)
                }
                .accessibilityLabel(showSearch ? "Luk søgning" : "Søg i Arbejde")
                .fadedGlassSurface(radius: 22, border: palette.border)
                Menu {
                    Button("Ny opgave hos en AI", systemImage: "person.2") { selectDesk(.people) }
                    Menu("Lav en dagsplan", systemImage: "calendar.badge.clock") {
                        Button("FadedAI") { plannerBot = VillageBot(id: ChatView.mainPreferenceOwnerID, name: "FadedAI") }
                        ForEach(bots) { bot in Button(bot.name) { plannerBot = bot } }
                    }
                    Divider()
                    Button("Opdatér", systemImage: "arrow.clockwise") { refresh() }
                } label: {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }
                .fadedGlassSurface(radius: 22, border: palette.border)
                .accessibilityLabel("Ny opgave eller dagsplan")
            }
            .font(.title3).padding(.horizontal, FadedSpacing.edge)
            if showSearch {
                TextField("Søg i " + section.rawValue, text: $query)
                    .focused($searchFocused).textFieldStyle(.plain).autocorrectionDisabled()
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .fadedGlassSurface(radius: 18).padding(.horizontal, FadedSpacing.edge)
                    .onAppear { searchFocused = true }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: palette.isDark ? 6 : 12) {
                    switch section {
                    case .tasks, .active, .running, .waiting, .complete, .outbox: taskSections
                    case .people: people
                    case .files: fileList
                    }
                    if let notice { Text(notice).font(.footnote).foregroundStyle(palette.secondary) }
                    if index.unreadable { Text("Et arbejdsrum kunne ikke læses. Prøv at opdatere.").font(.footnote) }
                }
                .padding(.horizontal, FadedSpacing.edge).padding(.bottom, 20)
            }
            .id(section)
            .transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
            .scrollDismissesKeyboard(.interactively)
        }
        .animation(progressAnimation, value: section)
        .foregroundStyle(palette.text).frame(maxWidth: 720)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { FadedBackground(variant: .standard) }
    }

    private var dayLabel: String {
        let now = Date.now
        let weekday = now.formatted(.dateTime.locale(Locale(identifier: "da_DK")).weekday(.wide))
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return "\(weekday.capitalized) · uge \(calendar.component(.weekOfYear, from: now))"
    }

    private var statusFilters: some View {
        let tabs: [DeskSection] = [.tasks, .running, palette.isDark ? .outbox : .waiting, .complete]
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: textSize.isAccessibilitySize ? 2 : 4)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(tabs, id: \.self) { tab in
                let selected = section == tab
                let title = filterTitle(tab)
                Button { selectDesk(tab) } label: {
                    Text(title).font(.subheadline.weight(selected ? .bold : .medium))
                        .minimumScaleFactor(0.84).multilineTextAlignment(.center)
                        .padding(.horizontal, 3).frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(filterInk(selected))
                        .background {
                            if palette.isDark {
                                if selected { Capsule().fill(palette.iris).frame(height: 3).frame(maxHeight: .infinity, alignment: .bottom) }
                            } else {
                                Capsule().fill(selected ? (palette.isNormal ? palette.actionFill : palette.iris) : palette.raised)
                            }
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func filterTitle(_ tab: DeskSection) -> String {
        switch tab {
        case .tasks: palette.isDark && term.isEmpty ? "I dag" : "Alle"
        case .running: palette.isDark ? "I gang" : "Kører"
        case .complete where !palette.isDark: "Færdig"
        default: tab.rawValue
        }
    }

    private func filterInk(_ selected: Bool) -> Color {
        guard selected, !palette.isNormal else { return palette.text }
        return palette.isDark ? palette.iris : palette.onIris
    }

    private func daySummary(_ today: DeskWorkItem.Today) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 6) {
                Text("I dag").font(palette.isDark ? .title2.bold() : .subheadline.weight(.medium))
                Text(today.total == 1 ? "1 opgave" : "\(today.total) opgaver")
                    .font(.title3.bold()).monospacedDigit()
                Text("\(today.done) færdige · \(today.running) i gang · \(today.waiting) venter")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if palette.isDark && today.total > 0 {
                ZStack {
                    Circle().stroke(palette.text.opacity(0.19), lineWidth: 10)
                    Circle().trim(from: 0, to: CGFloat(today.fraction))
                        .stroke(AngularGradient(colors: [palette.cyan, palette.iris, palette.cyan], center: .center),
                                style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(progressAnimation, value: today.fraction)
                    Text(today.fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.title3.weight(.semibold)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                }
                .frame(width: 92, height: 92).padding(5)
            }
        }
        .padding(14)
        .fadedGlassSurface(radius: FadedRadius.medium, tint: palette.card, border: palette.border)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opgaver oprettet, opdateret eller planlagt i dag. Fremdriften viser andelen, der er færdige.")
    }

    private func isInOutbox(_ item: DeskWorkItem) -> Bool {
        guard api != nil, api?.queueTargetID == outboxTarget, item.source == .phone else { return false }
        return outboxOrigins.contains { $0.owner == item.owner && $0.taskID == item.key }
    }

    private func outbox(_ count: Int) -> some View {
        Button { selectDesk(.outbox) } label: {
            HStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.up").foregroundStyle(palette.iris)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Udbakke").font(.headline)
                    Text(count == 1 ? "1 opgave venter på PC" : "\(count) opgaver venter på PC")
                        .foregroundStyle(palette.secondary).font(.caption)
                }
                Spacer(minLength: 0)
                Label("Gennemgå", systemImage: "arrow.right")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(palette.isDark ? Color.black : palette.iris)
                    .padding(.horizontal, palette.isDark ? 10 : 0).frame(minHeight: 44)
                    .background(palette.isDark ? palette.cyan : Color.clear, in: RoundedRectangle(cornerRadius: 13))
            }
            .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 52)
            .fadedGlassSurface(radius: FadedRadius.medium, tint: palette.raised, border: palette.border)
        }.buttonStyle(.plain)
    }

    // Only receipts from this owner's current work plan can give a step count.
    @ViewBuilder private func planMeter(_ item: DeskWorkItem) -> some View {
        if item.source == .phone, item.group != .done,
           let task = journal.records.first(where: { $0.id == item.key && $0.owner == item.owner }),
           let steps = task.verifiedPlanProgress, steps.total > 0, (0...steps.total).contains(steps.done) {
            let value = Double(steps.done) / Double(steps.total)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    ProgressView(value: value).progressViewStyle(.linear)
                        .tint(palette.isNormal ? palette.actionFill : palette.iris)
                        .animation(progressAnimation, value: value)
                    Text(value, format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit()).fixedSize()
                }
                Text("\(steps.done) af \(steps.total) trin bekræftet").font(.caption).foregroundStyle(palette.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var taskLayout: AnyLayout {
        textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
    }

    private func taskPaper(_ item: DeskWorkItem) -> some View {
        let working = item.group == .working
        return MusePose.checklist.image.resizable().scaledToFit()
        .frame(width: 114, height: 136, alignment: .bottom)
        .overlay(alignment: .bottom) {
            Text(item.updated.formatted(.dateTime.locale(Locale(identifier: "da_DK")).day().month(.abbreviated)))
                .font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                .background(palette.card, in: Capsule())
        }
        .overlay(alignment: .topLeading) {
            if working {
                Text("I\nGANG!").multilineTextAlignment(.center).font(.system(size: 11, weight: .heavy))
                    .frame(width: 56, height: 56)
                    .background {
                        WorkSticker().fill(palette.actionFill)
                            .overlay { WorkSticker().stroke(palette.card, lineWidth: 2) }
                    }
                    .rotationEffect(.degrees(-10)).offset(x: -9, y: -7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.updated.formatted(date: .abbreviated, time: .omitted))
    }

    private func focusTask(_ item: DeskWorkItem) -> some View {
        let working = item.group == .working
        return Button { openTask(item) } label: {
            taskLayout {
                if textSize <= .xLarge { taskPaper(item) }
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).font(.headline).lineLimit(textSize.isAccessibilitySize ? nil : 4)
                    Text([owners[item.owner] ?? "", item.channel].joined(separator: " · "))
                        .font(.caption).foregroundStyle(palette.secondary)
                    Text(working ? "I gang nu" : groupTitle(item.group))
                        .font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(palette.actionFill, in: Capsule())
                    if !item.status.isEmpty {
                        Text(item.status).font(.caption).foregroundStyle(palette.secondary).lineLimit(3)
                    }
                    if textSize > .xLarge { itemStamp(item) }
                    planMeter(item)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(FadedPressStyle())
        .accessibilityHint("Åbn opgaven")
    }

    private var completionSeal: some View {
        MusePose.celebrate.image.resizable().scaledToFit()
            .frame(width: 122, height: 122, alignment: .bottom)
        .accessibilityHidden(true)
    }

    private func completionPoster(_ item: DeskWorkItem) -> some View {
        Button { openTask(item) } label: {
            taskLayout {
                if textSize <= .xLarge { completionSeal }
                VStack(alignment: .leading, spacing: 10) {
                    Label("FÆRDIG!", systemImage: "star.fill")
                        .font(.headline.bold()).padding(.horizontal, 9).padding(.vertical, 6)
                        .background(palette.card, in: RoundedRectangle(cornerRadius: 4))
                        .shadow(color: palette.text.opacity(0.16), radius: 2, y: 2)
                        .rotationEffect(.degrees(textSize.isAccessibilitySize ? 0 : -6))
                    Text(item.title).font(.headline).lineLimit(textSize.isAccessibilitySize ? nil : 3)
                    itemStamp(item)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .padding(12)
            .background {
                RoundedRectangle(cornerRadius: FadedRadius.medium)
                    .fill(LinearGradient(colors: [palette.actionFill.opacity(0.38), palette.raised],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay { RoundedRectangle(cornerRadius: FadedRadius.medium).strokeBorder(palette.border) }
            }
            .contentShape(Rectangle())
        }.buttonStyle(FadedPressStyle())
    }

    private func normalTasks(_ rows: [DeskWorkItem]) -> some View {
        let focus = rows.first { $0.group == .working } ?? rows.first { $0.group == .decision }
            ?? rows.first { $0.group != .done }
        let completed = rows.first { $0.group == .done }
        let other = rows.filter { $0.id != focus?.id && $0.id != completed?.id }
        return Group {
            if let focus {
                VStack(spacing: 0) {
                    focusTask(focus)
                    checklist(other, limit: 3)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(palette.card, in: RoundedRectangle(cornerRadius: FadedRadius.medium))
                .overlay { RoundedRectangle(cornerRadius: FadedRadius.medium).strokeBorder(palette.border).allowsHitTesting(false) }
                if let completed { completionPoster(completed) }
            } else if let done = completed {
                completionPoster(done)
                if !other.isEmpty {
                    VStack(spacing: 0) { checklist(other, limit: 3) }
                        .padding(.horizontal, 12)
                        .background(palette.card, in: RoundedRectangle(cornerRadius: FadedRadius.medium))
                }
            }
        }
    }

    private func checklist(_ rows: [DeskWorkItem], limit: Int) -> some View {
        let compact = section == .tasks && term.isEmpty && rows.count > limit
        return Group {
            ForEach(rows.prefix(compact && !showAllRows ? limit : rows.count)) { item in
                if palette.isNormal || item.id != rows.first?.id { Divider().overlay(palette.border) }
                Button { openTask(item) } label: {
                    compactRow(item)
                }.buttonStyle(.plain)
            }
            if compact {
                Button(showAllRows ? "Vis færre" : "Vis alle (\(rows.count))") { showAllRows.toggle() }
                    .font(.subheadline).frame(minHeight: 44)
            }
        }
    }

    private func compactRow(_ item: DeskWorkItem) -> some View {
        let done = item.group == .done
        let ink = item.group == .decision ? palette.warning : palette.iris
        return HStack(spacing: 9) {
            Image(systemName: done ? "checkmark.square.fill" : item.group == .working ? "record.circle" : "square")
                .foregroundStyle(ink).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2)
                Text([owners[item.owner] ?? "", item.status].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(palette.secondary).lineLimit(2)
                if item.group == .decision { Text("Gennemgå").font(.caption.bold()).foregroundStyle(ink) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                Text(isInOutbox(item) ? "Udbakke" : item.channel)
                    .font(.caption2.weight(.semibold)).lineLimit(2)
                    .padding(.vertical, 2).padding(.horizontal, 7)
                    .background(ink.opacity(0.14), in: Capsule())
                itemStamp(item)
            }.frame(maxWidth: 92, alignment: .trailing)
        }
        .padding(.vertical, 4).frame(minHeight: 48).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(groupTitle(item.group))
    }

    private func itemStamp(_ item: DeskWorkItem) -> some View {
        let today = Calendar.current.isDateInToday(item.updated)
        let label = item.source == .workspace ? "Oprettet" : item.source == .dayPlan ? "Planstart" : "Opdateret"
        return Text(item.updated.formatted(date: today ? .omitted : .abbreviated, time: today ? .shortened : .omitted))
            .font(.caption2.monospacedDigit()).foregroundStyle(palette.secondary)
            .accessibilityLabel(label + " " + item.updated.formatted(date: .abbreviated, time: .shortened))
    }

    @ViewBuilder private func darkTasks(_ rows: [DeskWorkItem]) -> some View {
        let todayOnly = section == .tasks && term.isEmpty
        let current = todayOnly ? rows.filter { Calendar.current.isDateInToday($0.updated) } : rows
        let others = todayOnly ? rows.filter { !Calendar.current.isDateInToday($0.updated) } : []
        if !current.isEmpty {
            VStack(spacing: 0) { checklist(current, limit: 5) }
                .padding(.horizontal, 12).padding(.vertical, 4)
                .fadedGlassSurface(radius: FadedRadius.medium, tint: palette.card, border: palette.border)
        }
        if !others.isEmpty {
            MusePanel("Andre dage (\(others.count))", icon: "clock") {
                VStack(spacing: 0) { checklist(others, limit: others.count) }
            }.padding(.horizontal, 12).padding(.vertical, 10)
                .fadedGlassSurface(radius: FadedRadius.medium)
        }
    }

    @ViewBuilder private var projectShelf: some View {
        if !projectCovers.isEmpty {
            Text("Seneste projekter").font(.headline).accessibilityAddTraits(.isHeader)
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                ForEach(projectCovers) { cover in
                    Button { creative = cover.project } label: {
                        if palette.theme == .faded && !textSize.isAccessibilitySize && deskContrast != .increased {
                            let name = cover.project.title.isEmpty ? cover.project.kind.rawValue : cover.project.title
                            Color.clear.aspectRatio(1, contentMode: .fit)
                                .frame(maxWidth: 310)
                                .overlay {
                                    GeometryReader { geo in
                                        DeskCover(file: cover.file, height: geo.size.height).id(cover.file)
                                            .frame(width: geo.size.width, height: geo.size.height)
                                    }
                                }
                                .overlay(alignment: .bottomLeading) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "folder").accessibilityHidden(true)
                                        Text(name).lineLimit(2)
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").accessibilityHidden(true)
                                    }
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                    .padding(10).padding(.top, 24)
                                    .background(LinearGradient(colors: [.clear, .black.opacity(0.75), .black.opacity(0.92)], startPoint: .top, endPoint: .bottom))
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(FadedBoardTheme.rim, lineWidth: 0.85).allowsHitTesting(false) }
                                .accessibilityLabel(name)
                        } else {
                        VStack(alignment: .leading, spacing: 6) {
                            DeskCover(file: cover.file).id(cover.file)
                            Text(cover.project.title.isEmpty ? cover.project.kind.rawValue : cover.project.title)
                                .font(.subheadline.bold()).lineLimit(textSize.isAccessibilitySize ? nil : 2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(8).fadedGlassSurface(radius: 16)
                        }
                    }.buttonStyle(MusePress())
                }
            }.privacySensitive()
        }
    }

    private var taskSections: some View {
        let owner = ChatView.mainPreferenceOwnerID
        let pin = PhoneResultPin.id(for: owner, in: pinnedResults).flatMap { key in
            journal.records.first { $0.id == key && $0.owner == owner && $0.isSharedExcerpt != true }?.id
        }
        let overview = section == .tasks
        let visible = allWork
        let queued = visible.filter { isInOutbox($0) }
        let work = section == .outbox ? queued : visible.filter { row in
            if !overview { return section.includes(row.group) }
            return !term.isEmpty || row.source != .phone || row.owner != owner || row.key != pin
        }
        return Group {
            if palette.isDark && term.isEmpty { daySummary(DeskWorkItem.Today(visible)) }
            if (!palette.isNormal && palette.theme != .faded) || !overview || !term.isEmpty { statusFilters }
            if section == .active || (section == .waiting && palette.isDark) || section == .outbox {
                FadedSectionLabel(section == .active ? "Alle aktive opgaver" : section.rawValue)
            }
            if section == .outbox && (outboxUnreadable || api == nil) {
                FadedDetailText(api == nil ? "Forbind din PC for at se udbakken." : "Udbakken kunne ikke læses. Prøv at opdatere.")
            } else if work.isEmpty {
                if !overview && term.isEmpty {
                    ContentUnavailableView(section.emptyTitle, systemImage: "tray")
                } else if term.isEmpty && pin == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Din dagsplan", systemImage: "list.bullet.clipboard")
                            .font(.headline).accessibilityAddTraits(.isHeader)
                        DayPlanEntry()
                            .font(.subheadline.weight(.semibold))
                            .tint(palette.iris)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background {
                        if palette.isNormal { HomeSky(subdued: true) }
                        else { palette.card }
                    }
                    .clipShape(.rect(cornerRadius: FadedRadius.medium))
                    .overlay { RoundedRectangle(cornerRadius: FadedRadius.medium).strokeBorder(palette.border).allowsHitTesting(false) }
                    Button { selectDesk(.people) } label: {
                        continuationLabel("Giv din AI en opgave", detail: "Vælg en AI og åbn dens chat eller arbejdsrum.", icon: "bubble.left")
                    }.buttonStyle(.plain)
                } else if !term.isEmpty { ContentUnavailableView.search(text: term) }
            }
            if palette.isNormal && overview && term.isEmpty {
                normalTasks(work)
            } else if palette.isDark {
                darkTasks(work)
            } else {
                ForEach(DeskWorkItem.Group.allCases, id: \.self) { group in
                    let rows = work.filter { $0.group == group }
                    if !rows.isEmpty { taskGroup(group, rows: rows) }
                }
            }
            if overview && term.isEmpty {
                if palette.theme != .faded && !queued.isEmpty { outbox(queued.count) }
                projectShelf
                if palette.theme == .faded {
                    if !queued.isEmpty { outbox(queued.count) }
                    statusFilters
                }
                if outboxUnreadable { FadedDetailText("Udbakken kunne ikke læses. Prøv at opdatere.") }
                if palette.isNormal { statusFilters }
                PinnedPhoneResult(owner: owner)
                HStack {
                    Button("Mine AI’er", systemImage: "person.2") { selectDesk(.people) }
                    Spacer()
                    Button("Filer", systemImage: "folder") { selectDesk(.files) }
                }.buttonStyle(.bordered).frame(minHeight: 44)
                NavigationLink { UnifiedTasksView(api: api).toolbar(.visible, for: .navigationBar) } label: {
                    Label("Arbejdsrum, browser og musik", systemImage: "list.bullet.rectangle")
                        .frame(minHeight: 44)
                }
                MusePanel("Fortsæt", icon: "archivebox") {
                    VStack(alignment: .leading, spacing: 12) { continuations }
                }
                .font(.headline).frame(minHeight: 44)
            }
        }
    }

    private func taskGroup(_ group: DeskWorkItem.Group, rows: [DeskWorkItem]) -> some View {
        let compact = section == .tasks && group == .done && rows.count > 3 && term.isEmpty
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Image(systemName: statusIcon(group))
                    .foregroundStyle(group == .decision ? palette.warning : palette.iris)
                    .accessibilityHidden(true)
                Text(groupTitle(group))
                    .font(palette.theme == .day ? .system(.headline, design: .serif, weight: .semibold) : .headline)
                    .accessibilityAddTraits(.isHeader)
                Text(String(rows.count)).font(.subheadline.monospacedDigit()).foregroundStyle(palette.secondary)
                Spacer()
                if compact {
                    Button(showAllDone ? "Vis færre" : "Vis alle") { showAllDone.toggle() }
                        .font(.subheadline).frame(minHeight: 44)
                }
            }
            if palette.theme == .day { Divider().overlay(palette.border) }
            ForEach(rows.prefix(compact && !showAllDone ? 3 : rows.count)) { item in
                if item.id != rows.first?.id { Divider().overlay(palette.border) }
                Button { openTask(item) } label: {
                    if group == .decision && rows.first?.id == item.id {
                        attentionCard(item)
                    } else {
                        workRow(item)
                    }
                }.buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(palette.card, in: RoundedRectangle(cornerRadius: FadedRadius.medium))
        .overlay { RoundedRectangle(cornerRadius: FadedRadius.medium).strokeBorder(palette.border).allowsHitTesting(false) }
    }

    private func statusIcon(_ group: DeskWorkItem.Group) -> String {
        switch group {
        case .working: "record.circle"
        case .decision: "exclamationmark.circle"
        case .done: "checkmark.circle.fill"
        case .queued: "tray"
        case .paused: "pause.circle"
        case .waiting: "clock"
        }
    }

    private func groupTitle(_ group: DeskWorkItem.Group) -> String {
        switch group {
        case .decision: "Afventer dig"
        case .working where palette.theme == .day: "Kører nu"
        case .waiting: "Venter"
        default: group.rawValue
        }
    }

    private func attentionCard(_ item: DeskWorkItem) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 9) {
                Text(item.title).font(.headline).lineLimit(3)
                Text([owners[item.owner] ?? "", item.channel, item.status].joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(palette.secondary).lineLimit(4)
                planMeter(item)
                Label(item.source == .dayPlan ? "Se planen" : "Gennemgå", systemImage: "arrow.right")
                    .font(.subheadline.bold()).padding(.horizontal, 15).frame(minHeight: 44)
                    .foregroundStyle(palette.isNormal ? palette.text : palette.onIris)
                    .background(palette.isNormal ? palette.actionFill : palette.iris, in: Capsule())
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private func workRow(_ item: DeskWorkItem) -> some View {
        let done = item.group == .done
        return HStack(spacing: 10) {
            Image(systemName: statusIcon(item.group)).foregroundStyle(palette.iris).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2)
                if !done { planMeter(item) }
                Text([owners[item.owner] ?? "", item.channel, item.status].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(palette.secondary).lineLimit(3)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if isInOutbox(item) {
                Text("I udbakke").font(.caption.bold()).foregroundStyle(palette.notebookAction)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .overlay { Capsule().strokeBorder(palette.notebookAction) }
            } else if done {
                itemStamp(item)
            }
        }
        .frame(minHeight: 44).contentShape(Rectangle())
    }

    private var people: some View {
        let list = bots.filter { matches($0.name) }
        return Group {
            if list.isEmpty {
                ContentUnavailableView(term.isEmpty ? "Ingen AI’er endnu" : "Ingen match",
                                       systemImage: "person.2", description: Text(term.isEmpty ? "Tilføj en AI i Landsbyen." : "Prøv et andet navn."))
                if term.isEmpty { Button("Åbn Landsbyen") { open(.village) }.frame(minHeight: 44) }
            }
            ForEach(list) { bot in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VillageBotAvatar(bot: bot, size: 44, radius: 22)
                        Text(bot.name).font(.headline)
                        if bots.contains(where: { $0.id != bot.id && $0.name == bot.name }) {
                            Text(String(bot.id.uuidString.prefix(6))).font(.caption.monospaced())
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { botActions(bot) }
                        VStack(alignment: .leading) { botActions(bot) }
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .fadedGlassSurface(radius: 22, border: palette.border)
            }
        }
    }

    @ViewBuilder private func botActions(_ bot: VillageBot) -> some View {
        Button("Chat", systemImage: "bubble.left") { routeToOwner(bot.id) { chat = $0 } }
            .frame(minHeight: 44)
        Button("Arbejdsrum", systemImage: "iphone") { routeToOwner(bot.id) { workspace = $0 } }
            .frame(minHeight: 44)
        Button("Sager", systemImage: "tray") { routeToOwner(bot.id) { caseBot = $0 } }
            .frame(minHeight: 44)
    }

    private var fileList: some View {
        let allowed = owners
        let results = index.files.filter { file in
            guard let name = allowed[file.owner] else { return false }
            return matches(file.name) || matches(name)
        }
        let visibleProjects = projects.filter { matches($0.title) }
        return Group {
            if results.isEmpty && visibleProjects.isEmpty {
                ContentUnavailableView("Ingen filer fundet", systemImage: "doc",
                    description: Text(term.isEmpty ? "Din AI kan gemme resultater i sit eget arbejdsrum." : "Prøv et andet filnavn."))
            }
            ForEach(results) { file in
                row(file.name, detail: (allowed[file.owner] ?? "") + " · " + file.updated.formatted(date: .abbreviated, time: .shortened), icon: "doc") {
                    if accessibleOwner(file.owner) != nil { selectedFile = file }
                    else { reportMissingOwner() }
                }
            }
            if !visibleProjects.isEmpty {
                FadedSectionLabel("Projekter")
                ForEach(visibleProjects) { item in
                    row(item.title.isEmpty ? "Projekt uden navn" : item.title,
                        detail: item.updatedAt.formatted(date: .abbreviated, time: .shortened), icon: "folder") { project = item }
                }
            }
        }
    }

    private func accessibleOwner(_ id: UUID) -> VillageBot? {
        guard id != VillageBot.lumiID else { return nil }
        if id == ChatView.mainPreferenceOwnerID { return VillageBot(id: id, name: "FadedAI") }
        return (try? MigratedAppData.shared.loadBots().get())?.first { $0.id == id }
    }

    private func reportMissingOwner() {
        refresh()
        actionIssue = "Denne AI er ikke længere tilgængelig. Ingen anden AI har fået adgang."
    }

    private func routeToOwner(_ id: UUID, action: (VillageBot) -> Void) {
        guard let bot = accessibleOwner(id) else { reportMissingOwner(); return }
        action(bot)
    }

    private func openTask(_ item: DeskWorkItem) {
        guard accessibleOwner(item.owner) != nil else { reportMissingOwner(); return }
        selectedWork = item
    }

    @ViewBuilder private func workDestination(_ item: DeskWorkItem) -> some View {
        if item.source == .dayPlan, let bot = accessibleOwner(item.owner) {
            DayPlanView(bot: bot, initialDraftID: item.key)
        } else if item.source == .trackedCase, let bot = bots.first(where: { $0.id == item.owner }) {
            CaseTrackerView(bot: bot, api: api, model: PhoneModels.readyTextModel(for: bot.id), initialCaseID: item.key) { text in
                saveCaseResult(text, for: bot, id: item.key)
            }
        } else {
            NavigationStack {
                Group {
                    if item.source == .phone, owners[item.owner] != nil {
                        PhoneAgentTaskDetail(id: item.key, owner: item.owner)
                    } else if item.source == .workspace, let bot = accessibleOwner(item.owner) {
                        let runner = AgentWorkspaceRunner.shared(for: item.owner)
                        let model = PhoneModels.readyTextModel(for: item.owner)
                        AgentWorkReviewView(bot: bot, model: model, storage: runner.storage, jobID: item.key,
                            resume: { id in
                                guard id == item.key, runner.storage.botID == item.owner,
                                      let current = accessibleOwner(item.owner) else { reportMissingOwner(); return }
                                runner.refresh()
                                guard runner.active == nil,
                                      let job = try? runner.storage.load().jobs.first(where: { $0.id == id }),
                                      job.state != .running, job.state != .cancelled, job.state != .completed else {
                                    actionIssue = "Opgaven er ændret eller stoppet. Opdatér status."
                                    return
                                }
                                runner.run(id, bot: current, api: api, model: model)
                            })
                    } else {
                        ContentUnavailableView("Opgaven er ikke tilgængelig", systemImage: "lock")
                    }
                }
                .toolbar { Button("Luk") { selectedWork = nil } }
            }
        }
    }

    private func saveCaseResult(_ text: String, for bot: VillageBot, id: UUID?) {
        do {
            guard accessibleOwner(bot.id) != nil else { throw AgentWorkspace.Failure.invalid }
            if let id {
                let cases = try CaseTracker.Store(botID: bot.id).list()
                guard cases.contains(where: { $0.id == id && $0.botID == bot.id }) else {
                    throw AgentWorkspace.Failure.invalid
                }
            }
            var saved = MigratedAppData.shared.regularStudioTurns()
            var turn = PrivateChatTurn(prompt: "Næste skridt i sagen", reply: text, source: "iPhone", botID: bot.id)
            turn.agentAction = .init(kind: .workflow("Sagsopfølgning"), receipt: text)
            if let id, !saved.contains(where: { $0.id == id && ($0.botID != bot.id || $0.prompt != turn.prompt) }) {
                turn.id = id
                saved.removeAll { $0.id == id && $0.botID == bot.id }
            }
            try MigratedAppData.shared.saveRegularStudioTurns(saved + [turn])
        } catch { actionIssue = "Sagen er bevaret, men resultatet kunne ikke gemmes i chatten." }
    }

    // History and queue have different lifetimes. A saved page key incorporates
    // the title as well as the URL. Older entries used the exact page URL.
    private func refreshFilms() {
        hiddenContinue = PhoneFilmResume.hiddenContinueIDs()
        pages = CastLibraryBridge.recentItems()
        filmQueue = PhoneFilmResume.queue()
        filmResumePoint = PhoneFilmResume.latestOverall()
        resumePageKey = filmResumePoint.flatMap { CastLibraryBridge.savedPageKey(forResumeID: $0.filmID) }
    }

    private func hiddenFilm(_ page: CastLibraryBridge.Item) -> Bool {
        hiddenContinue.contains(page.pageKey) || hiddenContinue.contains(page.id)
    }

    private func queuePage(_ key: String) -> CastLibraryBridge.Item? {
        if let page = pages.first(where: { $0.pageKey == key }) { return page.canLinkPage ? page : nil }
        // A legacy URL can refer to several episodes. Only accept an unambiguous match.
        let legacy = pages.filter { $0.id == key }
        return legacy.count == 1 && legacy.first?.canLinkPage == true ? legacy.first : nil
    }

    private func filmTitle(_ title: String) -> String {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value.contains("://") ? "Gemt filmside" : value
    }

    private func openFilmPage(_ page: CastLibraryBridge.Item, resumeID: String? = nil) {
        guard page.canLinkPage,
              resumeID.map({ CastLibraryBridge.savedPageKey(forResumeID: $0) == page.pageKey }) ?? true,
              CastLibraryBridge.openSavedPage(key: page.pageKey) else {
            refreshFilms()
            actionIssue = "Filmsiden er ændret eller ikke længere gemt. Vælg en anden side."
            return
        }
        open(.film)
    }

    private func filmPageCard(_ page: CastLibraryBridge.Item, title: String, position: String? = nil,
                              resumeID: String? = nil) -> some View {
        Button { openFilmPage(page, resumeID: resumeID) } label: {
            FadedCard(size: .compact) {
                HStack(spacing: 12) {
                    FilmShelfPoster(page: page, title: title).frame(width: 66, height: 84)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(FadedTypography.action).foregroundStyle(palette.text)
                            .lineLimit(textSize.isAccessibilitySize ? nil : 3)
                        if let position { FadedDetailText(position) }
                        Label("Åbn filmsiden", systemImage: "arrow.up.right.square")
                            .font(.caption.bold()).foregroundStyle(palette.cyan)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.multilineTextAlignment(.leading).contentShape(Rectangle())
            }
        }.buttonStyle(FadedPressStyle())
    }

    @ViewBuilder private var playbackContinuation: some View {
        if let cast {
            Button {
                CastLibraryBridge.showControls(); open(.film)
            } label: {
                FadedCard(size: .compact) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(filmTitle(cast.title), systemImage: "film")
                            .font(FadedTypography.action).foregroundStyle(palette.text)
                        FadedDetailText(cast.route + " · " + AudioTranscript.clock(cast.position))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .multilineTextAlignment(.leading)
                }
            }.buttonStyle(FadedPressStyle()).accessibilityHint("Vis afspilning på TV")
        }
        // Plan 5 (05A): genoptagelseskortet øverst i Fortsæt-listen, når
        // intet spiller lige nu, men et bekræftet punkt findes.
        if cast == nil, let point = filmResumePoint, point.confirmed, point.position > 0 {
            let detail = "Sidst set ved " + AudioTranscript.clock(point.position)
            if let key = resumePageKey, let page = queuePage(key) {
                if !hiddenFilm(page) {
                    filmPageCard(page, title: filmTitle(point.title), position: detail, resumeID: point.filmID)
                }
            } else if hiddenContinue.isEmpty {
                // Without a verified page relation, do not claim a seek or infer
                // the film from its title. Hidden history must stay hidden.
                row(filmTitle(point.title), detail: detail + " · Åbn Film og TV", icon: "tv") {
                    open(.film)
                }
            }
        }
    }

    @ViewBuilder private var filmHistoryShelf: some View {
        let history = pages.filter { !hiddenFilm($0) }
        if !history.isEmpty {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("Film og serier")
                ForEach(history.prefix(6), id: \.pageKey) { page in
                    VStack(alignment: .leading, spacing: 4) {
                        if page.canLinkPage {
                            filmPageCard(page, title: page.shelfTitle)
                        } else {
                            Label(page.shelfTitle, systemImage: "tv")
                            Text("Filmsiden er ikke tilgængelig.").font(.caption).foregroundStyle(palette.secondary)
                        }
                        let actions = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
                        actions {
                            if page.canLinkPage {
                                let queued = filmQueue.contains(page.pageKey) || filmQueue.contains(page.id)
                                Button(queued ? "I kø" : "Læg i kø", systemImage: queued ? "checkmark" : "text.badge.plus") {
                                    if !PhoneFilmResume.queue().contains(page.id) {
                                        PhoneFilmResume.enqueue(page.pageKey)
                                    }
                                    filmQueue = PhoneFilmResume.queue()
                                }.frame(minHeight: 44).disabled(queued)
                            }
                            // Plan 5 (05F): skjul kun lokalt — pakkens liste
                            // hos tjenesten ændres ikke.
                            Button("Skjul i historik", systemImage: "eye.slash") {
                                PhoneFilmResume.hideContinue(page.pageKey)
                                lastHiddenContinue = (page.pageKey, filmTitle(page.title))
                                refreshFilms()
                            }.frame(minHeight: 44)
                        }.font(.subheadline)
                    }
                }
            }
        }
        // Fortryd-rækken står uden for pages-blokken, så den også virker,
        // når den skjulte titel var den eneste på listen.
        if let hidden = lastHiddenContinue {
            HStack(spacing: 8) {
                Text("«\(hidden.title)» er skjult i historikken.")
                    .font(.caption).foregroundStyle(palette.secondary)
                Button("Fortryd") {
                    PhoneFilmResume.unhideContinue(hidden.id)
                    lastHiddenContinue = nil
                    refreshFilms()
                }.frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private var filmQueueShelf: some View {
        // A queue is explicit. Hiding a history card never changes that queue.
        // Never show raw identifiers. Unknown entries remain removable.
        // ContinueView er en ScrollView (ikke List), så flytning sker med
        // op/ned-knapper, der kalder samme PhoneFilmResume.move(from:to:).
        if !filmQueue.isEmpty {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("I kø til Fortsæt")
                ForEach(Array(filmQueue.enumerated()), id: \.element) { offset, filmID in
                    let page = queuePage(filmID)
                    let title = page?.shelfTitle ?? "Filmsiden mangler"
                    let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        if let page {
                            Button { openFilmPage(page) } label: {
                                HStack(spacing: 8) {
                                    FilmShelfPoster(page: page, title: title).frame(width: 48, height: 60)
                                    Text(title).font(.subheadline).lineLimit(textSize.isAccessibilitySize ? nil : 2)
                                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .multilineTextAlignment(.leading)
                            }.accessibilityLabel("Åbn filmsiden for " + title)
                        } else {
                            Text(title).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        HStack(spacing: 4) {
                        Button("Flyt op", systemImage: "chevron.up") {
                            guard filmQueue == PhoneFilmResume.queue() else { refreshFilms(); return }
                            PhoneFilmResume.move(from: offset, to: offset - 1)
                            filmQueue = PhoneFilmResume.queue()
                        }.labelStyle(.iconOnly).frame(width: 44, height: 44).disabled(offset == 0)
                        Button("Flyt ned", systemImage: "chevron.down") {
                            guard filmQueue == PhoneFilmResume.queue() else { refreshFilms(); return }
                            // move fjerner først og indsætter derefter, så
                            // offset + 1 bytter med næste række.
                            PhoneFilmResume.move(from: offset, to: offset + 1)
                            filmQueue = PhoneFilmResume.queue()
                        }.labelStyle(.iconOnly).frame(width: 44, height: 44).disabled(offset + 1 >= filmQueue.count)
                        Button("Fjern fra kø", systemImage: "xmark") {
                            PhoneFilmResume.dequeue(filmID)
                            filmQueue = PhoneFilmResume.queue()
                        }.labelStyle(.iconOnly).frame(width: 44, height: 44)
                        .accessibilityLabel("Fjern \(title) fra køen")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var continuations: some View {
        SongActivityLink(api: api, includeFinished: true)
        GamingContinuations()
        playbackContinuation
        DeskMusicContinuation(open: open)
        filmHistoryShelf
        filmQueueShelf
        if !bots.isEmpty {
            FadedSectionLabel("Samtaler og opgaver")
            ForEach(bots) { bot in
                AgentLocalContinuations(bot: bot)

                if let journey = journeys[bot.id] {
                    row("Retursag · " + bot.name, detail: journey.subject.isEmpty ? journey.goal : journey.subject, icon: "shippingbox") { journeyBot = bot }
                }
                if let turn = turns.last(where: { $0.botID == bot.id }) {
                    row(bot.name, detail: String(turn.prompt.prefix(110)), icon: "bubble.left.and.bubble.right") {
                        routeToOwner(bot.id) { chat = $0 }
                    }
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
    }
    private var showsEmptyOverview: Bool {
        bots.isEmpty && turns.isEmpty && projects.isEmpty && creativeProjects.isEmpty
            && pages.isEmpty && cast == nil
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
        reloadOutbox()
        bots = ((try? MigratedAppData.shared.loadBots().get()) ?? []).filter { $0.id != VillageBot.lumiID }
        let visible = Set(bots.map(\.id))
        turns = MigratedAppData.shared.regularStudioTurns().filter { $0.botID.map(visible.contains) ?? false }
        // Plan 5 (05F): lokalt skjulte Fortsæt-poster filtreres fra her.
        refreshFilms()
        indexRevision = UUID(); journeys = [:]; trackedCases = [:]; notice = nil
        for bot in bots {
            do { trackedCases[bot.id] = try CaseTracker.Store(botID: bot.id).list().filter { $0.botID == bot.id } }
            catch { notice = "En sagsoversigt kunne ikke læses. Den er ikke ændret." }
            do { journeys[bot.id] = try AgentTaskJourney.Store(botID: bot.id).load() }
            catch { notice = "En retursag kunne ikke læses. Den er ikke ændret." }
        }
        do { projects = try FadedProjectStore.load().sorted { $0.updatedAt > $1.updatedAt } }
        catch { notice = "Projekterne kunne ikke læses. De er ikke ændret." }
        projectCovers = []
        do {
            creativeProjects = try CreativeProject.Store().list().filter { $0.botID != VillageBot.lumiID }
            projectCovers = Array(creativeProjects.lazy.compactMap { project -> ProjectCover? in
                guard visible.contains(project.botID), let name = project.imageName,
                      let url = StudioImageFiles.savedImage(name), StudioImageFiles.hasSavedPNG(name) else { return nil }
                return ProjectCover(project: project, file: url)
            }.prefix(2))
        }
        catch { notice = "De kreative forløb kunne ikke læses." }
    }
}

@MainActor private struct DeskMusicContinuation: View {
    let open: (EveningPlan.Kind) -> Void
    @ObservedObject private var player = MusicPlayer.shared
    var body: some View {
        if let current = player.current {
            Button {
                player.resume()
                open(.music)
            } label: {
                Label(current.title + " · " + AudioTranscript.clock(player.position), systemImage: "music.note")
                    .lineLimit(2).frame(minHeight: 44)
            }.buttonStyle(.plain)
        }
    }
}

@MainActor private struct DeskFileDestination: View {
    let entry: DeskFileInfo
    @State private var document: AgentWorkspace.File?
    @State private var attempted = false
    var body: some View {
        Group {
            if let document {
                AgentWorkspaceFileView(file: document, storage: AgentWorkspace(botID: entry.owner))
            } else if attempted {
                ContentUnavailableView("Filen kunne ikke åbnes", systemImage: "doc.badge.ellipsis")
            } else {
                ProgressView("Åbner fil…")
            }
        }
        .task(id: entry.id) {
            guard entry.owner != VillageBot.lumiID else { attempted = true; return }
            let file = await Task.detached(priority: .userInitiated) { [entry] in
                try? AgentWorkspace(botID: entry.owner).load().files.first { $0.id == entry.key }
            }.value
            guard !Task.isCancelled else { return }
            document = file
            attempted = true
        }
    }
}

// Read-only index. A task key is meaningful only in its original store and owner.
struct DeskWorkItem: Identifiable, Equatable, Sendable {
    // Workspace jobs carry their creation date, plans their start and other records their last update.
    // The ring measures the share of finished items, never estimated runtime for an individual job.
    struct Today {
        let total: Int
        let done: Int
        let running: Int
        var waiting: Int { total - done - running }
        var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }

        init(_ items: [DeskWorkItem], now: Date = .now, calendar: Calendar = .current) {
            let dated = items.filter { calendar.isDate($0.updated, inSameDayAs: now) }
            total = dated.count
            done = dated.filter { $0.group == .done }.count
            running = dated.filter { $0.group == .working }.count
        }
    }

    enum Source: String, Sendable { case phone, workspace, trackedCase, dayPlan }
    enum Group: String, CaseIterable, Sendable {
        case decision = "Venter på dig"
        case working = "I gang"
        case queued = "I kø"
        case paused = "Kan genoptages"
        case waiting = "Afventer svar eller forbindelse"
        case done = "Færdige"
    }
    let source: Source
    let owner: UUID
    let key: UUID
    let group: Group
    let title: String
    let status: String
    let channel: String
    let updated: Date
    var id: String { source.rawValue + ":" + owner.uuidString + ":" + key.uuidString }

    static func visible(_ values: [Self], owners: [UUID: String], excluding privateOwner: UUID, query: String) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var latest: [String: Self] = [:]
        for item in values where item.owner != privateOwner && owners[item.owner] != nil {
            if let previous = latest[item.id], previous.updated > item.updated { continue }
            latest[item.id] = item
        }
        // Adapt the Kilde/03 + LokalChat ranking from ChatHistoryMatch.
        // Resolve duplicates before matching, so a stale title cannot resurrect an older state.
        let hits = latest.values.compactMap { item -> (item: Self, exact: Bool)? in
            guard !term.isEmpty else { return (item, false) }
            let fields = [item.title, item.status, item.channel, owners[item.owner] ?? ""]
            var found = false
            for text in fields {
                guard let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
                if range == text.startIndex..<text.endIndex { return (item, true) }
                found = true
            }
            return found ? (item, false) : nil
        }
        return hits.sorted { a, b in
            if a.exact != b.exact { return a.exact }
            if a.item.updated != b.item.updated { return a.item.updated > b.item.updated }
            return a.item.id < b.item.id
        }.map { $0.item }
    }
}

private extension DeskWorkItem {
    init(_ task: AgentRecord) {
        let group: Group = switch task.state {
        case .awaitingApproval, .needsHelp: .decision
        case .queued: .queued
        case .running: .working
        case .paused: .paused
        case .completed: .done
        }
        self.init(source: .phone, owner: task.owner, key: task.id, group: group,
                  title: String(task.goal.prefix(180)), status: String(task.message.prefix(160)),
                  channel: task.cloudProvider.map { "Cloud · " + $0 } ?? "iPhone", updated: task.updated)
    }

    init(_ job: AgentWorkspace.Job, owner: UUID, active: Bool) {
        let group: Group = switch job.state {
        case .queued: .queued
        case .running: active ? .working : (job.submitted ? .waiting : .paused)
        case .paused: .paused
        case .waitingForPC, .checking: .waiting
        case .completed: .done
        case .failed, .cancelled: .decision
        }
        self.init(source: .workspace, owner: owner, key: job.id, group: group,
                  title: String(job.prompt.prefix(180)),
                  status: job.state == .running && !active ? "Afbrudt · åbn for at kontrollere status" : job.state.title,
                  channel: job.kind == .computer ? "PC" : "iPhone", updated: job.created)
    }

    init?(_ plan: DayPlan.Draft, owner: UUID) {
        let items = plan.tasks.filter { !$0.skip }
        guard !items.isEmpty else { return nil }
        let remaining = items.filter { $0.receipt == nil }.count
        let group: Group = remaining == 0 ? .done : (plan.end < .now ? .paused : .decision)
        let day = plan.day.formatted(date: .abbreviated, time: .omitted)
        let text = remaining == 0 ? "Alle punkter behandlet" : "\(remaining) af \(items.count) afventer gennemgang"
        self.init(source: .dayPlan, owner: owner, key: plan.id, group: group, title: "Dagsplan · " + day,
                  status: text, channel: "iPhone", updated: plan.start)
    }

    init(_ record: CaseTracker) {
        let hasReply = record.replies.last.map { $0.id != record.lastRespondedReplyID } ?? false
        let needsInput = record.mail == nil || record.checkError != nil || hasReply || (record.deadline.map { $0 <= Date.now } ?? false)
        self.init(source: .trackedCase, owner: record.botID, key: record.id,
                  group: record.completedAt != nil ? .done : (needsInput ? .decision : .waiting),
                  title: record.title, status: record.stateTitle, channel: "Sag", updated: record.updated)
    }
}

/// Keep only filenames and record keys in the tab. Load the selected document in
/// its owner's workspace when opened. No transcript or document text is indexed.
private struct DeskFileInfo: Identifiable, Sendable {
    let owner: UUID
    let key: UUID
    let name: String
    let updated: Date
    var id: String { owner.uuidString + ":" + key.uuidString }
}

private struct DeskWorkspaceIndex: Sendable {
    var tasks: [DeskWorkItem] = []
    var files: [DeskFileInfo] = []
    var unreadable = false

    static func read(_ ids: Set<UUID>, running: [UUID: UUID], browsing: Set<UUID>) -> Self {
        var index = Self()
        for owner in ids {
            do {
                let snapshot = try AgentWorkspace(botID: owner).load()
                index.tasks += snapshot.jobs.filter { $0.state != .cancelled }.map {
                    DeskWorkItem($0, owner: owner, active: running[owner] == $0.id || ($0.kind == .browser && browsing.contains($0.id)))
                }
                index.files += snapshot.files.map { DeskFileInfo(owner: owner, key: $0.id, name: $0.name, updated: $0.updated) }
            } catch { index.unreadable = true }
            do { index.tasks += try DayPlan.Store(botID: owner).load().compactMap { DeskWorkItem($0, owner: owner) } }
            catch { index.unreadable = true }
        }
        index.files.sort { $0.updated > $1.updated }
        return index
    }
}
