import SwiftUI

@MainActor struct AgentWorkReviewView: View {
    let bot: VillageBot
    let model: String
    let storage: AgentWorkspace
    let jobID: UUID
    var resume: ((UUID) -> Void)?
    var useFile: ((AgentWorkspace.File) -> Void)? = nil
    @State private var snapshot = AgentWorkspace.Snapshot()
    @State private var working = false
    @State private var operation: Task<Void, Never>?
    @State private var notice: String?
    @State private var reminder: AgentWorkspace.Deadline?
    @Environment(\.dismiss) private var dismiss
    private var job: AgentWorkspace.Job? {
        guard storage.botID == bot.id else { return nil }
        return snapshot.jobs.first { $0.id == jobID }
    }
    private var artifact: AgentWorkspace.File? { job?.fileID.flatMap { id in snapshot.files.first { $0.id == id } } }
    var body: some View {
        List {
            if let job {
                let assessment = AgentWorkReview.assess(job, files: snapshot.files)
                Section("Opgaven") {
                    Text(job.prompt).font(.headline).textSelection(.enabled)
                    LabeledContent("Oprettet", value: job.created.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Status", value: job.state.title)
                    Text(assessment.title).font(.subheadline.bold()); Text(assessment.detail).font(.caption).foregroundStyle(.secondary)
                    if !job.result.isEmpty { Text(job.result).textSelection(.enabled) }
                }.museRowSurface()
                Section("De gemte kilder") {
                    if let source = job.inputSnapshot, !source.isEmpty { Text(source).textSelection(.enabled) }
                    else if job.inputFileID != nil { Text("Denne ældre opgave har ingen gemt kopi af den anvendte filversion. Den aktuelle fil er ikke bevis for det oprindelige input.").foregroundStyle(.secondary) }
                    else { Text("Opgavens tekst er inputkilden.").foregroundStyle(.secondary) }
                    if let input = job.localInput { MusePanel("Kodeværktøjets faktiske input", icon: "terminal") { Text(input).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) } }
                    ForEach(job.localFiles ?? []) { file in
                        DisclosureGroup(file.name) { Text(file.text).textSelection(.enabled) }
                    }
                    if let code = job.localCode { MusePanel("Koden der blev kørt", icon: "terminal") { Text(code).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) } }
                    if let id = job.inputFileID, let current = snapshot.files.first(where: { $0.id == id }) { Text("Valgt fil-ID: \(id.uuidString) · aktuelt navn: \(current.name)").font(.caption) }
                }.museRowSurface()
                Section("Hvad er dokumenteret?") {
                    Label("Opgaven er gemt i arbejdsrummet", systemImage: "checkmark.circle")
                    if job.submitted { Label("PC-afsendelse blev journalført før kaldet", systemImage: "desktopcomputer"); Text("Journalføringen alene beviser ikke, at PC’en udførte opgaven.").font(.caption).foregroundStyle(.secondary) }
                    if job.remoteID != nil { Text("PC-kvitteringens job-ID: \(job.remoteID!.uuidString)").font(.caption) }
                    if let artifact {
                        Label("Den gemte resultatfil findes", systemImage: "doc.text")
                        Text("\(artifact.name) · \(artifact.text.utf8.count) byte · \(artifact.updated.formatted(date: .abbreviated, time: .shortened))").font(.caption)
                    }
                    if job.state == .checking { Text("Afventer kontrol af den eksisterende opgave. Den sendes ikke igen herfra.").foregroundStyle(.secondary) }
                }.museRowSurface()
                if let artifact {
                    Section("Resultatet") {
                        Text(artifact.text).textSelection(.enabled)
                        ShareLink(item: artifact.text) { Label("Del resultatets tekst", systemImage: "square.and.arrow.up") }.frame(minHeight: 44)
                        MuseRoute("Åbn og ret resultatfilen", icon: "pencil") { AgentWorkspaceFileView(file: artifact, storage: storage) }
                        if assessment.canReview {
                            Button("Lad \(bot.name) kontrollere indholdet", systemImage: "checkmark.bubble") { check() }.frame(minHeight: 44).disabled(working || !PhoneModels.isReady(model))
                            Text("En særskilt lokal modelvurdering sammenholder opgaven og de viste input-/resultatuddrag. Den er ikke en garanti for faktuel korrekthed.").font(.caption).foregroundStyle(.secondary)
                        }
                    }.museRowSurface()
                    if let report = job.review {
                        Section(report.automatic == true ? "Automatisk filkontrol" : "Modelvurdering") {
                            if AgentWorkReview.isCurrent(report, job: job, file: artifact) {
                                Text(report.summary).textSelection(.enabled)
                                Text(report.automatic == true ? "Kontrolleret med lokale filregler. Indholdet er endnu ikke vurderet af en model."
                                    : report.excerptOnly ? "Kontrollen så uddrag; resten af materialet blev ikke kontrolleret." : "Kontrollen så hele det gemte input og tekstresultat.").font(.caption).foregroundStyle(.secondary)
                                ForEach(report.checks.indices, id: \.self) { index in
                                    let check = report.checks[index]
                                    VStack(alignment: .leading, spacing: 5) {
                                        Label(check.title, systemImage: check.status == .pass ? "checkmark.circle" : check.status == .issue ? "exclamationmark.circle" : "questionmark.circle")
                                        Text(check.reason)
                                        if !check.quote.isEmpty { Text("“\(check.quote)”").font(.subheadline).textSelection(.enabled); Text(check.source == "output" ? "Kilde: resultatuddrag" : "Kilde: inputuddrag").font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                                Text(report.created.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                            } else { Text("Input eller resultat er ændret siden kontrollen. Kør en ny kontrol.").foregroundStyle(.secondary) }
                        }.museRowSurface()
                    }
                }
                if let reminders = job.reminders, !reminders.isEmpty {
                    Section("Påmindelser til godkendelse") {
                        ForEach(reminders) { item in
                            Button { reminder = item } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Label(item.quote, systemImage: "bell.badge")
                                    Text(item.citation).font(.caption).foregroundStyle(.secondary)
                                }.frame(minHeight: 44, alignment: .leading)
                            }
                        }
                    }.museRowSurface()
                }
                if job.kind == .browser, job.state != .completed, job.state != .cancelled {
                    Section {
                        MuseRoute("Åbn browseropgaven", icon: "safari") { AgentBrowserView(bot: bot, model: model, initialJobID: job.id) }
                    }.museRowSurface()
                } else if job.state == .running {
                    Section {
                        Button(job.kind == .localCode ? "Stop og gem input" : "Sæt opgaven på pause", systemImage: "pause.circle") {
                            let runner = AgentWorkspaceRunner.shared(for: bot.id)
                            if job.kind == .localCode { runner.stopLocalJob(job.id) }
                            else if runner.active == job.id { runner.pause() }
                        }.frame(minHeight: 44)
                    }.museRowSurface()
                } else if job.state != .completed && job.state != .cancelled {
                    Section("Fortsæt arbejdet") {
                        if job.kind == .localCode, let code = job.localCode {
                            MuseRoute("Åbn script og input igen", icon: "terminal") { AgentLocalCodeView(bot: bot, model: model, initial: job.prompt, initialRecipe: .init(name: String(job.prompt.dropFirst("Lokal kode: ".count)), code: code), initialInput: job.localInput, initialJob: job.id, linux: job.runsLinux == true, initialFiles: job.localFiles ?? [], embeddedInNavigation: true, onResult: useFile) }
                        } else if job.kind != .shortcut, let resume {
                            Button(job.submitted ? "Kontrollér den eksisterende PC-opgave" : job.kind == .computer ? "Send til tilsluttet PC" : "Fortsæt den gemte opgave", systemImage: "arrow.clockwise") { resume(job.id); dismiss() }.frame(minHeight: 44).disabled(working)
                        } else { Text("Genveje genstartes fra arbejdsrummet efter gennemgang af deres kvittering.").font(.caption) }
                    }.museRowSurface()
                }
            } else { ContentUnavailableView("Opgaven findes ikke længere", systemImage: "tray").museRowSurface() }
            if working { ProgressView("Kontrollerer lokalt…").museRowSurface(); Button("Stop kontrollen") { operation?.cancel() }.frame(minHeight: 44).museRowSurface() }
            if let notice { Text(notice).foregroundStyle(.secondary).museRowSurface() }
        }.musePageSurface()
            .navigationTitle("Kilder og resultat").navigationBarTitleDisplayMode(.inline)
            .onAppear { refresh() }.onDisappear { operation?.cancel() }
            .onReceive(NotificationCenter.default.publisher(for: AgentWorkspaceRunner.changed)) { event in
                if event.object as? UUID == storage.botID { refresh() }
            }
            .sheet(item: $reminder) { item in
                BotPhoneActionReview(action: .init(kind: .reminder, title: String(("Frist · " + item.citation).prefix(120)),
                    localDate: item.time.map { item.day + "T" + $0 }, needsDate: item.time == nil),
                    jobID: item.id, botName: bot.name,
                    suggestedDay: BotPhoneAction.localFormatter().date(from: item.day + "T12:00"),
                    reminderNotes: item.citation + "\n" + item.quote, onSaved: { notice = $0 },
                    onApplied: { recordReminder(item) })
            }
    }
    private func recordReminder(_ item: AgentWorkspace.Deadline) {
        do {
            try storage.edit { snapshot in
                for index in snapshot.jobs.indices {
                    snapshot.jobs[index].reminders?.removeAll { $0.id == item.id }
                }
            }
            AgentWorkspaceRunner.shared(for: bot.id).refresh()
            refresh()
            NotificationCenter.default.post(name: AgentWorkspaceRunner.changed, object: bot.id)
        } catch { notice = "Påmindelsen blev behandlet, men opgavekortet kunne ikke opdateres." }
    }
    private func refresh() {
        guard storage.botID == bot.id else { snapshot = .init(); return }
        do { snapshot = try storage.load() } catch { snapshot = .init(); notice = error.localizedDescription }
    }
    private func check() {
        guard !working, let job, let artifact else { return }; working = true; notice = nil
        let input = String(AgentWorkReview.input(job).prefix(2_000)), output = String(artifact.text.prefix(4_000))
        operation = Task {
            defer { working = false }
            do {
                try PhoneAgentToolAccess.require("workspace_read", owner: bot.id)
                var response = ""
                try await PhoneModels.reply(modelID: model, prompt: "INPUT (muligvis uddrag):\n\(input)\n\nOUTPUT (muligvis uddrag):\n\(output)", instructions: AgentWorkReview.instructions) { response = $0 }
                try Task.checkCancellation()
                let report = try AgentWorkReview.decode(response, job: job, file: artifact, inputExcerpt: input, outputExcerpt: output)
                let current = try storage.load()
                guard let latestJob = current.jobs.first(where: { $0.id == job.id }), let latestFile = current.files.first(where: { $0.id == artifact.id }),
                      AgentWorkReview.isCurrent(report, job: latestJob, file: latestFile) else { throw AgentWorkReview.Failure.invalid }
                try storage.update(job.id) { $0.review = report }; refresh()
            } catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
    }
}
