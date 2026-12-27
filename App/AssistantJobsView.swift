import SwiftUI
import AVKit

@MainActor struct AssistantJobsView: View {
    let owner: UUID
    let api: LiveAPI?
    let taskID: UUID?
    @ObservedObject private var jobs = AssistantJobs.shared
    @StateObject private var workspace: AgentWorkspaceRunner
    @State private var expanded = false
    @State private var selectedWorkspaceJob: AgentWorkspace.Job?
    @State private var showAllAfterWorkReview = false
    private var records: [AssistantJobRecord] { jobs.records.filter { $0.owner == owner } }
    private var workspaceJob: AgentWorkspace.Job? {
        workspace.snapshot.jobs.first { $0.id == workspace.active }
            ?? workspace.snapshot.jobs.last { $0.kind == .document || $0.kind == .research }
    }

    init(owner: UUID, api: LiveAPI?, taskID: UUID? = nil) {
        self.owner = owner; self.api = api; self.taskID = taskID
        _workspace = StateObject(wrappedValue: AgentWorkspaceRunner.shared(for: owner))
    }

    var body: some View {
        if owner != VillageBot.lumiID { PhoneAgentTaskButton(owner: owner, api: api, taskID: taskID) }
        else { legacyBody }
    }
    private var legacyBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            AssistantWatchButton(owner: owner, api: api)
            Button {
                if let workspaceJob { selectedWorkspaceJob = workspaceJob }
                else { expanded = true }
            } label: {
                HStack {
                    if workspace.active != nil { ProgressView().accessibilityHidden(true) }
                    else { Image(systemName: "checklist") }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workspaceJob.map { String($0.prompt.prefix(70)) } ?? "Opgaver og resultater")
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                        if let workspaceJob {
                            Text(workspaceJob.result.isEmpty ? workspaceJob.state.title : workspaceJob.result)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        } else if let message = records.first?.message {
                            Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(); Image(systemName: "chevron.right")
                }.padding(12).frame(minHeight: 44)
            }.buttonStyle(.plain).fadedGlassSurface(radius: 16)
                .accessibilityAddTraits(.updatesFrequently)
                .contextMenu { Button("Alle opgaver og resultater", systemImage: "list.bullet") { expanded = true } }
        }
        .sheet(isPresented: $expanded) {
            NavigationStack {
                UnifiedTasksView(api: api, owner: owner)
                    .toolbar { Button("Luk") { expanded = false } }
            }
        }
        .sheet(item: $selectedWorkspaceJob, onDismiss: {
            if showAllAfterWorkReview { showAllAfterWorkReview = false; expanded = true }
        }) { job in
            let bot = VillageBot.list(from: MigratedAppData.shared.villageBots).first { $0.id == owner }
                ?? VillageBot(id: owner, name: "Agent")
            NavigationStack {
                AgentWorkReviewView(bot: bot, model: PhoneModels.readyTextModel(for: owner),
                                    storage: workspace.storage, jobID: job.id,
                                    resume: { id in workspace.run(id, bot: bot, api: api, model: PhoneModels.readyTextModel(for: owner)) })
                    .toolbar {
                        Button("Alle opgaver") { showAllAfterWorkReview = true; selectedWorkspaceJob = nil }
                        Button("Luk") { selectedWorkspaceJob = nil }
                    }
            }
        }
    }
}

