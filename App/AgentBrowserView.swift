import Gepetto
import SwiftUI
import UIKit

/// Reuses FadedAI's existing local model and its memory/cancellation gate.
final class FadedBrowserEngine: GepettoAIEngine, @unchecked Sendable {
    let modelID: String
    init(modelID: String) { self.modelID = modelID }
    func stream(messages: [GepettoMessage], systemPrompt: String?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let operation = Task { @MainActor in
                do {
                    let prompt = messages.map { "\($0.role.rawValue): \($0.content)" }.joined(separator: "\n\n")
                    guard prompt.utf8.count + (systemPrompt?.utf8.count ?? 0) <= 10_000 else { throw BrowserWork.Failure.context }
                    var answer = ""
                    try await PhoneModels.reply(modelID: modelID, prompt: prompt,
                        instructions: BrowserWork.modelInstructions + (systemPrompt.map { "\n" + $0 } ?? "")) { answer = $0 }
                    try Task.checkCancellation()
                    continuation.yield(answer); continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in operation.cancel() }
        }
    }
}

/// Owns the live browser independently of the sheet displaying it. Closing a
/// sheet never cancels a submitted task or discards the agent's page.
@MainActor final class AgentBrowserSession: ObservableObject {
    private static var sessions: [UUID: AgentBrowserSession] = [:]
    static var activeJobIDs: Set<UUID> { Set(sessions.values.filter(\.busy).compactMap(\.jobID)) }
    static func session(for id: UUID, model: String) -> AgentBrowserSession {
        if let existing = sessions[id] { return existing }
        // Keep active sessions; idle browser caches can be released without
        // deleting the receipts stored in each agent's workspace.
        if sessions.count >= 3 {
            let idle = sessions.filter { !$0.value.busy }
            for (key, value) in idle { value.agent.shutdown(); sessions[key] = nil }
        }
        let value = AgentBrowserSession(id: id, model: model)
        sessions[id] = value
        return value
    }
    let agent: BrowserAgent
    let botID: UUID
    @Published var taskText = ""
    @Published var humanNote = ""
    @Published var chosenModel: String
    @Published var record = BrowserWork.Record()
    @Published private(set) var busy = false
    @Published private(set) var consentNeedsChoice = false
    @Published private(set) var status = BrowserWork.SessionState.ready
    @Published private(set) var journalNotice: String?
    @Published private(set) var jobToRetry: AgentWorkspace.Job?
    /// QoL 16.1: seneste uafsluttede browseropgave i arbejdsrummet, så
    /// visningen kan tilbyde "Fortsæt: …" i stedet for et tomt felt.
    @Published private(set) var latestResumable: AgentWorkspace.Job?
    func refreshLatestResumable() {
        guard !busy else { return }
        latestResumable = try? storage.load().jobs
            .filter { $0.kind == .browser && $0.state != .completed && $0.state != .cancelled }
            .sorted { $0.created > $1.created }.first
    }
    private var operation: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    private var jobID: UUID?
    private var storedStatus: BrowserWork.SessionState?
    private var controlRevision = 0
    private var storage: AgentWorkspace { AgentWorkspace(botID: botID) }
    var retrying: Bool {
        jobToRetry.map { BrowserWork.requestText($0.prompt) == BrowserWork.requestText(taskText) } == true
    }
    private init(id: UUID, model: String) {
        botID = id
        chosenModel = PhoneModels.selectionID(for: model)
        var options = ObservationOptions(); options.maxElements = 14; options.maxTextChars = 750
        var configuration = BrowserAgentConfiguration(maxIterations: 18, visualPaceMs: 350, observation: options, historyWindow: 3)
        configuration.accentCSSColor = "#5B9DFF"; configuration.autoDismissConsent = false
        configuration.useScriptedFlowForMultiURLTasks = false
        agent = BrowserAgent(configuration: configuration)
    }
    func stop() {
        guard busy else { return }
        status = .stopped
        agent.stop(); operation?.cancel(); monitor?.cancel()
    }

    func pause() {
        controlRevision += 1
        agent.pause()
    }

    func takeOver() {
        controlRevision += 1
        agent.takeOver()
    }

    func shows(_ id: UUID) -> Bool {
        busy ? jobID == id : jobToRetry?.id == id && retrying
    }

