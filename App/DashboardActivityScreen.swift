import SwiftUI

struct AttentionQueue: Decodable {
    struct Video: Decodable, Identifiable {
        let id: String
        let previewReady: Bool
    }
    struct Mail: Decodable {
        let botID: UUID
        let appointments: [MailAppointmentState.Appointment]
    }

    let code: [CodeBatchList.Job]
    let video: [Video]
    let mail: Mail?
}

@MainActor struct DashboardAttentionView: View {
    let api: LiveAPI?
    let openVideoJobs: () -> Void
    @Environment(\.scenePhase) private var phase
    @AppStorage("fadedai.phone-job.applied") private var applied = ""
    @State private var queue: AttentionQueue?
    @State private var notice: String?
    @State private var queueTargetID: String?
    @State private var loadID = UUID()
    @State private var local: [LocalApproval] = []
    @State private var localReadIssue = false

    private struct LocalApproval: Identifiable {
        let bot: VillageBot
        let job: AgentWorkspace.Job
        var id: UUID { job.id }
    }

    var body: some View {
        List {
            if localReadIssue {
                RetryNotice(message: "Nogle lokale godkendelser kunne ikke læses.") { reloadLocal() }.museRowSurface()
            }
            if !local.isEmpty {
                Section("På denne iPhone") {
                    ForEach(local) { item in
                        NavigationLink {
                            AgentWorkReviewView(bot: item.bot, model: PhoneModels.readyTextModel(for: item.bot.id),
                                storage: AgentWorkspace(botID: item.bot.id), jobID: item.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(item.job.prompt, systemImage: "bell.badge").lineLimit(2)
                                Text("\(item.bot.name) · \(item.job.reminders?.count ?? 0) til godkendelse")
                                    .font(.caption).foregroundStyle(.secondary)
                            }.frame(minHeight: 44)
                        }
                    }
                }.museRowSurface()
            }
            if let api, let queue, queueTargetID == api.queueTargetID {
                entries(queue, api: api)
            } else if api == nil {
                FadedDetailText(local.isEmpty && !localReadIssue
                    ? "Ingen lokale godkendelser. Forbind PC’en for at se dens kø."
                    : "Forbind PC’en for også at se dens kø.").museRowSurface()
            } else if let notice {
                RetryNotice(message: notice) { Task { await reload() } }.museRowSurface()
            } else {
                ProgressView("Tjekker godkendelser på din PC…").museRowSurface()
            }
        }
        .musePageSurface()
        .navigationTitle("Afventer dig")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { reloadLocal(); await reload() }
        .onReceive(NotificationCenter.default.publisher(for: AgentWorkspaceRunner.changed)) { _ in reloadLocal() }
        .task(id: "\(api?.queueTargetID ?? ""):\(phase == .active)") {
            guard phase == .active else { return }
            reloadLocal()
            await reload()
        }
        .privacySensitive()
    }

    @ViewBuilder private func entries(_ queue: AttentionQueue, api: LiveAPI) -> some View {
        let proposals = mailEntries(queue.mail)
        if queue.code.isEmpty && queue.video.isEmpty && proposals.isEmpty && local.isEmpty && !localReadIssue {
            ContentUnavailableView("Intet afventer dig", systemImage: "checkmark.circle")
        }
        if !queue.code.isEmpty {
            Section("Code Bot") {
                ForEach(queue.code) { job in
                    NavigationLink {
                        BatchProposalView(api: api, id: job.id)
                    } label: { Label(job.goal, systemImage: "chevron.left.forwardslash.chevron.right").frame(minHeight: 44) }
                }
            }.museRowSurface()
        }
        if !queue.video.isEmpty {
            Section("Video Studio") {
                ForEach(queue.video) { video in
                    NavigationLink {
                        VideoReviewScreen(api: api, resumeID: video.id, onFinished: openVideoJobs)
                    } label: {
                        Label(video.previewReady ? "Se videoprøve" : "Gennemgå speak", systemImage: "film")
                            .frame(minHeight: 44)
                    }
                }
            }.museRowSurface()
        }
        if let botID = queue.mail?.botID,
           let bot = VillageBot.list(from: MigratedAppData.shared.villageBots).first(where: { $0.id == botID }),
           !proposals.isEmpty {
            Section("Gmail-aftaler") {
                ForEach(proposals) { appointment in
                    NavigationLink {
                        MailAppointmentsView(api: api, bot: bot, appointmentID: appointment.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(appointment.title, systemImage: "calendar")
                            if let date = appointment.date { Text(date, format: .dateTime.day().month().hour().minute()).font(.caption) }
                        }.frame(minHeight: 44)
                    }
                }
            }.museRowSurface()
        } else if !proposals.isEmpty {
            FadedDetailText("Mailforslagene tilhører en agent, der mangler på denne iPhone.").museRowSurface()
        }
    }