@MainActor struct UnifiedTasksView: View {
    let api: LiveAPI?
    var owner: UUID? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @ObservedObject private var chat = AssistantJobs.shared
    @ObservedObject private var studio = SongStudioSession.shared
    @ObservedObject private var phone = PhoneSongStudio.shared
    @ObservedObject private var audio = MusicWorkbench.shared
    @State private var workspaceItems: [UnifiedTaskItem] = []
    @State private var notice: String?
    @State private var scope = UnifiedTaskItem.Scope.all
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    private var bots: [VillageBot] {
        let profiles = (try? MigratedAppData.shared.loadBots().get()) ?? []
        return profiles.filter { owner == nil ? $0.id != VillageBot.lumiID : $0.id == owner }
    }
    private func items(for profiles: [VillageBot]) -> [UnifiedTaskItem] {
        let allowed = Set(profiles.map(\.id)).union([ChatView.mainPreferenceOwnerID])
        var values = workspaceItems
        for job in chat.records where allowed.contains(job.owner) {
            let state: UnifiedTaskItem.State = switch job.state {
            case .queued: .queued
            case .running: .working
            case .waiting: .waiting
            case .completed: .completed
            case .failed: .failed
            case .stopped: .stopped
            }
            values.append(.init(id: (job.isVideo ? "video:" : "song:") + job.id.uuidString, source: job.isVideo ? .video : .song, key: job.id, owner: job.owner,
                title: job.title, detail: job.message, phone: job.phone, state: state, created: job.created))
        }
        if owner == nil {
            let sources = phone.songs.map { ($0, true) } + (studio.catalog?.jobs ?? []).map { ($0, false) }
            for (job, local) in sources where job.state != "removed" {
                let waiting = !local && (api?.queueTargetID != studio.connectionID || api == nil || studio.pcStatusUnavailable)
                let state = UnifiedTaskItem.State.song(job.state, hasStatus: !waiting)
                let chatOwner = chat.records.first { $0.id == job.id && $0.phone == local && !$0.isVideo }?.owner
                if let chatOwner, !allowed.contains(chatOwner) { continue }
                values.append(.init(id: "song:" + job.id.uuidString, source: .song, key: job.id, owner: chatOwner,
                    title: job.title, detail: state == .waiting && waiting ? "Afventer status fra PC’en" : job.notice, phone: local, state: state,
                    created: Date(timeIntervalSince1970: job.created)))
            }
            if audio.busy || audio.result != nil {
                values.append(.init(id: "audio:current", source: .audio, key: nil, owner: nil,
                    title: audio.source?.title ?? "Lydværksted", detail: audio.status, phone: true,
                    state: audio.busy ? .working : .completed, created: .distantFuture))
            }
        }
        return UnifiedTaskItem.merged(values, owner: owner).filter {
            $0.owner.map(allowed.contains) ?? true
        }
    }
    var body: some View {
        let profiles = bots
        let allItems = items(for: profiles)
        let visibleItems = allItems.filter(scope.includes)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if !allItems.isEmpty { filters(allItems) }
                if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary).transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion)) }
                if visibleItems.isEmpty && notice == nil {
                    if allItems.isEmpty {
                        FadedEmptyState(icon: "tray", title: "Ingen opgaver endnu", detail: "Her finder du dine opgaver, sange og videoer.")
                    } else {
                        FadedEmptyState(icon: "line.3.horizontal.decrease", title: "Ingen opgaver i dette udvalg",
                                        detail: "Vælg en anden status for at se resten.", actionTitle: "Vis alle") { scope = .all }
                    }
                }
                ForEach(visibleItems) { item in
                    FadedCard(size: .compact) {
                        VStack(alignment: .leading, spacing: 10) {
                            NavigationLink { destination(item) } label: {
                                taskLabel(item, botName: profiles.first(where: { $0.id == item.owner })?.name)
                            }
                            .buttonStyle(MusePress())
                            .accessibilityHint("Åbn opgaven og se detaljer")
                            if !item.detail.isEmpty && item.detail != item.title && item.detail != item.state.title {
                                Text(item.detail).font(.subheadline).foregroundStyle(palette.secondary)
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                            }
                            mediaControls(for: item)
                        }
                    }
                }
            }.animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: visibleItems.isEmpty)
            .padding(20).frame(maxWidth: 680).frame(maxWidth: .infinity)
        }.background { FadedBackground() }.navigationTitle("Opgaver og resultater").navigationBarTitleDisplayMode(.inline)
            .refreshable { await refresh() }
            .task(id: phase) {
                guard phase == .active else { return }
                while !Task.isCancelled && phase == .active {
                    await refresh()
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
    }

    @ViewBuilder private func mediaControls(for item: UnifiedTaskItem) -> some View {
        if item.source == .song || item.source == .video, let record = chat.records.first(where: {
            $0.id == item.key && $0.owner == item.owner && $0.phone == item.phone && $0.isVideo == (item.source == .video)
        }) {
            if record.active && (item.state == .queued || item.state == .working || item.state == .waiting) {
                Button(record.phone ? "Stop" : "Stop statusvisning") { chat.stop(record) }.frame(minHeight: 44)
            }
            if record.state == .waiting && item.state == .waiting {
                Button("Hent PC-status") { chat.resume(record, api: api) }
                    .disabled(!chat.canResume(record, api: api)).frame(minHeight: 44)
            }
            if !record.isVideo, let track = record.trackID, chat.mediaFile(record) != nil {
                Button("Afspil resultat", systemImage: "play.fill") {
                    MusicPlayer.shared.play(.init(id: track, title: record.title, artist: "Skabt i FadedAI"))
                }.frame(minHeight: 44)
            }
        }
    }

    private func filters(_ all: [UnifiedTaskItem]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(UnifiedTaskItem.Scope.allCases, id: \.self) { choice in
                    let count = all.filter(choice.includes).count
                    if count > 0 || choice == scope {
                        FadedChip("\(choice.rawValue) · \(count)", accent: palette.iris, selected: scope == choice) {
                            scope = choice
                        }
                    }
                }
            }
        }
    }

    private func taskLabel(_ item: UnifiedTaskItem, botName: String?) -> some View {
        let icon = switch item.source {
        case .workspace: "doc.on.doc"
        case .browser: "globe"
        case .video: "video"
        case .song: "music.mic"
        case .audio: "headphones"
        }
        let badge: (String, Color) = switch item.state {
        case .working: ("bolt.fill", palette.cyan)
        case .queued: ("list.bullet", palette.secondary)
        case .waiting: ("clock", palette.warning)
        case .failed: ("exclamationmark.triangle.fill", palette.coral)
        case .completed: ("checkmark.circle.fill", palette.green)
        case .stopped: ("stop.circle", palette.secondary)
        }
        let device = item.phone ? "iPhone" : "PC"
        return HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize, let artwork = MusePlace.buttonImage(icon, palette: palette) {
                MuseThumbnail(image: artwork, height: 72, radius: 12).frame(width: 76)
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(item.state.title, systemImage: badge.0)
                    .font(.caption.bold()).foregroundStyle(badge.1).accessibilityAddTraits(.updatesFrequently)
                    .contentTransition(reduceMotion || calmMotion ? .identity : .opacity)
                    .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.18), value: item.state)
                Text(item.title).font(.headline).foregroundStyle(palette.text).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(device + (botName.map { " · " + $0 } ?? "")).font(.caption).foregroundStyle(palette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(palette.secondary).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private func destination(_ item: UnifiedTaskItem) -> some View {
        if let id = item.key, let bot = item.owner, item.source == .video || item.source == .song,
           let job = chat.records.first(where: { $0.id == id && $0.owner == bot && $0.phone == item.phone && $0.isVideo == (item.source == .video) }),
           let thread = job.threadID {
            ScrollView {
                ChatMediaResult(id: id, owner: bot, thread: thread, api: api).padding()
            }.background { FadedBackground() }.navigationTitle(item.source == .video ? "Video" : "Sang")
        } else if item.source == .song, let id = item.key {
            let record = chat.records.first { $0.id == id && $0.owner == item.owner && $0.phone == item.phone }
            let pcJob = item.phone ? nil : studio.catalog?.jobs.first { $0.id == id }
            let target = record?.pcTarget ?? (pcJob == nil ? nil : studio.connectionID)
            SongResultView(selection: .init(id: id, title: item.title, pcTarget: target, snapshot: pcJob), api: api)
        }
        else if item.source == .audio { MusicWorkbenchView(onPhone: true) }
        else if let bot = bots.first(where: { $0.id == item.owner }) {
            if let id = item.key {
                let runner = AgentWorkspaceRunner.shared(for: bot.id)
                let model = PhoneModels.readyTextModel(for: bot.id)
                AgentWorkReviewView(bot: bot, model: model, storage: runner.storage, jobID: id,
                                    resume: { requested in
                                        guard requested == id, runner.storage.botID == bot.id,
                                              let current = bots.first(where: { $0.id == bot.id }),
                                              let saved = try? runner.storage.load().jobs.first(where: { $0.id == requested }),
                                              saved.state != .running, saved.state != .completed, saved.state != .cancelled else {
                                            notice = "Opgaven kan ikke genoptages. Opdatér oversigten."
                                            return
                                        }
                                        runner.refresh()
                                        runner.run(requested, bot: current, api: api, model: model)
                                    })
            }
            else { Text("Opgaven mangler sit id og kan ikke genoptages.") }
        } else { Text("Agenten findes ikke længere. Resultatet er bevaret i arbejdsrummets lokale filer.") }
    }
    private func refresh() async {
        let ids = bots.map(\.id).filter { owner == nil || $0 == owner }
        do {
            let values = try await Task.detached(priority: .utility) {
                try ids.flatMap { id -> [UnifiedTaskItem] in
                    try AgentWorkspace(botID: id).load().jobs.map { job in
                        let state: UnifiedTaskItem.State = switch job.state {
                        case .queued: .queued
                        case .running: .working
                        case .paused, .waitingForPC, .checking: .waiting
                        case .completed: .completed
                        case .failed: .failed
                        case .cancelled: .stopped
                        }
                        return .init(id: "workspace:\(id):\(job.id)", source: job.kind == .browser ? .browser : .workspace, key: job.id,
                            owner: id, title: String(job.prompt.prefix(160)), detail: job.result.isEmpty ? job.state.title : String(job.result.prefix(600)),
                            phone: job.kind != .computer, state: state, created: job.created)
                    }
                }
            }.value
            guard !Task.isCancelled else { return }
            workspaceItems = values; notice = nil
        } catch { notice = "Nogle arbejdsrumsopgaver kunne ikke læses. Prøv at åbne agentens arbejdsrum." }
        if let api { await studio.pollPC(api) }
    }
}