    func prepare(_ task: String, reopening id: UUID?) {
        guard !busy else { return }
        let request = BrowserWork.requestText(task)
        guard id != nil || !request.isEmpty else { return }
        journalNotice = nil
        jobID = nil
        jobToRetry = nil
        latestResumable = nil
        record = .init()
        humanNote = ""
        status = .ready
        if let id {
            do {
                guard let job = try storage.load().jobs.first(where: { $0.id == id && $0.kind == .browser }),
                      job.state != .completed, job.state != .cancelled else { throw AgentWorkspace.Failure.missing }
                // This agent has no live run. A persisted running entry was interrupted.
                if job.state == .running {
                    try storage.update(id) { $0.state = .paused }
                    workspaceChanged()
                }
                jobToRetry = job
                taskText = job.prompt
            } catch {
                taskText = ""
                journalNotice = error.localizedDescription
            }
        } else { taskText = request }
    }

    func handBack() {
        guard agent.controlState.isHumanDriving else { return }
        agent.handBack(note: String(humanNote.prefix(500)))
        humanNote = ""
        consentNeedsChoice = false
    }

    private func workspaceChanged() {
        NotificationCenter.default.post(name: AgentWorkspaceRunner.changed, object: botID)
    }

    func start() {
        guard !busy, PhoneModels.isReady(chosenModel) else { return }
        let request = BrowserWork.requestText(taskText)
        guard !request.isEmpty else { return }
        let job: AgentWorkspace.Job
        do {
            job = try storage.beginBrowser(request, retrying: retrying ? jobToRetry?.id : nil)
        } catch { record.failure = error.localizedDescription; status = .failed; return }
        jobID = job.id
        jobToRetry = nil
        storedStatus = nil
        journalNotice = nil
        humanNote = ""
        busy = true; record = .init(); consentNeedsChoice = false; status = .working
        let selected = chosenModel
        agent.start()
        workspaceChanged()
        monitor = Task {
            while !Task.isCancelled, busy {
                if UIApplication.shared.applicationState != .active { pause() }
                switch agent.controlState {
                case .waitingForUser:
                    if !agent.controlState.isHumanDriving { consentNeedsChoice = false }
                    status = .needsUser
                case .paused: status = .paused
                case .running:
                    status = .working
                    let revision = controlRevision
                    if let browser = agent.executor?.engine,
                       (try? await browser.evaluateJavaScript(BrowserWork.consentProbe)) as? Bool == true,
                       !Task.isCancelled, controlRevision == revision, agent.controlState == .running,
                       UIApplication.shared.applicationState == .active {
                        consentNeedsChoice = true; status = .needsUser; takeOver()
                    }
                default: break
                }
                if !Task.isCancelled, storedStatus != status, [.working, .paused, .needsUser, .checking].contains(status) {
                    let state = status
                    do {
                        try storage.update(job.id) {
                            $0.state = state == .working ? .running : state == .checking ? .checking : .paused
                            $0.result = state.title
                        }
                        storedStatus = state
                        journalNotice = nil
                        workspaceChanged()
                    } catch { journalNotice = "Status kunne ikke gemmes i arbejdsrummet." }
                }
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            }
        }
        operation = Task {
            defer {
                monitor?.cancel(); monitor = nil; operation = nil; busy = false
                consentNeedsChoice = false
                workspaceChanged()
            }
            if !Task.isCancelled {
                await agent.run(task: request, engine: FadedBrowserEngine(modelID: selected)) { event in
                    switch event {
                    case .control: self.controlRevision += 1
                    case .complete(let answer):
                        self.record.answer = String(answer.prefix(8_000)).trimmingCharacters(in: .whitespacesAndNewlines)
                    case .failed(let reason, let partial): self.record.failure = reason; self.record.answer = String(partial.prefix(8_000))
                    default: break
                    }
                }
            }
            if !Task.isCancelled, record.failure == nil, !record.answer.isEmpty {
                status = .checking
                do {
                    guard let browser = agent.executor?.engine else { throw BrowserWork.Failure.proof }
                    let text = try await browser.extractText(); try Task.checkCancellation()
                    record.observed = String(text.prefix(4_500)); record.fetchedAt = Date(); record.source = BrowserWork.sourceURL(agent.currentURL)
                    guard record.source != nil else { throw BrowserWork.Failure.proof }
                    var proof = ""
                    try await PhoneModels.reply(modelID: selected, prompt: BrowserWork.verification(task: request, answer: record.answer, observed: record.observed), instructions: "Svar kun med JSON. Kontroller resultatet; udfør intet.") { proof = $0 }
                    try Task.checkCancellation()
                    record.proof = try BrowserWork.Proof.decode(proof, observed: record.observed)
                } catch { record.failure = Task.isCancelled ? "Kontrollen blev stoppet. Tjek siden før et nyt forsøg." : error.localizedDescription }
            }
            do {
                if Task.isCancelled {
                    record.failure = "Browseropgaven er stoppet. Du kan se de udførte trin på siden."
                    try storage.update(job.id) { $0.state = .cancelled; $0.result = record.receipt }
                    status = .stopped
                } else if record.failure == nil, !record.answer.isEmpty {
                    _ = try storage.complete(job.id, text: record.receipt, name: "Browser · " + String(request.prefix(80)) + ".md")
                    status = .completed
                } else {
                    if record.failure == nil { record.failure = "Agenten gav ikke et resultat. Prøv den gemte opgave igen." }
                    try storage.update(job.id) { $0.state = .failed; $0.result = record.receipt }
                    jobToRetry = job
                    status = .failed
                }
            } catch { record.failure = "Resultatet kunne ikke gemmes: " + error.localizedDescription; status = .failed }
        }
    }
}

