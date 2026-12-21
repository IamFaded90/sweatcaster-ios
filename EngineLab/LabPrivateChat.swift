import SwiftUI
import LocalAuthentication

struct LabWorldNote: Identifiable {
    let id = UUID()
    var keyword = ""
    var detail = ""
}

struct LabPrivateScene {
    var character = ""
    var persona = ""
    var setting = ""
    var notes: [LabWorldNote] = []

    func instructions(for recentText: String) -> String {
        var lines = ["Du er en privat samtalepartner. Svar på brugerens sprog og følg den aftalte rolle."]
        for (label, value) in [("Din karakter", character), ("Brugerens rolle", persona), ("Scene", setting)] {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { lines.append(label + ": " + String(text.prefix(400))) }
        }
        let words = Set(recentText.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        for note in notes {
            let key = note.keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let detail = note.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            if words.contains(key), !detail.isEmpty {
                lines.append("Verdensnote om " + String(key.prefix(60)) + ": " + String(detail.prefix(200)))
            }
        }
        return lines.joined(separator:"\n")
    }
}

@MainActor struct LabPrivateChat: View {
    var imagesOnly = false
    var startWithShore = false
    // Only the visual preferences enter this screen, never a bot, task or conversation.
    var figure: LabImageFigure? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var unlocked = false
    @State private var models = GGUFPhoneModel.installed
    @State private var selected = ""
    @State private var scene = LabPrivateScene()
    @State private var marks = Set<Int>()
    @State private var onlyMarks = false
    @State private var draft = ""
    @State private var turns: [PhoneModels.ChatExchange] = []
    @State private var work: Task<Void,Never>?
    @State private var ticket = UUID()
    @State private var context: LAContext?
    @State private var notice = ""

    var body: some View {
        NavigationStack {
            Group {
                if unlocked && phase == .active {
                    if imagesOnly {
                        List { LabPrivateImages(startWithShore: startWithShore, figure: figure) }
                            .scrollContentBackground(.hidden)
                            .background(LabPalette.dusk.ignoresSafeArea())
                    } else {
                    VStack(spacing: 0) {
                        ScrollViewReader { reader in
                            List {
                                Text("Kun på iPhone. Samtalen ryddes ved lukning og i baggrunden.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                if models.isEmpty {
                                    Text("Hent en lokal GGUF-model under Hent model for at bruge privat chat.")
                                } else {
                                    Picker("Privat model", selection:$selected) {
                                        ForEach(models) { Text($0.name).tag($0.id) }
                                    }.disabled(!turns.isEmpty || work != nil)
                                }
                                LabPrivateImages(figure: figure)
                                DisclosureGroup("Karakter og verden") {
                                    TextField("Hvem spiller modellen?", text:$scene.character, axis:.vertical)
                                    TextField("Din rolle", text:$scene.persona, axis:.vertical)
                                    TextField("Hvor starter scenen?", text:$scene.setting, axis:.vertical)
                                    ForEach($scene.notes) { $note in
                                        VStack(alignment:.leading) {
                                            TextField("Nøgleord, fx fyrtårnet", text:$note.keyword)
                                            TextField("Hvad skal modellen vide?", text:$note.detail, axis:.vertical)
                                            Button("Fjern note", role:.destructive) {
                                                scene.notes.removeAll { $0.id == note.id }
                                            }
                                        }
                                    }
                                    if scene.notes.count < 8 {
                                        Button("Tilføj verdensnote") { scene.notes.append(LabWorldNote()) }
                                    }
                                }.disabled(work != nil)
                                if !marks.isEmpty {
                                    Toggle("Vis kun bogmærker", isOn:$onlyMarks)
                                }
                                ForEach(turns.indices.filter { !onlyMarks || marks.contains($0) }, id:\.self) { i in
                                    VStack(alignment:.leading, spacing:8) {
                                        Text(turns[i].prompt).bold()
                                        Text(turns[i].reply)
                                        Button(marks.contains(i) ? "Fjern bogmærke" : "Sæt bogmærke",
                                               systemImage:marks.contains(i) ? "bookmark.fill" : "bookmark") {
                                            if marks.contains(i) { marks.remove(i) } else { marks.insert(i) }
                                            if marks.isEmpty { onlyMarks = false }
                                        }.buttonStyle(.borderless)
                                    }
                                }
                            }
                            .scrollDismissesKeyboard(.interactively)
                            .onChange(of: turns.count) { old, count in
                                guard count > old else { return }
                                Task { @MainActor in
                                    await Task.yield()
                                    reader.scrollTo(count - 1, anchor: .top)
                                }
                            }
                        }
                        if !notice.isEmpty {
                            Text(notice).font(.footnote).padding(.horizontal)
                        }
                        privateComposer
                            .layoutPriority(1)
                            .accessibilityIdentifier("private.chat.composer")
                    }
                    }
                } else {
                    Button(imagesOnly ? "Lås billedstudiet op" : "Lås privat chat op", systemImage:"lock", action:unlock)
                        .disabled(context != nil || phase != .active)
                }
            }
            .scrollContentBackground(.hidden)
            .background(LabPalette.dusk.ignoresSafeArea())
            .navigationTitle(imagesOnly ? "Privat billedstudie" : "Privat chat")
            .safeAreaInset(edge:.bottom) {
                if imagesOnly {
                    Text(notice.isEmpty ? "Variationerne ryddes, når du forlader studiet." : notice)
                        .font(.footnote).padding()
                } else if !unlocked && !notice.isEmpty {
                    Text(notice).font(.footnote).padding()
                }
            }
            .toolbar { Button("Luk") { clear(); dismiss() } }
        }
        .onAppear { selected = (models.first(where:{ $0.isDolphin8B }) ?? models.first)?.id ?? "" }
        .onChange(of:phase) { _,next in if next == .background { clear() } }
        .onDisappear { clear() }
    }

