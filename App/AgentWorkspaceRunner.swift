import SwiftUI

@MainActor final class AgentWorkspaceRunner: ObservableObject {
    private final class Reference {
        weak var runner: AgentWorkspaceRunner?
        init(_ runner: AgentWorkspaceRunner) { self.runner = runner }
    }
    private static var instances: [UUID: Reference] = [:]
    static let changed = Notification.Name("FadedAI.AgentWorkspaceChanged")

    /// A read-only view must not start a runner or trigger journal recovery.
    static func activeJob(for botID: UUID) -> UUID? {
        let runner = instances[botID]?.runner
        return runner?.active ?? runner?.localJobID
    }

    static func shared(for botID: UUID) -> AgentWorkspaceRunner {
        if let runner = instances[botID]?.runner { return runner }
        instances = instances.filter { $0.value.runner != nil }
        let runner = AgentWorkspaceRunner(botID: botID)
        instances[botID] = Reference(runner)
        return runner
    }

    static func pauseForBackground() {
        for reference in instances.values {
            reference.runner?.pause()
            reference.runner?.stopLocal?()
        }
    }
    @Published private(set) var snapshot = AgentWorkspace.Snapshot()
    @Published var notice: String?
    @Published private(set) var active: UUID?
    @Published private(set) var localJobID: UUID?
    private var stopLocal: (() -> Void)?

    /// Retained by the active code task. Opening this bot in another view
    /// reuses the runner instead of recovering its live guest as interrupted.
    func trackLocal(_ id: UUID, onStop: @escaping () -> Void) {
        stopLocal = onStop
        localJobID = id
        refresh()
    }

    func stopLocalJob(_ id: UUID) {
        if localJobID == id { stopLocal?() }
    }

    func finishLocal(_ id: UUID) {
        guard localJobID == id else { return }
        stopLocal = nil
        localJobID = nil
        refresh()
    }
    @Published private(set) var screen = AgentComputerScreen()
    @Published private(set) var screenJobID: UUID?
    let storage: AgentWorkspace
    private var task: Task<Void, Never>?
    private var lastPolledComputer: UUID?

