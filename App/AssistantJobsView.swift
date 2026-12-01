import SwiftUI

struct AssistantJobsView: View {
    let owner: UUID
    let api: LiveAPI?
    @ObservedObject private var jobs = AssistantJobs.shared
    @State private var expanded = false
    private var records: [AssistantJobRecord] { jobs.records.filter { $0.owner == owner } }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AssistantWatchButton(owner: owner, api: api)
            Button { expanded = true } label: {
                HStack {
                    Image(systemName: "checklist")
                    Text(records.first?.message ?? "Opgaver og resultater").font(.subheadline).lineLimit(2)
                    Spacer(); Image(systemName: "chevron.right")
                }.padding(12).frame(minHeight: 44)
            }.buttonStyle(.plain).fadedGlassSurface(radius: 16)
        }
        .sheet(isPresented: $expanded) {
            NavigationStack {
                UnifiedTasksView(api: api, owner: owner)
                    .toolbar { Button("Luk") { expanded = false } }
            }
        }
    }
}

@MainActor struct UnifiedTasksView: View {
    let api: LiveAPI?
    var owner: UUID? = nil
    @ObservedObject private var chat = AssistantJobs.shared
    @ObservedObject private var studio = SongStudioSession.shared
    @ObservedObject private var phone = PhoneSongStudio.shared
    @ObservedObject private var audio = MusicWorkbench.shared
    @State private var workspaceItems: [UnifiedTaskItem] = []
    @State private var notice: String?
    @State private var onlyActive = false
    private var bots: [VillageBot] { VillageBot.list(from: MigratedAppData.shared.villageBots) }
    private var items: [UnifiedTaskItem] {
        var values = workspaceItems
        for job in chat.records {
            let state: UnifiedTaskItem.State = switch job.state {
            case .queued, .running: .working
            case .waiting: .waiting
            case .completed: .completed
            case .failed: .failed
            case .stopped: .stopped
            }
            values.append(.init(id: "song:" + job.id.uuidString, source: .song, key: job.id, owner: job.owner,
                title: job.title, detail: job.message, phone: job.phone, state: state, created: job.created))
        }
        if owner == nil {
            for job in phone.songs + (studio.catalog?.jobs ?? []) where job.state != "removed" {
                let state: UnifiedTaskItem.State = job.state == "completed" ? .completed : job.state == "failed" ? .failed : .working
                let chatOwner = chat.records.first { $0.id == job.id }?.owner
                values.append(.init(id: "song:" + job.id.uuidString, source: .song, key: job.id, owner: chatOwner,
                    title: job.title, detail: job.notice, phone: phone.songs.contains { $0.id == job.id }, state: state,
                    created: Date(timeIntervalSince1970: job.created)))
            }
            if audio.busy || audio.result != nil {
                values.append(.init(id: "audio:current", source: .audio, key: nil, owner: nil,
                    title: audio.source?.title ?? "Lydværksted", detail: audio.status, phone: true,
                    state: audio.busy ? .working : .completed, created: .distantFuture))
            }
        }
        return UnifiedTaskItem.merged(values, owner: owner).filter { !onlyActive || $0.state.priority < 2 }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                FadedSectionHeader("Alt dit arbejde", detail: "Arbejdsrum, browser, chat og musik samlet. Åbn en opgave for at se eller fortsætte arbejdet.")
                Toggle("Kun igangværende og ventende", isOn: $onlyActive)
                if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                if items.isEmpty { FadedCard { FadedDetailText("Her kommer opgaver og færdige resultater frem. At åbne oversigten starter ingen ny opgave.") } }
                ForEach(items) { item in
                    FadedCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(item.title).font(.headline).lineLimit(2)
                            Label(item.state.title, systemImage: item.state == .working ? "circle.dotted" : item.state == .completed ? "checkmark.circle" : "clock")
                                .font(.subheadline).accessibilityAddTraits(.updatesFrequently)
                            Text((item.phone ? "På iPhone" : "På PC") + ownerName(item)).font(.caption).foregroundStyle(.secondary)
                            Text(item.detail).font(.subheadline).lineLimit(5)
                            NavigationLink("Åbn opgaven", destination: destination(item)).frame(minHeight: 44)
                            if let record = chat.records.first(where: { $0.id == item.key }) {
                                if record.active { Button(record.phone ? "Stop" : "Stop statusvisning") { chat.stop(record) }.frame(minHeight: 44) }
                                if record.state == .waiting { Button("Hent PC-status") { chat.resume(record, api: api) }.disabled(api?.queueTargetID != record.pcTarget).frame(minHeight: 44) }
                                if let track = record.trackID, record.state == .completed {
                                    Button("Afspil resultat", systemImage: "play.fill") { MusicPlayer.shared.play(.init(id: track, title: record.title, artist: "Skabt i FadedAI")) }.frame(minHeight: 44)
                                }
                            }
                        }
                    }
                }
            }.padding(20).frame(maxWidth: 680).frame(maxWidth: .infinity)
        }.background { FadedBackground() }.navigationTitle("Opgaver og resultater").navigationBarTitleDisplayMode(.inline)
            .refreshable { await refresh() }
            .task {
                while !Task.isCancelled {
                    await refresh()
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
    }
    private func ownerName(_ item: UnifiedTaskItem) -> String {
        bots.first(where: { $0.id == item.owner }).map { " · " + $0.name } ?? ""
    }
    @ViewBuilder private func destination(_ item: UnifiedTaskItem) -> some View {
        if item.source == .song { SongStudioView(api: api) }
        else if item.source == .audio { MusicWorkbenchView(onPhone: true) }
        else if let bot = bots.first(where: { $0.id == item.owner }) {
            if item.source == .browser { AgentBrowserView(bot: bot, model: PhoneModels.readyTextModel(for: bot.id)) }
            else { AgentWorkspaceView(bot: bot, api: api, model: PhoneModels.readyTextModel(for: bot.id)) }
        } else { Text("Agenten findes ikke længere. Resultatet er bevaret i arbejdsrummets lokale filer.") }
    }
    private func refresh() async {
        let ids = bots.map(\.id).filter { owner == nil || $0 == owner }
        do {
            let values = try await Task.detached(priority: .utility) {
                try ids.flatMap { id -> [UnifiedTaskItem] in
                    try AgentWorkspace(botID: id).load().jobs.map { job in
                        let state: UnifiedTaskItem.State = switch job.state {
                        case .queued, .running: .working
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
    func handleSongJob(_ message: String) -> Bool {
        guard !demo, task == nil, stagedPhoto == nil, imageRevision == nil, attachedNote == nil, attachedQuote == nil,
              AssistantSongRequest.accepts(message) else { return false }
        do {
            let receipt = try AssistantJobs.shared.startSong(owner: preferenceOwnerID, original: message,
                context: AssistantContextStore.shared.current, api: api as? LiveAPI)
            var turn = ChatTurn(prompt: message, createdAt: .now); turn.reply = receipt
            turns.append(turn); draft = ""; savedDraft = ""; composerFocused = false; dictation.stop(); save()
        } catch { chatNotice = error.localizedDescription }
        return true
    }
}

extension AgentPhoneChat {
    func handleSongJob(_ message: String) -> Bool {
        guard keepHistory, running == nil, nextDocument == nil, attachedPhoto == nil,
              AssistantSongRequest.accepts(message) else { return false }
        do {
            let receipt = try AssistantJobs.shared.startSong(owner: bot.id, original: message,
                context: AssistantContextStore.shared.current, api: api)
            let turn = PrivateChatTurn(prompt: message, reply: receipt, botID: bot.id)
            turns.append(turn); draft = ""; composerFocused = false; appleDictation.stop(); saveDraft()
            try MigratedAppData.shared.saveRegularStudioTurns(MigratedAppData.shared.regularStudioTurns() + [turn])
        } catch { notice = error.localizedDescription }
        return true
    }
}
