#if canImport(UIKit)
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// FadedAI's voice creator, adapted for the test app's scoped bot profile.
@MainActor struct LabCloneView: View {
    let owner: UUID
    let imported: URL?
    let choose: (LabVoiceChoice, String) -> Void

    init(owner: UUID, imported: URL?, language: String, choose: @escaping (LabVoiceChoice, String) -> Void) {
        self.owner = owner
        self.imported = imported
        self.choose = choose
        _previewLanguage = State(initialValue: language)
    }

    private struct ImportedAudio {
        let copy: URL
        let filename: String
    }
    private enum Removal {
        case clip, model, voice(LabCloneStore.Voice)
    }
    @ObservedObject private var models = LabCloneModels.shared
    @StateObject private var recorder = LabCloneRecorder()
    @StateObject private var preview = LabClonePreview()
    @State private var voices: [LabCloneStore.Voice] = []
    @State private var draft = LabCloneStore.Draft()
    @State private var clip: ImportedAudio?
    @State private var inspecting = false
    @State private var inspected: URL?
    @State private var duration: Double?
    @State private var verifiedUse = false
    @State private var choosing = false
    @State private var leaving = false
    @State private var received = false
    @State private var notice: String?
    @State private var clipNotice: String?
    @State private var optimize = false
    @State private var detect = false
    @State private var detected: String?
    @State private var previewLanguage = "da-DK"
    @State private var removal: Removal?
    @State private var progress: String?
    @State private var operation: Task<Void, Never>?
    @FocusState private var naming: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    private var store: LabCloneStore.Store { .init(owner: owner) }
    private var reference: URL? { recorder.recording ? nil : (clip?.copy ?? recorder.url) }
    private var busy: Bool { operation != nil || models.removing }
    private var recording: Bool { recorder.recording || recorder.waiting }

    private var blocked: String? {
        if busy { return "Vent på den igangværende handling." }
        if !models.available { return LabCloneStore.Failure.model.localizedDescription }
        if recorder.waiting { return "Giv adgang til mikrofonen, eller vælg en lydfil." }
        if recorder.recording { return "Stop optagelsen efter mindst 10 sekunders tale." }
        if draft.cleanName.isEmpty { return "Skriv et navn på stemmen for at fortsætte." }
        if !LabCloneStore.Voice.validName(draft.cleanName) { return LabCloneStore.Failure.name.localizedDescription }
        guard let reference else { return "Optag din stemme, eller vælg en lydfil for at fortsætte." }
        if inspecting || inspected != reference { return "Kontrollerer optagelsen…" }
        guard duration != nil else { return "Vælg en anden fil eller optag igen." }
        guard verifiedUse else { return "Bekræft, at du må bruge optagelsen til en lokal stemme." }
        return nil
    }

    var body: some View {
        List {
            modelSection
            if let progress {
                Section {
                    ProgressView(progress)
                    Button("Stop") { operation?.cancel() }
                }
            }
            if let notice { Text(notice).font(.callout).textSelection(.enabled) }
            if !voices.isEmpty { profiles }
            if models.installed || reference != nil || recording { creation }
        }
        .navigationTitle("Egne stemmer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        .scrollDismissesKeyboard(.interactively)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio]) { result in
            do { receive(try result.get()) }
            catch {
                if (error as? CocoaError)?.code != .userCancelled { notice = "Lydfilen kunne ikke åbnes." }
            }
        }
        .onAppear {
            leaving = false
            models.refresh()
            refresh()
            if draft.name.isEmpty { suggestName(nil) }
            if let imported, !received { received = true; receive(imported) }
        }
        .task(id: reference) { await inspect() }
        .onChange(of: recorder.recording) { _, recording in
            if recording {
                clearImported()
                verifiedUse = false
                suggestName(nil)
            }
        }
        .onChange(of: phase) { _, next in
            if next != .active { preview.stop() }
            if next == .background { recorder.stop() }
        }
        .onDisappear {
            leaving = true
            preview.stop()
            operation?.cancel()
            if operation == nil { clearReference() }
        }
        .confirmationDialog("Bekræft sletning", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible, presenting: removal) { item in
                Button("Slet", role: .destructive) { delete(item) }
                Button("Annuller", role: .cancel) {}
            } message: { item in
                switch item {
                case .clip:
                    Text("Fjern kun den midlertidige optagelse på telefonen. Originalen i Filer eller hos ElevenLabs bevares.")
                case .model:
                    Text("Slet Chatterbox og eventuelle delhentninger for alle bots. Stemmeprofilerne bevares og kan bruges igen efter en ny hentning.")
                case .voice(let voice):
                    Text("Slet profilen \(voice.name) for denne bot? Andre bots, kildelyden og gemte lydklip bevares. Vælg en ny stemme, hvis den er aktiv.")
                }
            }
    }