    init(botID: UUID, root: URL = AgentWorkspace.root) {
        storage = AgentWorkspace(botID: botID, root: root)
        do { try storage.recover(preserving: AgentBrowserSession.activeJobIDs); snapshot = try storage.load() }
        catch { notice = error.localizedDescription }
    }
    func refresh() {
        do {
            let updated = try storage.load()
            guard snapshot != updated else { return }
            snapshot = updated
            NotificationCenter.default.post(name: Self.changed, object: storage.botID)
        } catch { notice = error.localizedDescription }
    }
    func change(_ work: () throws -> Void) {
        do { try work(); notice = nil; refresh() } catch { notice = error.localizedDescription }
    }
    func pause() {
        guard active != nil else { return }
        task?.cancel()
        if screen.phase.active { screen.phase = .stopped }
    }
    func stopComputer(_ job: AgentWorkspace.Job, api: LiveAPI?) {
        guard task == nil, job.kind == .computer,
              [.checking, .waitingForPC].contains(job.state),
              snapshot.jobs.contains(job) else {
            notice = "Opgavens status har ændret sig. Kontrollér det seneste svar, før du stopper."
            return
        }
        guard job.submitted else {
            change {
                try storage.update(job.id) {
                    guard $0 == job else { throw AgentWorkspace.Failure.invalid }
                    $0.state = .paused
                    $0.result = "Opgaven er sat på pause her og er ikke sendt til PC’en."
                }
            }
            return
        }
        guard let api, job.pcID == api.queueTargetID else {
            notice = "Forbind den samme PC for at stoppe opgaven. Den kan stadig køre."
            return
        }
        active = job.id
        task = Task {
            defer { active = nil; task = nil; refresh() }
            do {
                let client = BotComputerClient(api: api, botID: storage.botID)
                let id = job.remoteID ?? job.id
                guard let seen = try await client.receipt(id), seen.belongs(to: id, prompt: job.prompt),
                      try storage.load().jobs.contains(job) else { throw AgentWorkspace.Failure.invalid }
                try Task.checkCancellation()
                let response = seen.status.canCancel ? try await client.cancel(id) : seen
                guard response.belongs(to: id, prompt: job.prompt) else { throw AgentWorkspace.Failure.invalid }
                try accept(response, local: job.id)
                notice = response.status == .cancelled ? "PC’en har bekræftet stoppet." :
                    "PC’en svarede med status »\(response.status.title)«."
            } catch {
                notice = "PC’en har ikke bekræftet stoppet. Kontrollér status, når forbindelsen er klar."
            }
        }
    }
    func run(_ id: UUID, bot: VillageBot, api: LiveAPI?, model: String) {
        guard storage.botID == bot.id, task == nil, let job = snapshot.jobs.first(where: { $0.id == id }),
              job.state != .completed, job.state != .cancelled, job.kind != .shortcut, job.kind != .localCode, job.kind != .browser else { return }
        active = id
        screenJobID = id
        screen = AgentComputerScreen(title: String(job.prompt.prefix(100)), phase: job.kind == .document ? .drafting : .running)
        task = Task {
            defer { task = nil; active = nil; refresh() }
            do {
                guard storage.botID == bot.id else { throw AgentWorkspace.Failure.invalid }
                if job.kind == .computer { try await computer(job, bot: bot, api: api); return }
                try PhoneAgentToolAccess.require("document_create", owner: bot.id)
                if job.inputFileID != nil || job.secondFileID != nil {
                    try PhoneAgentToolAccess.require("workspace_read", owner: bot.id)
                }
                try storage.update(id) { $0.state = .running; $0.result = "Klargør opgaven…" }
                refresh()
                let result: String
                var reminders: [AgentWorkspace.Deadline]?
                if job.recipe == .deadlines {
                    let file = try inputFile(job.inputFileID)
                    let evidence = file.deadlines ?? Self.deadlines(
                        in: AgentDocument(id: file.id, name: file.name, model: nil,
                                          passages: [.init(page: nil, text: file.text, vector: nil)]))
                    let found = Array(evidence.prefix(24))
                    reminders = found
                    result = !found.isEmpty
                        ? found.map { "• " + $0.quote + " (" + $0.citation + ")" }.joined(separator: "\n")
                        : "Jeg fandt ingen tydeligt markeret frist med en fuld dato i " + file.name + "."
                    try storage.update(id) { $0.inputSnapshot = "Fil: " + file.name + "\n" + result }
                } else if job.kind == .research {
                    screen.text = "Søger på nettet efter: " + job.prompt
                    try storage.update(id) { $0.result = "Finder og læser webkilder…" }; refresh()
                    let research = try await AgentInternetTools.research(query: job.prompt, api: job.phoneOnly == true ? nil : api, phoneOwner: bot.id)
                    result = research.context + "\n\nKilder:\n" + research.sources.map { "\($0.title) — \($0.url.absoluteString)" }.joined(separator: "\n")
                } else {
                    guard PhoneModels.isReady(model) else { throw PhoneModelError.emptyResponse }
                    let driver = AgentReplyDriver(provider: .phone, model: model)
                    let input = try storage.inputText(for: job)
                    try storage.update(id) {
                        $0.inputSnapshot = input; $0.review = nil
                        $0.result = job.recipe == .compare ? "Sammenligner uddrag fra begge filer…" : "Skriver dokumentet…"
                    }
                    refresh()
                    let checked = try await AssistantResultCheck.checkedText(instruction: job.prompt) { correction in
                        if correction != nil { self.notice = "Retter dokumentet efter resultatkontrollen…" }
                        self.screen.phase = .drafting
                        self.screen.text = ""
                        return try await driver.respond(to: job.prompt + input, original: job.prompt,
                            instructions: "Lav det ønskede dokument som tekst på dansk. Du kan ikke udføre eksterne handlinger i denne opgave.\n"
                                + (job.recipe == .compare ? "Forklar de vigtigste forskelle i uddragene. Brug [A] og [B] efter oplysningerne, og sig til hvis noget ikke kan afgøres ud fra uddragene.\n" : "")
                                + OfflineStudio.companionInstructions(for: bot)
                                + AgentChatPreferences.instructions(for: bot.id, question: job.prompt)
                                + (correction.map { "\nRet de målte fejl: " + $0 } ?? ""),
                            history: [], usesTools: false, showsPartialText: true) { partial in
                                self.screen.text = AgentComputerScreen.visibleText(partial)
                            }
                    }
                    result = checked.text
                }
                try Task.checkCancellation()
                guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PhoneModelError.emptyResponse }
                screen.phase = .checking
                try PhoneAgentToolAccess.require("document_create", owner: bot.id)
                if job.inputFileID != nil || job.secondFileID != nil {
                    try PhoneAgentToolAccess.require("workspace_read", owner: bot.id)
                }
                try storage.complete(id, text: result, name: String(job.prompt.prefix(65)) + ".md", reminders: reminders)
                screen.text = AgentComputerScreen.visibleText(result)
                screen.phase = .completed
            } catch {
                let cancelled = Task.isCancelled || error is CancellationError
                screen.phase = cancelled ? .stopped : .failed
                screen.error = cancelled ? "Opgaven er sat på pause. Du kan fortsætte fra arbejdsrummet." : error.localizedDescription
                do {
                    try storage.update(id) {
                        $0.state = $0.submitted ? .checking : cancelled ? .paused : .failed
                        $0.result = $0.submitted ? "PC’en kan have modtaget opgaven. Tjek resultatet før et nyt forsøg."
                            : cancelled ? "Opgaven er bevaret. Fortsæt herfra, når du er klar."
                            : job.kind == .document && job.recipe != .deadlines && !PhoneModels.isReady(model)
                                ? "Vælg en hentet telefonmodel i chatten, og prøv igen."
                                : error.localizedDescription
                    }
                } catch { notice = "Status kunne ikke gemmes: " + error.localizedDescription }
            }
        }
    }

    private func inputFile(_ id: UUID?) throws -> AgentWorkspace.File {
        guard let id, let file = try storage.load().files.first(where: { $0.id == id }) else { throw AgentWorkspace.Failure.missing }
        return file
    }

    static func deadlines(in document: AgentDocument) -> [AgentWorkspace.Deadline] {
        AgentDocumentDeadline.sources(in: document).prefix(24).compactMap { source in
            source.deadline.map { .init(id: $0.reminderID, citation: source.citation,
                                       quote: $0.quote, day: $0.day, time: $0.time) }
        }
    }

    static func importedFile(_ document: AgentDocument) -> AgentWorkspace.File {
        let text = document.passages.map { passage in
            let location = passage.location ?? passage.page.map { "Side \($0)" }
            return location.map { "[" + $0 + "]\n" + passage.text } ?? passage.text
        }.joined(separator: "\n\n")
        var file = AgentWorkspace.File(id: UUID(), name: String(document.name.prefix(160)),
            text: String(text.prefix(80_000)), updated: .now)
        file.deadlines = deadlines(in: document)
        return file
    }

    private func computer(_ job: AgentWorkspace.Job, bot: VillageBot, api: LiveAPI?) async throws {
        guard storage.botID == bot.id, job.kind == .computer, try storage.load().jobs.contains(job) else {
            throw AgentWorkspace.Failure.invalid
        }
        guard let api, job.pcID == nil || job.pcID == api.queueTargetID else {
            try storage.update(job.id) {
                $0.state = .waitingForPC
                $0.result = job.pcID == nil ? "Kladde på iPhone. Vælg Send til tilsluttet PC, når den er forbundet." :
                    "Forbind den PC, opgaven blev oprettet til."
            }
            return
        }
        if job.pcID == nil {
            guard !job.submitted else { throw AgentWorkspace.Failure.invalid }
            try storage.update(job.id) { $0.pcID = api.queueTargetID }
        }
        let client = BotComputerClient(api: api, botID: bot.id)
        do { _ = try await api.health() }
        catch {
            guard AgentInternetTools.isConnectionFailure(error) else { throw error }
            try storage.update(job.id) { $0.state = .waitingForPC; $0.result = "Fortsætter, når arbejdsrummet er åbent og PC’en svarer." }
            return
        }
        if job.submitted {
            // The PC contract uses requestID as the job ID, including when its response was lost.
            let id = job.remoteID ?? job.id
            guard let remote = try await client.receipt(id) else {
                try storage.update(job.id) { $0.state = .checking; $0.result = "PC’en viser endnu ingen kvittering for denne opgave. Den bliver ikke sendt igen automatisk." }
                return
            }
            guard remote.belongs(to: id, prompt: job.prompt) else { throw AgentWorkspace.Failure.invalid }
            try storage.update(job.id) { $0.remoteID = remote.id }
            try accept(remote, local: job.id)
        } else {
            try PhoneAgentToolAccess.require("document_create", owner: bot.id)
            if job.inputFileID != nil { try PhoneAgentToolAccess.require("workspace_read", owner: bot.id) }
            let input = try storage.inputText(for: job)
            let status = try await client.status()
            guard status.taskContext == true || input.isEmpty else {
                throw ComposioCloudError.unavailable("PC’en skal opdateres, før den kan modtage filen sammen med opgaven.")
            }
            if status.status != .running {
                let started = try await client.start()
                guard started.status == .running else {
                    try storage.update(job.id) { $0.state = .waitingForPC; $0.result = "Agentens computer starter. Opgaven er gemt." }
                    return
                }
            }
            try Task.checkCancellation()
            try PhoneAgentToolAccess.require("document_create", owner: bot.id)
            if job.inputFileID != nil { try PhoneAgentToolAccess.require("workspace_read", owner: bot.id) }
            guard try storage.inputText(for: job) == input else { throw AgentWorkspace.Failure.invalid }
            // Persist before the request: a crash cannot turn an uncertain write into an automatic retry.
            try storage.update(job.id) { $0.state = .checking; $0.submitted = true; $0.pcID = api.queueTargetID; $0.inputSnapshot = input; $0.review = nil }
            refresh()
            let remote = try await client.submit(prompt: job.prompt, fileID: nil, requestID: job.id,
                phoneKind: nil, phoneTime: nil, taskContext: input.isEmpty ? nil : input,
                agentProfile: status.agentProfile == true
                    ? AgentWorkspace.excerpt(OfflineStudio.companionInstructions(for: bot), maximumBytes: 5_800) : nil,
                webSearch: false)
            try storage.update(job.id) { $0.remoteID = remote.id }
            try accept(remote, local: job.id)
        }
    }

    private func accept(_ remote: BotComputerJob, local: UUID) throws {
        if remote.status == .completed {
            guard let result = remote.report else {
                try storage.update(local) {
                    $0.state = .failed
                    $0.result = "PC’en meldte opgaven færdig uden et resultat. Kontrollér den på PC’en. Der er ikke oprettet en fil."
                }
                return
            }
            try PhoneAgentToolAccess.require("document_create", owner: storage.botID)
            try storage.complete(local, text: result, name: String(remote.prompt.prefix(65)) + ".md")
        } else {
            try storage.update(local) {
                $0.state = remote.status == .failed ? .failed : remote.status == .cancelled ? .cancelled : .checking
                $0.result = remote.error ?? "PC-status: \(remote.status.title)"
            }
        }
    }

    func poll(bot: VillageBot, api: LiveAPI?, model: String) async {
        while !Task.isCancelled {
            refresh()
            if task == nil, let job = AgentWorkspace.nextComputerJob(snapshot.jobs, after: lastPolledComputer,
                                                                     connectedPC: api?.queueTargetID) {
                lastPolledComputer = job.id
                run(job.id, bot: bot, api: api, model: model)
            }
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
        }
    }
}