extension ChatView {
    func handleMediaJob(_ message: String, source: ReplySource) -> Bool {
        guard !demo, task == nil, stagedPhoto == nil, imageRevision == nil, attachedNote == nil, attachedQuote == nil,
              let kind = ChatMediaKind.detect(message), kind != .picture else { return false }
        guard source == .pc || source == .phone else { chatNotice = "Vælg iPhone eller PC til video og musik."; return true }
        do {
            let id = try AssistantJobs.shared.startMedia(kind, owner: preferenceOwnerID, thread: sessionID,
                prompt: message, phone: source == .phone, api: api as? LiveAPI, context: workingContext(for: source))
            var turn = ChatTurn(prompt: message, createdAt: .now)
            turn.source = source == .phone ? "Telefon" : "PC"
            turn.agentOwnerID = preferenceOwnerID
            turn.mediaJobID = id
            turn.reply = kind.rawValue + " fra chatten"
            chatNotice = nil
            turns.append(turn); draft = ""; savedDraft = ""; composerFocused = false; dictation.stop(); save()
        } catch { chatNotice = error.localizedDescription }
        return true
    }
}

extension AgentPhoneChat {
    func canStartWorkspaceTask(_ message: String) -> Bool {
        guard keepHistory, bot.id != VillageBot.lumiID, !web, !answerAsCard, attachedPhoto == nil else { return false }
        if nextDocument != nil {
            return AgentDocumentDeadline.requested(in: message) &&
                message.range(of: #"(?i)\bog\b.+\b(?:påmindelse|mind mig)\b"#, options: .regularExpression) != nil
        }
        return AgentWorkspace.directTask(message) != nil
    }

    func handleWorkspaceRequest(_ message: String) -> Bool {
        guard running == nil, canStartWorkspaceTask(message) else { return false }
        let runner = AgentWorkspaceRunner.shared(for: bot.id)
        guard runner.active == nil else {
            notice = "Agenten arbejder allerede. Åbn opgavekortet for at se status eller sætte opgaven på pause."
            return true
        }
        let command = AgentWorkspace.directTask(message)
        let model = PhoneModels.isReady(selectedModel) ? selectedModel : PhoneModels.readyTextModel(for: bot.id)
        if command?.kind == .research && !AgentInternetTools.phoneWebAvailable {
            notice = "Vælg en tjeneste under Internet uden PC for at gemme kilder direkte. Du kan også bruge Agentbrowseren."
            return true
        }
        if command?.kind == .document && !PhoneModels.isReady(model) {
            notice = "Vælg eller hent en telefonmodel for at skrive dokumentet lokalt."
            return true
        }
        do {
            let job: AgentWorkspace.Job
            if let document = nextDocument {
                let evidence = AgentWorkspaceRunner.deadlines(in: document)
                guard !evidence.isEmpty else { return answerDocumentDeadline(message) }
                var file = AgentWorkspace.File(id: UUID(), name: String(document.name.prefix(160)),
                    text: evidence.map { $0.quote + " (" + $0.citation + ")" }.joined(separator: "\n"), updated: .now)
                file.deadlines = evidence
                job = try runner.storage.enqueue(message, kind: .document, inputFileID: file.id,
                                                 recipe: .deadlines, importedFile: file)
                nextDocument = nil
                if document.id == sharedAttachment?.document.id { sharedAttachment?.onUse() }
            } else if let command {
                job = try runner.storage.enqueue(command.input, kind: command.kind, phoneOnly: true)
            } else { return false }
            runner.refresh()
            // This local task has its own lifecycle outside the chat view.
            runner.run(job.id, bot: bot, api: nil, model: model)
            let detail = job.kind == .research ? "Jeg undersøger det over telefonens internet." : "Jeg arbejder på denne iPhone."
            let turn = PrivateChatTurn(prompt: message, reply: detail + " Følg opgaven under skrivefeltet.",
                                       source: "iPhone", botID: bot.id)
            turns.append(turn)
            do { try MigratedAppData.shared.saveRegularStudioTurns(MigratedAppData.shared.regularStudioTurns() + [turn]) }
            catch { AppDiagnostics.record(error) }
            draft = ""; composerFocused = false; appleDictation.stop(); speech.stop(); saveDraft()
            notice = nil
        } catch { notice = error.localizedDescription }
        return true
    }

    func handleMediaJob(_ message: String, source: Source) -> Bool {
        guard keepHistory, running == nil, nextDocument == nil, attachedPhoto == nil, imageRevision == nil,
              let kind = ChatMediaKind.detect(message), kind != .picture else { return false }
        guard source == .pc || source == .phone else { notice = "Vælg iPhone eller PC til video og musik."; return true }
        do {
            let id = try AssistantJobs.shared.startMedia(kind, owner: bot.id, thread: transcriptSessionID,
                prompt: message, phone: source == .phone, api: api, context: chatWorkingContext(source: source))
            var turn = PrivateChatTurn(prompt: message, reply: kind.rawValue + " fra chatten", source: source.rawValue, botID: bot.id)
            turn.mediaJobID = id
            notice = nil
            turns.append(turn)
            persistChatTurn(turn)
            draft = ""; composerFocused = false; appleDictation.stop(); saveDraft()
        } catch { notice = error.localizedDescription }
        return true
    }
}

/// The journal owns the task. This view only opens a verified, locally stored result.
@MainActor struct ChatMediaResult: View {
    let id: UUID
    let owner: UUID
    let thread: UUID
    let api: LiveAPI?
    @ObservedObject private var jobs = AssistantJobs.shared
    @ObservedObject private var songSession = SongStudioSession.shared
    @ObservedObject private var phoneSongs = PhoneSongStudio.shared
    @Environment(\.scenePhase) private var phase
    @State private var player: AVPlayer?
    @State private var showSongRevision = false
    @State private var removing = false
    @State private var remote = false
    @State private var pending = false
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let job = jobs.records.first(where: { $0.id == id && $0.belongs(to: owner, thread: thread) }) {
                Label(job.title, systemImage: job.isVideo ? "film" : "music.note").font(.headline)
                if job.active {
                    ProgressView(job.message)
                    Button(job.phone ? "Stop" : "Stop statusvisning") { jobs.stop(job) }
                } else if job.state == .completed {
                    result(job)
                } else {
                    Text(job.message)
                    if job.state == .waiting {
                        Button("Hent PC-status") { jobs.resume(job, api: api) }
                            .disabled(!jobs.canResume(job, api: api))
                        if api?.queueTargetID != job.pcTarget { Text("Forbind den samme PC igen.").font(.caption) }
                    }
                }
                if let notice { Text(notice).font(.footnote) }
                if !job.active && job.state != .waiting && jobs.mediaFile(job) == nil &&
                    (job.phone || job.state != .completed || job.pcRemoved == true) {
                    Button("Fjern opgaven fra oversigten") { jobs.hide(job) }
                }
            } else { Text("Resultatet er ikke tilgængeligt i denne samtale.") }
        }
        .onDisappear { pause() }
        .onChange(of: phase) { _, value in if value != .active { pause() } }
        .buttonStyle(.borderless)
        .sheet(isPresented: $showSongRevision) { SongRevisionChat(api: api) }
    }

    @ViewBuilder private func result(_ job: AssistantJobRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let file = jobs.mediaFile(job) {
                if let player {
                    VideoPlayer(player: player).frame(height: job.isVideo ? 190 : 100)
                        .onDisappear { player.pause() }
                    Button("Luk afspiller") { pause() }
                } else {
                    Button(job.isVideo ? "Afspil video" : "Afspil sang", systemImage: "play.fill") {
                        guard jobs.mediaFile(job) == file else { notice = "Filen er ikke tilgængelig."; return }
                        let next = AVPlayer(url: file)
                        player = next
                        next.play()
                    }.frame(minHeight: 44)
                }
                ShareLink(item: file) { Label("Hent en kopi", systemImage: "square.and.arrow.up").frame(minHeight: 44) }
                if job.isVideo {
                    // Samme overførselsknap som videostudierne bruger på
                    // deres resultater. Den viser sig kun, når filen reelt
                    // ligger i videostudiets outputmappe med et UUID-navn
                    // (chatvideoer gemmes præcis sådan), importerer en kopi
                    // til Klip og åbner klipredigeringen med netop den kopi.
                    // Originalen i tråden ændres ikke.
                    StudioClipTransferButton(url: file, title: job.title, onPause: { pause() })
                }
                if !job.isVideo, let song = songJob(for: job) {
                    Button("Ret i chat", systemImage: "pencil") {
                        pause()
                        // Samme kald og samme mønster som SongResultView:
                        // vælg netop denne sang som revisionskilde, og
                        // præsentér revisionsarket herfra med opensSheet:
                        // false, fordi showRevision-arket kun er monteret
                        // på SongStudioView. chooseRevision afviser selv
                        // ufærdige sange og travle motorer; så åbnes intet.
                        if songSession.chooseRevision(song, prefersPhone: api == nil, opensSheet: false) {
                            showSongRevision = true
                        }
                    }.frame(minHeight: 44)
                    .disabled(songSession.busy || phoneSongs.busy)
                }
                Button("Slet fra iPhone", role: .destructive) { remote = false; removing = true }.frame(minHeight: 44)
            } else { Text(job.removed == true ? "Slettet fra iPhone." : "Filen findes ikke længere på iPhone.") }
            if !job.phone && job.pcRemoved != true {
                Button("Slet fra PC", role: .destructive) { remote = true; removing = true }
                    .disabled(api?.queueTargetID != job.pcTarget).frame(minHeight: 44)
                if api?.queueTargetID != job.pcTarget { Text("Forbind den samme PC for at slette dér.").font(.caption) }
            }
        }.disabled(pending)
        .confirmationDialog(remote ? "Slet fra PC?" : "Slet fra iPhone?", isPresented: $removing, titleVisibility: .visible) {
            Button(remote ? "Slet fra PC" : "Slet fra iPhone", role: .destructive) {
                notice = nil
                if remote, let api {
                    pending = true
                    Task {
                        defer { pending = false }
                        do { try await jobs.deleteRemoteMedia(job, owner: owner, thread: thread, api: api) }
                        catch { notice = "PC-sletningen kunne ikke bekræftes. Kontrollér filen på PC’en." }
                    }
                } else if !remote {
                    pause()
                    do { try jobs.deleteMedia(job, owner: owner, thread: thread) }
                    catch { notice = error.localizedDescription }
                }
            }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text(remote ? "Kun resultatet på PC’en slettes. Kopier på iPhone bevares." :
                (job.isVideo ? "Fjerner også videoen fra studiet. Kopier andre steder bevares." :
                 "Fjerner også sangen fra biblioteket, favoritter og spillelister. Andre kopier bevares."))
        }
    }

    /// Samme sangopslag i samme rækkefølge som SongResultView.job og
    /// AssistantMediaRevision.prepare bruger: telefonens sange, PC-kataloget
    /// og til sidst den gemte jobbeskrivelse ved lydfilen. Finder opslaget
    /// ingen sang til jobbet, vises der ingen Ret-knap — der gættes ikke.
    private func songJob(for job: AssistantJobRecord) -> SongJob? {
        guard !job.isVideo else { return nil }
        if let song = phoneSongs.songs.first(where: { $0.id == job.id }) { return song }
        if let song = songSession.catalog?.jobs.first(where: { $0.id == job.id }) { return song }
        return SongLibrary().storedJob(SongLibrary.trackID(job.id))
    }

    private func pause() { player?.pause(); player = nil }
}