    private var privateComposer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Image(systemName: "lock.fill").frame(minHeight: 44).accessibilityLabel("Privat chat")
            TextField("Privat besked", text:$draft, axis:.vertical)
                .autocorrectionDisabled()
                .lineLimit(1...4)
                .frame(minHeight: 44)
                .padding(.leading, 14)
            if work != nil {
                Button("Stop svar", systemImage: "stop.circle.fill") { work?.cancel() }
                    .frame(width: 44, height: 44)
            } else {
                Button("Send", systemImage: "arrow.up.circle.fill", action: send)
                    .frame(width: 44, height: 44)
                    .disabled(models.isEmpty || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .imageScale(.large)
        .padding(6)
        .labGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 6)
    }

    private func clear() {
        ticket = UUID()
        context?.invalidate()
        context = nil
        work?.cancel()
        work = nil
        unlocked = false
        draft = ""
        turns = []
        marks = []
        onlyMarks = false
        scene = LabPrivateScene()
        notice = ""
    }

    private func unlock() {
        let auth = LAContext()
        context = auth
        let expected = ticket
        Task {
            defer { if context === auth { context = nil } }
            do {
                let success = try await auth.evaluatePolicy(.deviceOwnerAuthentication, localizedReason:"Åbn privat chat")
                if ticket == expected { unlocked = success; notice = "" }
            } catch { if ticket == expected { notice = "Privat chat er låst." } }
        }
    }

    private func send() {
        guard unlocked, phase == .active, work == nil,
              let model = models.first(where:{ $0.id == selected }) else { return }
        let question = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        let expected = ticket
        let history = Array(turns.suffix(6))
        let instructions = scene.instructions(for: [history.last?.prompt, history.last?.reply, question]
            .compactMap { $0 }.joined(separator:" "))
        onlyMarks = false
        notice = "Skriver på iPhone…"
        work = Task {
            defer { if expected == ticket { work = nil } }
            do {
                try await LabVoiceGate.beginInference()
                defer { LabVoiceGate.endInference() }
                GGUFPhoneRuntime.releaseIdleWeights()
                let result = try await GGUFPhoneRuntime.generate(model, prompt:question,
                    instructions:instructions,
                    history:history, maximumTokens:512, update:{ _ in })
                try Task.checkCancellation()
                guard expected == ticket else { return }
                turns.append(.init(prompt:question, reply:result.reply))
                if draft.trimmingCharacters(in:.whitespacesAndNewlines) == question { draft = "" }
                notice = result.reachedLimit ? "Svaret nåede modellens længdegrænse." : ""
            } catch { if expected == ticket { notice = Task.isCancelled ? "Svar stoppet." : error.localizedDescription } }
        }
    }
}