    private func reloadLocal() {
        let bots = VillageBot.list(from: MigratedAppData.shared.villageBots).filter { $0.id != VillageBot.lumiID }
        var approvals: [LocalApproval] = []
        var hadIssue = false
        for bot in bots {
            do {
                let jobs = try AgentWorkspace(botID: bot.id).load().jobs
                approvals += jobs.filter { $0.state == .completed && $0.reminders?.isEmpty == false }
                    .map { LocalApproval(bot: bot, job: $0) }
            } catch {
                if !localReadIssue { AppDiagnostics.record(error) }
                hadIssue = true
            }
        }
        local = approvals.sorted { $0.job.created > $1.job.created }
        localReadIssue = hadIssue
    }

    private func mailEntries(_ mail: AttentionQueue.Mail?) -> [MailAppointmentState.Appointment] {
        let handled = Set(applied.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
        return mail?.appointments.filter { proposal in
            proposal.canApply && !BotPhoneActionKind.allCases.contains {
                handled.contains(MailAppointmentsView.actionID(proposal.id, $0))
            }
        } ?? []
    }

    private func reload() async {
        let request = UUID()
        loadID = request
        guard let api else {
            queue = nil
            queueTargetID = nil
            notice = nil
            return
        }
        if queueTargetID != api.queueTargetID { queue = nil; queueTargetID = nil }
        notice = nil
        do {
            let result = try await api.attentionQueue()
            try Task.checkCancellation()
            guard loadID == request else { return }
            queue = result
            queueTargetID = api.queueTargetID
            notice = nil
        } catch let APIError.http(status, _) where status == 404 {
            guard !Task.isCancelled, loadID == request else { return }
            queue = nil
            notice = "Opdatér FadedAI på PC’en for at se den samlede liste."
        } catch {
            guard !Task.isCancelled, loadID == request else { return }
            queue = nil
            notice = "PC’en kunne ikke hente listen."
        }
    }
}

struct DashboardActivityScreen: View {
    let connection: DashboardConnectionStatus
    let queue: DashboardActivityQueue
    let approval: () -> DashboardStatusCard?
    let activeJob: () -> DashboardActiveJobCard?
    @Binding var recentChats: [ChatTurn]
    @Binding var savedVideos: [URL]
    let openRecentChat: (ChatTurn) -> Void
    let playVideo: (URL) -> Void
    let openVideoLibrary: () -> Void
    let refresh: () -> Void
    var api: LiveAPI? = nil

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: FadedSpacing.section) {
                connection
                NavigationLink { UnifiedTasksView(api: api) } label: {
                    Label("Alle opgaver og resultater", systemImage: "checklist").frame(minHeight: 44)
                }.buttonStyle(FadedButtonStyle(kind: .secondary))
                queue
                if let approval = approval() { approval }
                if let activeJob = activeJob() { activeJob }
                DashboardActivityHistory(recentChats: recentChats, savedVideos: savedVideos,
                                         openRecentChat: openRecentChat, playVideo: playVideo,
                                         openVideoLibrary: openVideoLibrary)
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .navigationTitle("Seneste aktivitet")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { refresh() }
    }
}

struct DashboardConnectionStatus: View {
    let model: Model
    @Binding var errorDetails: Bool
    let errorFocus: AccessibilityFocusState<Bool>.Binding
    let switchDisabled: () -> Bool
    let fixError: (AppErrorPresentation.FixAction) -> Void
    let openPhoneChat: () -> Void
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        if model.connected, let error = model.errorPresentation {
            VStack(alignment: .leading, spacing: 6) {
                Text(error.title).font(.headline).accessibilityFocused(errorFocus)
                if let detail = error.detail {
                    MusePanel("Tekniske detaljer", icon: "terminal", isExpanded: $errorDetails) {
                        Text(detail).textSelection(.enabled)
                    }
                }
                FadedSecondaryButton(error.fixAction.title) { fixError(error.fixAction) }
                    .disabled(switchDisabled())
                FadedCopyErrorButton(title: error.title)
            }
        } else if !model.isDemo, !model.connected {
            FadedCard(accent: model.refreshing ? palette.cyan : palette.coral) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.refreshing ? "Opdaterer forbindelsen…" : (model.errorTitle
                        ?? (model.needsPairing ? "Kun iPhone lige nu" : "PC’en er offline")))
                        .font(FadedTypography.action)
                    if !model.refreshing, let error = model.errorPresentation {
                        FadedSecondaryButton("Brug Telefon", icon: "iphone", action: openPhoneChat)
                        FadedSecondaryButton(error.fixAction.title, icon: "arrow.clockwise") { fixError(error.fixAction) }
                        FadedCopyErrorButton(title: error.title)
                    }
                }
            }
        }
    }
}

