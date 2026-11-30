import Gepetto
import SwiftUI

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

@MainActor struct AgentBrowserView: View {
    let bot: VillageBot
    let model: String
    var initialTask = ""
    var onResult: (String) -> Void = { _ in }
    @StateObject private var agent: BrowserAgent
    @State private var taskText = ""
    @State private var humanNote = ""
    @State private var chosenModel = "apple"
    @State private var record = BrowserWork.Record()
    @State private var busy = false
    @State private var saved = false
    @State private var showModels = false
    @State private var operation: Task<Void, Never>?
    @State private var consentNeedsChoice = false
    @State private var largerBrowser = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    init(bot: VillageBot, model: String, initialTask: String = "", onResult: @escaping (String) -> Void = { _ in }) {
        self.bot = bot; self.model = model; self.initialTask = initialTask; self.onResult = onResult
        var options = ObservationOptions(); options.maxElements = 14; options.maxTextChars = 750
        var configuration = BrowserAgentConfiguration(maxIterations: 18, visualPaceMs: 350, observation: options, historyWindow: 3)
        configuration.accentCSSColor = "#5B9DFF"; configuration.autoDismissConsent = false
        configuration.useScriptedFlowForMultiURLTasks = false
        _agent = StateObject(wrappedValue: BrowserAgent(configuration: configuration))
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(bot.name) arbejder på nettet").font(.title2.bold())
                    Text("Browseren bruger telefonens internet. Modellen og arbejdet kører på din iPhone. Du kan tage over på siden undervejs.").font(.subheadline).foregroundStyle(.secondary)
                    FadedCard {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Fx: Brug browseren til at finde åbningstider på…", text: $taskText, axis: .vertical).lineLimit(2...5).disabled(busy)
                                .textFieldStyle(.plain).padding(14).fadedGlassSurface(radius: 16)
                                .onChange(of: taskText) { _, text in if text.count > 2_000 { taskText = String(text.prefix(2_000)) } }
                            Button(PhoneModels.textModelName(chosenModel), systemImage: "iphone") { showModels = true }.frame(minHeight: 44).disabled(busy)
                            FadedPrimaryButton("Start opgaven", icon: "globe") { start() }.disabled(busy || taskText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !PhoneModels.isReady(chosenModel))
                            if !PhoneModels.isReady(chosenModel) { Text("Vælg eller hent en telefonmodel for at starte.").font(.caption) }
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
                    if !record.answer.isEmpty || record.failure != nil {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(record.receipt).textSelection(.enabled)
                                if !record.answer.isEmpty {
                                    Button(saved ? "Gemt i chatten" : "Gem resultat i chatten", systemImage: "checkmark.bubble") { onResult(record.receipt); saved = true }.frame(minHeight: 44).disabled(busy || saved)
                                }
                            }
                        }
                    }
                }.padding()
            }.background { FadedBackground() }.navigationTitle("Agentbrowser").navigationBarTitleDisplayMode(.inline)
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        if consentNeedsChoice {
                            Text("Siden venter på dit valg om cookies. Vælg på siden, og giv derefter opgaven tilbage til agenten.").font(.footnote)
                        }
                        controls
                    }.padding(12).frame(maxWidth: .infinity).background(.regularMaterial)
                }
                .toolbar { Button("Luk") { stop(); agent.shutdown(); dismiss() } }
                .onAppear { if taskText.isEmpty { taskText = initialTask; chosenModel = model }; agent.start() }
                .sheet(isPresented: $showModels, onDismiss: { chosenModel = UserDefaults.standard.string(forKey: PhoneModels.selectionKey) ?? chosenModel }) { PhoneModelsView() }
                .onChange(of: phase) { _, next in if next != .active { agent.pause() } }
                .onDisappear { stop(); agent.shutdown() }
                .task(id: busy) {
                    while busy, !Task.isCancelled {
                        if phase == .active, agent.controlState == .running, let browser = agent.executor?.engine,
                           (try? await browser.evaluateJavaScript(BrowserWork.consentProbe)) as? Bool == true {
                            consentNeedsChoice = true
                            agent.takeOver()
                        }
                        do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                    }
                }
        }
    }
    @ViewBuilder private var controls: some View {
        switch agent.controlState {
        case .running:
            HStack { Button("Pause", systemImage: "pause") { agent.pause() }; Button("Jeg tager over", systemImage: "hand.raised") { agent.takeOver() }; Button("Stop", systemImage: "stop") { stop() } }.frame(minHeight: 44)
        case .paused:
            HStack { Button("Fortsæt", systemImage: "play") { agent.resume() }; Button("Jeg tager over") { agent.takeOver() }; Button("Stop") { stop() } }.frame(minHeight: 44)
        case .waitingForUser(let request):
            FadedCard {
                VStack(alignment: .leading, spacing: 12) {
                    switch request {
                    case .takeover:
                        Text("Du styrer siden nu. Log ind eller gør det nødvendige, og giv derefter opgaven tilbage.")
                        TextField("En besked til agenten (valgfri)", text: $humanNote)
                        Button("Fortsæt med \(bot.name)") {
                            agent.handBack(note: String(humanNote.prefix(500))); humanNote = ""; consentNeedsChoice = false
                        }.frame(minHeight: 44)
                    case .confirm(_, let summary, _):
                        Text(summary); HStack { Button("Udfør handlingen") { agent.respond(allow: true) }; Button("Afvis") { agent.respond(allow: false) } }.frame(minHeight: 44)
                    case .question(let question):
                        Text(question); TextField("Dit svar", text: $humanNote)
                        Button("Svar") { agent.answer(String(humanNote.prefix(1_000))); humanNote = "" }.frame(minHeight: 44).disabled(humanNote.isEmpty)
                    }
                    Button("Stop opgaven") { stop() }.frame(minHeight: 44)
                }
            }
        default: if busy { ProgressView("Kontrollerer resultatet på siden…") }
        }
    }
    private func stop() { agent.stop(); operation?.cancel() }
    private func start() {
        guard !busy else { return }; busy = true; saved = false; record = .init(); consentNeedsChoice = false
        let request = taskText, selected = chosenModel
        operation = Task {
            defer { busy = false }
            await agent.run(task: request, engine: FadedBrowserEngine(modelID: selected)) { event in
                switch event {
                case .complete(let answer): record.answer = String(answer.prefix(8_000))
                case .failed(let reason, let partial): record.failure = reason; record.answer = String(partial.prefix(8_000))
                default: break
                }
            }
            guard !Task.isCancelled, record.failure == nil, !record.answer.isEmpty else { return }
            do {
                guard let browser = agent.executor?.engine else { throw BrowserWork.Failure.proof }
                let text = try await browser.extractText(); try Task.checkCancellation()
                record.observed = String(text.prefix(4_500)); record.source = BrowserWork.sourceURL(agent.currentURL)
                guard record.source != nil else { throw BrowserWork.Failure.proof }
                var proof = ""
                try await PhoneModels.reply(modelID: selected, prompt: BrowserWork.verification(task: request, answer: record.answer, observed: record.observed), instructions: "Svar kun med JSON. Kontroller resultatet; udfør intet.") { proof = $0 }
                try Task.checkCancellation(); record.proof = try BrowserWork.Proof.decode(proof, observed: record.observed)
            } catch { if !Task.isCancelled { record.failure = error.localizedDescription } }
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