    private var modelSection: some View {
        Section {
            Label(models.installed ? "Chatterbox · på iPhone" : "Chatterbox · flersproget", systemImage: "waveform")
                .font(.headline)
            if let progress = models.progress {
                ProgressView("Henter stemmemodellen…", value: progress)
                Button("Sæt hentning på pause") { models.pause() }
            } else if !models.installed {
                Text("Hent modellen én gang, gerne på Wi-Fi. Derefter kan iPhone oprette og bruge dine stemmer uden PC eller internet.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button(models.partial ? "Genoptag hentning" : "Hent stemmemodel", systemImage: "arrow.down.circle") {
                    models.download()
                }.disabled(busy)
            }
            if let message = models.notice { Text(message).font(.footnote).foregroundStyle(.secondary) }
            if models.progress == nil && (models.installed || models.partial) {
                Button(models.installed ? "Slet kun modellen" : "Slet delvist hentet model", role: .destructive) {
                    removal = .model
                }.disabled(busy || recording)
            }
            Link("ChatterboxCoreML · kilde og model", destination: URL(string: "https://github.com/iliasaz/chatterbox-coreml")!)
                .font(.footnote)
        }
    }

    private var profiles: some View {
        Section {
            Picker("Prøvesprog", selection: $previewLanguage) {
                Text("Dansk").tag("da-DK")
                Text("Engelsk · USA").tag("en-US")
            }.disabled(preview.playing || busy)
            .onChange(of: previewLanguage) { _, _ in preview.resetApproval() }
            ForEach(voices) { voice in
                let ready = models.available && store.ready(voice.id)
                let playing = preview.listening == voice.id
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(voice.name).font(.headline)
                        Spacer()
                        Button { play(voice) } label: {
                            Image(systemName: playing ? "stop.circle" : "play.circle").font(.title2)
                        }.frame(width: 44, height: 44)
                            .accessibilityLabel((playing ? "Stop " : "Hør ") + voice.name)
                            .disabled(!ready || busy || recording)
                        Button("Slet stemme", systemImage: "trash", role: .destructive) {
                            removal = .voice(voice)
                        }.labelStyle(.iconOnly).frame(width: 44, height: 44).disabled(busy || recording)
                    }
                    if models.available && !ready {
                        Text("Profilens data mangler. Opret den igen fra en optagelse.")
                    } else if ready && !voice.previewApproved && !preview.heard.contains(voice.id) {
                        Text("Lyt til hele prøven før godkendelse.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Button(voice.previewApproved ? "Brug denne stemme" : "Godkend prøven og vælg stemmen") {
                        select(voice)
                    }.disabled(!ready || busy || recording || (!voice.previewApproved && !preview.heard.contains(voice.id)))
                }.buttonStyle(.borderless)
            }
        } header: {
            Text("Denne bots stemmer")
        }
    }

    private var creation: some View {
        Section {
            HStack(spacing: 8) {
                TextField("Stemmens navn", text: Binding(get: { draft.name }, set: { draft.edit($0) }))
                    .focused($naming).autocorrectionDisabled().submitLabel(.done).onSubmit { naming = false }
                    .accessibilityIdentifier("voice.create.name")
                if !draft.name.isEmpty {
                    Button { draft.edit(""); naming = true } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.buttonStyle(.borderless).accessibilityLabel("Ryd navnet")
                }
            }
            Text("Brug 10–60 sekunders tydelig tale uden musik, højst 20 MB. 25–30 sekunder er bedst.")
                .font(.footnote).foregroundStyle(.secondary)
            if recorder.recording {
                Button("Stop optagelsen · \(Int(recorder.seconds)) sek.", systemImage: "stop.circle") {
                    recorder.stop()
                }
            } else if recorder.waiting {
                ProgressView("Venter på mikrofonen…")
            } else {
                if let reference {
                    Label(clip?.filename ?? "Mikrofonoptagelse", systemImage: "waveform")
                    if reference == inspected, let duration {
                        Text("\(duration.formatted(.number.precision(.fractionLength(1)))) sekunder")
                            .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    }
                    if let clipNotice { Text(clipNotice).foregroundStyle(.orange).font(.footnote) }
                    Button(preview.playing && preview.listening == nil ? "Stop afspilning" : "Hør optagelsen",
                           systemImage: "play.circle") {
                        if preview.playing && preview.listening == nil { preview.stop() }
                        else {
                            naming = false
                            notice = nil
                            do { try preview.play(reference) }
                            catch { notice = "Lydfilen kunne ikke afspilles. Prøv en anden optagelse." }
                        }
                    }
                    Button(clip == nil ? "Slet optagelse" : "Fjern lydkopi", systemImage: "trash", role: .destructive) {
                        removal = .clip
                    }
                    Text("Den midlertidige lydkopi fjernes, når du erstatter den, opretter stemmen eller lukker. Originalen og andre bots bevares.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button(reference == nil ? "Optag med mikrofonen" : "Optag igen", systemImage: "mic") {
                    preview.stop()
                    naming = false
                    notice = nil
                    recorder.start()
                }
                Button(reference == nil ? "Vælg en lydfil" : "Vælg en anden lydfil", systemImage: "folder") {
                    preview.stop()
                    naming = false
                    choosing = true
                }
            }
            if let message = recorder.notice { Text(message).font(.footnote) }
            if reference != nil {
                Toggle("Optimér lyd i en midlertidig kopi", isOn:$optimize)
                Text("Dæmper svag baggrundsstøj, udjævner niveauet og forkorter lange pauser. Originalen bevares.").font(.caption)
                Toggle("Vurdér optagelsens sprog på iPhone", isOn:$detect)
                    .task(id: detect ? reference : nil) {
                        detected = nil
                        guard detect, let reference else { return }
                        let hint = await LabLocalListen.detect(reference)
                        if !Task.isCancelled { detected = hint }
                    }
                if let detected, detect { Text(detected).font(.caption) }
                Toggle("Det er min stemme, eller jeg har tilladelse til at gengive den lokalt.", isOn: $verifiedUse)
            }
            if let blocked, !busy {
                Label(blocked, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("voice.create.help")
            }
            Button("Opret prøvestemmen", systemImage: "waveform.badge.plus") { create() }
                .disabled(blocked != nil)
                .accessibilityIdentifier("voice.create.submit")
        } header: {
            Text("Opret en ny stemme")
        }.disabled(busy)
    }

    private func refresh() {
        do { voices = try store.list() }
        catch { voices = []; notice = "Stemmeprofilerne kunne ikke åbnes. Lås telefonen op og prøv igen." }
    }

    private func suggestName(_ original: URL?) {
        draft.suggest(from: original, existing: voices.map(\.name))
    }

    private func inspect() async {
        inspected = nil
        duration = nil
        clipNotice = nil
        guard let url = reference else { inspecting = false; return }
        inspecting = true
        do {
            let seconds = try await LabClone.inspect(url)
            guard !Task.isCancelled, url == reference else { return }
            duration = seconds
        } catch {
            guard !Task.isCancelled, url == reference else { return }
            clipNotice = (error as? LabCloneStore.Failure)?.localizedDescription
                ?? "Lyden kunne ikke læses. Prøv en anden optagelse."
        }
        inspecting = false
        inspected = url
    }

    private func run(_ message: String, _ action: @escaping @MainActor () async throws -> Void) {
        guard !leaving, !busy else { return }
        preview.stop()
        naming = false
        notice = nil
        progress = message
        operation = Task {
            defer {
                if leaving { clearReference() }
                operation = nil
                progress = nil
            }
            do { try Task.checkCancellation(); try await action() }
            catch {
                if !Task.isCancelled {
                    notice = (error as? LabCloneStore.Failure)?.localizedDescription
                        ?? (error as? LabVoiceFailure)?.localizedDescription
                        ?? "Handlingen mislykkedes. Kontrollér optagelsen, lagerplads og ledig hukommelse."
                }
                refresh()
            }
        }
    }

    private func receive(_ url: URL) {
        run("Henter lydprøven til iPhone…") {
            let copy = try await LabClone.importFile(url)
            guard !Task.isCancelled, !leaving else { try? FileManager.default.removeItem(at: copy); return }
            clearReference()
            clip = ImportedAudio(copy: copy, filename: imported == url ? "Lydprøve fra ElevenLabs" : url.lastPathComponent)
            suggestName(imported == url ? nil : url)
        }
    }

    private func clearImported() {
        if let clip { try? FileManager.default.removeItem(at: clip.copy) }
        clip = nil
    }

    private func clearReference() {
        preview.stop()
        recorder.clear()
        clearImported()
        duration = nil
        inspected = nil
        clipNotice = nil
        verifiedUse = false
    }

    private func create() {
        guard blocked == nil, let reference else { return }
        let name = draft.cleanName
        run("Opretter stemmen på iPhone…") {
            let voice = try await LabClone.create(owner: owner, name: name, reference: reference, optimize: optimize)
            clearReference()
            refresh()
            draft = .init()
            suggestName(nil)
            notice = "Prøvestemmen \(voice.name) er klar. Hør den, før du vælger den."
        }
    }

    private func play(_ voice: LabCloneStore.Voice) {
        if preview.listening == voice.id { preview.stop(); return }
        run("Danner en ny prøve på iPhone…") {
            let wav = try await LabClone.preview(owner: owner, id: voice.id, language: previewLanguage)
            try Task.checkCancellation()
            guard phase == .active, !leaving else { return }
            try preview.play(data: wav, profile: voice.id)
        }
    }

    private func select(_ voice: LabCloneStore.Voice) {
        preview.stop()
        guard models.available else { notice = LabCloneStore.Failure.model.localizedDescription; return }
        do {
            let approved = try store.approve(voice.id, heard: preview.heard)
            choose(LabVoiceChoice(kind: .clone, id: approved.id.uuidString.lowercased(), name: approved.name), previewLanguage)
        } catch { notice = "Afspil hele prøven igen, og kontrollér den ledige plads." }
    }

    private func delete(_ item: Removal) {
        guard !busy, !recording else { return }
        preview.stop()
        switch item {
        case .clip:
            clearReference()
            suggestName(nil)
            notice = nil
        case .model:
            Task { await models.removeModel() }
        case .voice(let voice):
            guard !LabVoiceGate.busy else { notice = LabCloneStore.Failure.busy.localizedDescription; return }
            do {
                try store.remove(voice.id)
                notice = "Stemmeprofilen er fjernet."
            } catch { notice = LabCloneStore.Failure.removal.localizedDescription }
            refresh()
        }
    }
}
#endif