struct DashboardActivityQueue: View {
    let model: Model
    @Binding var queuedChatCount: Int
    @Binding var chatReviewCount: Int
    let openChat: () -> Void
    let openVideoJobs: () -> Void
    @Environment(\.fadedPalette) private var palette

    static func needsAttention(model: Model, chatReviewCount: Int) -> Bool {
        chatReviewCount > 0 || model.requiresVideoReview || model.videoOutbox.contains {
            $0.state == .rejected || ($0.state == .attempted && !model.checkingVideoOutbox)
        }
    }

    var body: some View {
        let videos = model.videoOutbox.count
        if !model.isDemo && (model.requiresVideoReview || queuedChatCount + chatReviewCount + videos > 0) {
            let needsAttention = Self.needsAttention(model: model, chatReviewCount: chatReviewCount)
            FadedCard(accent: needsAttention ? palette.coral : palette.cyan) {
                VStack(alignment: .leading, spacing: 8) {
                    FadedSectionLabel("Udbakke")
                    if queuedChatCount > 0 {
                        FadedSecondaryButton("Chat i kø · \(queuedChatCount)", icon: "bubble.left", action: openChat)
                    }
                    if chatReviewCount > 0 {
                        FadedSecondaryButton("Tjek afsendelse · \(chatReviewCount)", icon: "exclamationmark.circle", action: openChat)
                    }
                    if videos > 0 {
                        FadedSecondaryButton("Videokø · \(videos)", icon: "film", action: openVideoJobs)
                    }
                    if model.requiresVideoReview {
                        FadedSecondaryButton("Tjek dit videojob", icon: "exclamationmark.circle", action: openVideoJobs)
                    }
                }
            }
        }
    }
}

struct DashboardStatusCard: View {
    let title: String
    let detail: String
    let icon: String
    let accent: Color
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        FadedCard(accent: accent) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                Label(title, systemImage: icon).font(FadedTypography.action)
                FadedDetailText(detail)
                FadedSecondaryButton(actionTitle, action: action)
            }
        }
    }
}

struct DashboardActiveJobCard: View {
    let job: Home.DashboardJob
    let isCurrent: Bool
    let followVideo: () -> Void
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        FadedCard(accent: palette.cyan) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("I gang")
                FadedDetailText(job.mood.title)
                VideoJobStatusLine(status: job.status, progress: job.progress, isCurrent: isCurrent, accent: palette.cyan)
                FadedSecondaryButton("Følg video", icon: "film", action: followVideo)
            }
        }
    }
}

private struct DashboardActivityHistory: View {
    let recentChats: [ChatTurn]
    let savedVideos: [URL]
    let openRecentChat: (ChatTurn) -> Void
    let playVideo: (URL) -> Void
    let openVideoLibrary: () -> Void
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        resumeActivity
        chats
        videos
    }

    @ViewBuilder private var resumeActivity: some View {
        if !recentChats.isEmpty || !savedVideos.isEmpty {
            FadedCard {
                VStack(alignment: .leading, spacing: FadedSpacing.section) {
                    FadedSectionHeader("Fortsæt hvor du slap")
                    if let turn = recentChats.first {
                        Button { openRecentChat(turn) } label: {
                            Label(turn.prompt, systemImage: "bubble.left")
                                .lineLimit(2).frame(minHeight: 44, alignment: .leading)
                        }.buttonStyle(.plain).accessibilityHint("Find beskeden i chatarkivet")
                    }
                    if let file = savedVideos.first {
                        FadedSecondaryButton("Afspil seneste gemte video", icon: "play.circle") { playVideo(file) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var chats: some View {
        if !recentChats.isEmpty {
            FadedSectionLabel("Sidste chats")
            ForEach(recentChats) { turn in
                FadedCard(accent: sourceColor(turn.source)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(turn.prompt).font(FadedTypography.body).lineLimit(2)
                        if let date = turn.createdAt { Text(date, format: .dateTime.day().month().hour().minute()) }
                    }.foregroundStyle(palette.text)
                }
            }
        } else {
            FadedDetailText("Samtaler dukker op her, når du har skrevet i chatten.")
        }
    }

    private var videos: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.section) {
            FadedSectionHeader("Gemte videoer")
            if savedVideos.isEmpty {
                FadedDetailText("Gem en færdig video fra Video Studio for at se den her.")
            }
            ForEach(savedVideos.prefix(3), id: \.self) { file in
                Button { playVideo(file) } label: { DashboardVideoCard(file: file) }
                    .buttonStyle(.plain)
            }
            FadedSecondaryButton("Åbn videobibliotek", icon: "film.stack", action: openVideoLibrary)
        }
    }

    private func sourceColor(_ source: String?) -> Color {
        if source == GrokAPI.sourceLabel { return palette.purple }
        if source == "PC" { return palette.cyan }
        return palette.green
    }
}