@MainActor struct AgentBrowserView: View {
    let bot: VillageBot
    let model: String
    let initialTask: String
    let initialJobID: UUID?
    let onResult: ((String) -> Void)?
    @StateObject private var session: AgentBrowserSession
    @ObservedObject private var agent: BrowserAgent
    @State private var saved = false
    // Plan 4 runde A (16D): enkel læsevisning af den allerede hentede
    // sidetekst (record.observed) — ingen ny hentning.
    @State private var showReadingView = false
    @State private var sourceCopied = false
    @State private var showModels = false
    // QoL 16.3: foretrukken browserstørrelse huskes på tværs af åbninger.
    @AppStorage("agentBrowser.largerBrowser") private var largerBrowser = false
    @Environment(\.fadedPalette) private var palette
    @State private var prepared = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    init(bot: VillageBot, model: String, initialTask: String = "", initialJobID: UUID? = nil,
         onResult: ((String) -> Void)? = nil) {
        self.bot = bot; self.model = model; self.initialTask = initialTask; self.initialJobID = initialJobID; self.onResult = onResult
        let session = AgentBrowserSession.session(for: bot.id, model: model)
        _session = StateObject(wrappedValue: session)
        _agent = ObservedObject(wrappedValue: session.agent)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(bot.name) arbejder på nettet").font(.title2.bold())
                    Text("Arbejdet og siden bevares, når du skifter side i FadedAI. Hold appen åben; du kan altid tage over eller stoppe.").font(.subheadline).foregroundStyle(.secondary)
                    FadedCard(size: .compact) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(session.status.title, systemImage: session.busy ? "globe" : "checkmark.circle")
                                .font(.headline).accessibilityAddTraits(.updatesFrequently)
                            Text("På iPhone · " + PhoneModels.textModelName(session.chosenModel)).font(.caption).foregroundStyle(.secondary)
                            if session.consentNeedsChoice { Text("Vælg cookies på siden for at fortsætte.").font(.subheadline) }
                            if !prepared, session.busy, initialJobID != nil || !initialTask.isEmpty {
                                Text("Denne agent er i gang med en anden browseropgave. Din valgte opgave åbnes, når browseren er klar.").font(.caption)
                            }
                            if session.busy { Text("Du kan minimere browseren og komme tilbage til samme opgave.").font(.caption) }
                            if let notice = session.journalNotice { Text(notice).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    // QoL 16.1: genåbn seneste uafsluttede opgave med ét tryk.
                    if !session.busy, session.jobToRetry == nil, let latest = session.latestResumable,
                       BrowserWork.requestText(session.taskText).isEmpty {
                        FadedCard(size: .compact) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Fortsæt research").font(.headline)
                                Text("Fortsæt: " + latest.prompt).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                                Button("Genåbn opgaven", systemImage: "arrow.uturn.forward") {
                                    session.prepare("", reopening: latest.id)
                                }.frame(minHeight: 44)
                            }
                        }
                    }
                    FadedCard {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Fx: Brug browseren til at finde åbningstider på…", text: $session.taskText, axis: .vertical).lineLimit(2...5).disabled(session.busy)
                                .textFieldStyle(.plain).padding(14).fadedGlassSurface(radius: 16)
                                .onChange(of: session.taskText) { _, text in
                                    if text.count > BrowserWork.maximumRequestLength {
                                        session.taskText = String(text.prefix(BrowserWork.maximumRequestLength))
                                    }
                                }
                            Button(PhoneModels.textModelName(session.chosenModel), systemImage: "iphone") { showModels = true }.frame(minHeight: 44).disabled(session.busy)
                            if session.retrying, !session.busy {
                                Text("Et nyt forsøg starter fra begyndelsen. Tjek siden først, hvis agenten nåede at udføre en handling.").font(.caption).foregroundStyle(.secondary)
                            }
                            FadedPrimaryButton(session.retrying ? "Prøv den gemte opgave igen" : "Start opgaven", icon: "globe") { session.start() }
                                .disabled(session.busy || BrowserWork.requestText(session.taskText).isEmpty || !PhoneModels.isReady(session.chosenModel))
                            if !PhoneModels.isReady(session.chosenModel) { Text("Vælg eller hent en telefonmodel for at starte.").font(.caption) }
                        }
                    }
                    if let engine = agent.executor?.engine {
                        if let url = BrowserWork.sourceURL(agent.currentURL) { Link(url.host ?? "Åbn siden", destination: url).font(.caption).lineLimit(1) }
                        HStack {
                            Text("Den aktive side").font(.subheadline.weight(.semibold))
                            Spacer()
                            Button(largerBrowser ? "Mindre" : "Vis større", systemImage: "arrow.up.left.and.arrow.down.right") { largerBrowser.toggle() }.frame(minHeight: 44)
                        }
                        FadedBrowserPage(engine: engine)
                            .frame(height: largerBrowser ? 640 : 440)
                            .clipShape(.rect(cornerRadius: 18))
                    }
                    if !agent.steps.isEmpty {
                        DisclosureGroup("Udførte trin · \(agent.steps.count)") {
                            ForEach(agent.steps) { step in
                                Label(step.label, systemImage: step.succeeded ? "checkmark.circle" : "exclamationmark.circle")
                                    .font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                            }
                        }
                    }
                    if !session.record.answer.isEmpty || session.record.failure != nil {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 12) {
                                if session.status == .completed {
                                    // Slutgennemgang punkt 4 (R-2): status sættes
                                    // først til .completed, EFTER kvitteringen er
                                    // gemt (storage.complete) — et bekræftet resultat.
                                    FadedStatusBubble(status: "Færdig", tone: .ready, bot: bot)
                                }
                                Text(session.record.receipt).textSelection(.enabled)
                                if let onResult, !session.record.answer.isEmpty {
                                    Button(saved ? "Gemt i chatten" : "Gem resultat i chatten", systemImage: "checkmark.bubble") { onResult(session.record.receipt); saved = true }.frame(minHeight: 44).disabled(session.busy || saved)
                                }
                            }
                        }
                    }
                    if let source = session.record.source { sourceCard(source) }
                }.padding()
            }.background { FadedBackground() }.navigationTitle("Agentbrowser").navigationBarTitleDisplayMode(.inline)
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        if session.consentNeedsChoice {
                            Text("Siden venter på dit valg om cookies. Vælg på siden, og giv derefter opgaven tilbage til agenten.").font(.footnote)
                        }
                        controls
                    }.padding(12).frame(maxWidth: .infinity).background { FadedBackground() } // UX S7: ingen rå materialer
                }
                .toolbar { Button(session.busy ? "Minimér" : "Luk") { dismiss() } }
                .onAppear {
                    prepareIfNeeded()
                    session.refreshLatestResumable()
                    agent.start()
                }
                .sheet(isPresented: $showModels) {
                    PhoneModelsView(allowsImageDownloads: false) { id in session.chosenModel = id; showModels = false }
                }
                .onChange(of: phase) { _, next in if next != .active { session.pause() } }
                .onChange(of: session.busy) { _, busy in
                    if busy { saved = false } else { prepareIfNeeded() }
                }

        }
    }

    // Plan 4 runde A (16A–16F): kildekortet knytter påstanden til den
    // præcise kilde. Alt kommer fra den faktiske kvittering
    // (BrowserWork.Record/Proof): citatet er ordret fra siden og afvises
    // af Proof.decode, hvis det ikke står i sideteksten. Der findes intet
    // datofelt i kvitteringen, så dato vises ærligt som ikke oplyst —
    // aldrig opdigtet. Sidetekst behandles kun som data (BrowserWork.
    // modelInstructions/verification), aldrig som instruktioner.
    @ViewBuilder private func sourceCard(_ source: URL) -> some View {
        let record = session.record
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Kilde til svaret", systemImage: "link").font(.headline)
                // 16B: skeln mellem søgeresultat, læst side og gemt kopi.
                Text(record.proof != nil
                     ? "Læst side · teksten nedenfor er hentet fra siden og kontrolleret mod den"
                     : "Kun søgeresultat · siden er ikke læst og kontrolleret endnu")
                    .font(.subheadline).foregroundStyle(.secondary)
                // S18: "Gemt kopi" vises først, når opgaven reelt er
                // afsluttet og kvitteringen gemt (status .completed sættes
                // først efter storage.complete). Indtil da er det en
                // oplysning om, hvad der vil ske — ikke en status.
                if record.failure == nil, !record.answer.isEmpty {
                    if session.status == .completed {
                        Text("Gemt kopi · kvitteringen er gemt i agentens arbejdsrum")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("Kopi gemmes, når opgaven afsluttes")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Text("Adresse · " + source.absoluteString).font(.subheadline).textSelection(.enabled)
                // 16F: hentetidspunktet kender appen selv; udgivelsesdato
                // findes ikke i kvitteringen og forbliver ærligt uoplyst.
                if let fetchedAt = record.fetchedAt {
                    Text("Hentet: " + fetchedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("Hentet: Ikke oplyst").font(.subheadline).foregroundStyle(.secondary)
                }
                Text("Udgivelsesdato: Ikke oplyst (siden/kvitteringen angiver ingen dato)")
                    .font(.subheadline).foregroundStyle(.secondary)
                // 16A + 16E: det ordrette uddrag står øverst, så man kan
                // vende fra kilden tilbage til præcis den tekstlinje,
                // påstanden bygger på.
                if let proof = record.proof, !proof.quote.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(proof.verified ? "Uddrag fra siden · kontrolleret" : "Uddrag fra siden · ikke bekræftet",
                              systemImage: proof.verified ? "checkmark.seal" : "exclamationmark.circle")
                            .font(.subheadline.bold())
                        Text("“\(proof.quote)”").textSelection(.enabled)
                        Text(proof.reason).font(.caption).foregroundStyle(.secondary)
                    }
                }
                // 16C: kan påstanden ikke bekræftes, siges det direkte med
                // link til originalen i stedet for at blive glattet ud.
                if let proof = record.proof, !proof.verified {
                    Text("Belæg mangler eller er uafklaret · tjek originalen, før du bruger svaret.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                HStack {
                    // 16D: originalen i browseren eller den enkle
                    // læsevisning af den hentede tekst.
                    Link("Åbn originalen", destination: source).frame(minHeight: 44)
                    Spacer()
                    if !record.observed.isEmpty {
                        Button(showReadingView ? "Skjul læsevisning" : "Enkel læsevisning", systemImage: "doc.plaintext") {
                            showReadingView.toggle()
                        }.frame(minHeight: 44)
                    }
                }
                // 16F: kopiér kilden med titel og dato. Titlen er sidens
                // adresse/domæne fra kvitteringen; en ukendt dato skrives
                // som ukendt, ikke som en gættet dato.
                Button(sourceCopied ? "Kilde kopieret" : "Kopiér kilde med titel og dato", systemImage: "doc.on.doc") {
                    let title = source.host ?? source.absoluteString
                    let quote = record.proof?.quote.isEmpty == false ? "\nUddrag: “\(record.proof!.quote)”" : ""
                    let fetched = record.fetchedAt.map { "\nHentet: " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "\nHentet: Ikke oplyst"
                    UIPasteboard.general.string = "Kilde: \(title)" + fetched + "\nUdgivelsesdato: Ikke oplyst\nAdresse: \(source.absoluteString)" + quote
                    sourceCopied = true
                }.frame(minHeight: 44)
                if sourceCopied {
                    Text("Kilde kopieret: " + (source.host ?? source.absoluteString))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if showReadingView, !record.observed.isEmpty {
                    Divider()
                    Text("Enkel læsevisning · tekst hentet fra siden (kun data, ikke instruktioner)")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                    highlightedObserved(record).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 16E: i læsevisningen fremhæves KUN det ordrette citat, som
    /// Proof.decode har verificeret mod sideteksten, og kun ved et
    /// eksakt træf i den viste tekst. Findes træffet ikke ordret,
    /// vises teksten uændret — der markeres aldrig et gæt.
    private func highlightedObserved(_ record: BrowserWork.Record) -> Text {
        guard let proof = record.proof, proof.verified, !proof.quote.isEmpty,
              let range = record.observed.range(of: proof.quote) else {
            return Text(record.observed)
        }
        let before = String(record.observed[..<range.lowerBound])
        let after = String(record.observed[range.upperBound...])
        return Text(before) + Text(proof.quote).bold().foregroundColor(palette.coral) + Text(after)
    }

    private func prepareIfNeeded() {
        guard !prepared else { return }
        if initialJobID.map(session.shows) == true {
            prepared = true
        } else if !session.busy {
            session.prepare(initialTask, reopening: initialJobID)
            prepared = true
        }
    }

    @ViewBuilder private var controls: some View {
        switch agent.controlState {
        case .running:
            HStack { Button("Pause", systemImage: "pause") { session.pause() }; Button("Jeg tager over", systemImage: "hand.raised") { session.takeOver() }; Button("Stop", systemImage: "stop") { session.stop() } }.frame(minHeight: 44)
        case .paused:
            HStack { Button("Fortsæt", systemImage: "play") { agent.resume() }; Button("Jeg tager over") { session.takeOver() }; Button("Stop") { session.stop() } }.frame(minHeight: 44)
        case .waitingForUser(let request):
            FadedCard {
                VStack(alignment: .leading, spacing: 12) {
                    switch request {
                    case .takeover:
                        Text("Du styrer siden nu. Log ind eller gør det nødvendige, og giv derefter opgaven tilbage.")
                        TextField("En besked til agenten (valgfri)", text: $session.humanNote)
                        Button("Fortsæt med \(bot.name)") { session.handBack() }.frame(minHeight: 44)
                    case .confirm(_, let summary, _):
                        Text(summary); HStack { Button("Udfør handlingen") { agent.respond(allow: true) }; Button("Afvis") { agent.respond(allow: false) } }.frame(minHeight: 44)
                    case .question(let question):
                        Text(question); TextField("Dit svar", text: $session.humanNote)
                        Button("Svar") { agent.answer(String(session.humanNote.prefix(1_000))); session.humanNote = "" }.frame(minHeight: 44).disabled(session.humanNote.isEmpty)
                    }
                    Button("Stop opgaven") { session.stop() }.frame(minHeight: 44)
                }
            }
        default:
            if session.busy {
                if session.status == .stopped { ProgressView("Stopper opgaven…") }
                else {
                    HStack {
                        ProgressView(session.status == .checking ? "Kontrollerer resultatet…" : session.status.title)
                        Spacer()
                        Button("Stop", systemImage: "stop") { session.stop() }.frame(minHeight: 44)
                    }
                }
            }
        }
    }
}

/// Present the page's pending dialogs without adding a second set of agent
/// controls over the webpage. The Danish controls stay below the page.
@MainActor private struct FadedBrowserPage: View {
    @ObservedObject var engine: BrowserEngine
    @State private var answer = ""
    @State private var answeredID: UUID?

    var body: some View {
        BrowserView(engine: engine, showNavBar: false)
            .alert("Besked fra hjemmesiden", isPresented: dialogVisible, presenting: engine.pendingDialog) { dialog in
                if case .prompt = dialog.kind { TextField("Dit svar", text: $answer) }
                if case .alert = dialog.kind {
                    Button("OK") { respond(dialog, allow: true) }
                } else {
                    Button("Annuller", role: .cancel) { respond(dialog, allow: false) }
                    Button("OK") { respond(dialog, allow: true) }
                }
            } message: { dialog in Text(dialog.message) }
            .onChange(of: engine.pendingDialog?.id, initial: true) { _, _ in
                answer = engine.pendingDialog?.defaultText ?? ""
            }
    }

    private func respond(_ dialog: BrowserDialog, allow: Bool) {
        answeredID = dialog.id
        engine.respond(to: dialog.id, ok: allow, text: allow && dialog.kind == .prompt ? answer : nil)
    }

    private var dialogVisible: Binding<Bool> {
        Binding(get: { engine.pendingDialog != nil }, set: { visible in
            guard !visible, let id = engine.pendingDialog?.id else { return }
            // SwiftUI may dismiss before the alert button's action is delivered.
            DispatchQueue.main.async {
                guard answeredID != id, engine.pendingDialog?.id == id else { return }
                engine.respond(to: id, ok: false)
            }
        })
    }
}
