import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor struct OwnVoiceSection: View {
    let selected: String
    let previewing: String?
    let choose: (String) -> Void
    let preview: (DownloadedAgentVoice) -> Void
    let stop: () -> Void
    let createVoice: () -> Void
    @ObservedObject private var manager = ClonedVoiceManager.shared
    @State private var removing: ClonedVoice.Voice?
    @State private var removeModel = false
    var body: some View {
        Section("Egne stemmer fra optagelse") {
            Text("Opret en stemme fra 25–30 sekunders tydelig tale. Prøv den på dansk, og vælg selv, hvilken agent der skal bruge den.").font(.footnote).foregroundStyle(.secondary)
            if let progress = manager.progress {
                ProgressView("Henter flersproget stemmemodel…", value: progress)
                Button("Sæt hentning på pause") { manager.pause() }
            } else if !manager.installed {
                Text("Kræver en særskilt modelpakke. Appen kontrollerer pladsen til de filer, der mangler. Efter hentning foregår oprettelse og tale på telefonen.").font(.footnote)
                Button("Hent eller fortsæt stemmemodellen", systemImage: "arrow.down.circle") { manager.download() }.frame(minHeight: 44)
            }
            Button {
                stop()
                createVoice()
            } label: {
                Label("Opret en stemme", systemImage: "waveform.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!manager.installed)
            .accessibilityIdentifier("voice.create.open")
            if !manager.installed {
                FadedDetailText("Du kan oprette og afprøve stemmer, når den flersprogede model er hentet færdig.")
            }
            ForEach(manager.voices) { voice in
                let local = DownloadedAgentVoice(code: "clone." + voice.id.uuidString.lowercased())
                let ready = manager.installed && ClonedVoice.Store().ready(voice.id)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(voice.name).font(.headline); Spacer()
                        if selected == local.id { Image(systemName: "checkmark.circle.fill") }
                        Button { preview(local) } label: { Image(systemName: previewing == local.id ? "stop.circle" : "play.circle").font(.title2) }
                            .frame(width: 44, height: 44).buttonStyle(.borderless)
                            .accessibilityLabel((previewing == local.id ? "Stop " : "Hør ") + voice.name).disabled(!ready)
                        Button("Slet stemme", systemImage: "trash", role: .destructive) { removing = voice }.labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }
                    if manager.installed && !ready { FadedDetailText("Stemmens lyddata mangler. Opret den igen fra en optagelse.") }
                    else if ready && !voice.previewApproved { FadedDetailText("Prøvestemme · hør den før du vælger den") }
                    Button(voice.previewApproved ? "Vælg denne stemme" : "Godkend prøven og vælg stemmen") {
                        manager.approve(voice)
                        if manager.voices.first(where: { $0.id == voice.id })?.previewApproved == true { choose(local.id) }
                    }.frame(minHeight: 44).disabled(!ready)
                }
            }
            if let notice = manager.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            if manager.progress == nil && (manager.installed || manager.partial) {
                Button(manager.installed ? "Slet kun den flersprogede model" : "Slet delvist hentet model", role: .destructive) { removeModel = true }
                    .frame(minHeight: 44)
            }
            Link("ChatterboxCoreML · kilde og model", destination: URL(string: "https://github.com/iliasaz/chatterbox-coreml")!).font(.footnote)
        }
        .onAppear { manager.refresh() }
        .confirmationDialog("Slet \(removing?.name ?? "stemmen") fra telefonen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Slet stemmen", role: .destructive) { if let removing { stop(); manager.remove(removing) }; removing = nil }
        }
        .confirmationDialog("Slet modelpakken? Dine navngivne stemmer bevares.", isPresented: $removeModel, titleVisibility: .visible) {
            Button("Slet modelpakken", role: .destructive) { stop(); Task { await manager.removeModel() } }
        }
    }
}

@MainActor struct VoiceCloneCreationView: View {
    private struct ImportedAudio {
        let copy: URL
        let filename: String
    }
    @StateObject private var recorder = ClonedVoiceRecorder()
    @StateObject private var preview = RecordingPreview()
    @State private var draft = ClonedVoice.Draft()
    @State private var imported: ImportedAudio?
    @State private var inspected: URL?
    @State private var duration: Double?
    @State private var choosing = false
    @State private var busy = false
    @State private var leaving = false
    @State private var made: ClonedVoice.Voice?
    @State private var notice: String?
    @State private var operation: Task<Void, Never>?
    @FocusState private var naming: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast

    private var reference: URL? { recorder.recording ? nil : (imported?.copy ?? recorder.url) }
    private var blocked: String? {
        if busy { return "Vent på, at stemmen bliver oprettet, eller tryk Stop." }
        if recorder.waiting { return "Giv adgang til mikrofonen, eller vælg en lydfil." }
        if recorder.recording { return "Stop optagelsen efter mindst 10 sekunders tale." }
        if draft.cleanName.isEmpty { return "Skriv et navn på stemmen for at fortsætte." }
        guard let reference else { return "Optag din stemme, eller vælg en lydfil for at fortsætte." }
        guard inspected == reference else { return "Kontrollerer optagelsen…" }
        guard let duration else { return "Lyden kunne ikke læses. Prøv en anden fil eller en ny optagelse." }
        guard (10...60).contains(duration) else { return "Brug 10–60 sekunders tale. Vælg en anden fil, eller optag igen." }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.l) {
                    if let made {
                        Label("Stemmen er oprettet", systemImage: "checkmark.circle.fill")
                            .font(.title2.bold()).foregroundStyle(palette.green)
                        Text("Hør \(made.name) i stemmelisten, og godkend prøven, hvis du vil bruge den.")
                        FadedPrimaryButton("Tilbage til stemmerne", icon: "waveform") { dismiss() }
                    } else {
                        nameField
                        referenceCard
                        if let notice { Text(notice).foregroundStyle(palette.coralText).textSelection(.enabled) }
                        if busy {
                            ProgressView("Opretter stemmen lokalt… Første gang kan det tage lidt tid.")
                            Button("Stop") { operation?.cancel() }.frame(minHeight: 44)
                        } else {
                            if let blocked {
                                Label(blocked, systemImage: "info.circle").font(.subheadline)
                                    .foregroundStyle(palette.secondary)
                                    .accessibilityIdentifier("voice.create.help")
                            }
                            FadedPrimaryButton("Opret prøvestemmen", icon: "waveform.path") { create() }
                                .disabled(blocked != nil)
                                .accessibilityIdentifier("voice.create.submit")
                        }
                    }
                }
                .foregroundStyle(palette.text).padding(FadedSpacing.edge)
                .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { FadedBackground() }
            .navigationTitle("Ny stemme").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { operation?.cancel(); dismiss() } }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio]) { result in
                do { try importFile(result.get()) }
                catch {
                    if (error as? CocoaError)?.code != .userCancelled {
                        notice = "Vælg en lydfil på højst 20 MB i WAV, MP3, M4A, AAC, AIFF, CAF eller FLAC."
                    }
                }
            }
            .onAppear { leaving = false; if draft.name.isEmpty { suggestName(nil) } }
            .task(id: reference) {
                guard let url = reference else { inspected = nil; duration = nil; return }
                let length = try? await AVURLAsset(url: url).load(.duration)
                guard !Task.isCancelled, url == reference else { return }
                if let seconds = length?.seconds, seconds.isFinite, seconds > 0 { duration = seconds }
                else { duration = nil }
                inspected = url
            }
            .onChange(of: recorder.recording) { _, recording in
                if recording { clearImported(); suggestName(nil) }
            }
            .onChange(of: phase) { _, next in
                if next != .active { preview.stop() }
                if next == .background { recorder.stop() }
            }
            .onDisappear {
                leaving = true
                preview.stop()
                operation?.cancel()
                if !busy { clearReference() }
            }
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            Text("Giv stemmen sit eget navn").font(.title2.bold())
                .accessibilityIdentifier("voice.create.heading")
            HStack(spacing: 8) {
                TextField("Stemmens navn", text: Binding(get: { draft.name }, set: { draft.edit($0) }),
                          prompt: Text("Fx Min stemme").foregroundStyle(palette.supportingText(increasedContrast: contrast == .increased)))
                    .focused($naming).textFieldStyle(.plain)
                    .autocorrectionDisabled().submitLabel(.done).onSubmit { naming = false }
                    .accessibilityLabel("Stemmens navn").accessibilityIdentifier("voice.create.name")
                if !draft.name.isEmpty {
                    Button { draft.edit(""); naming = true } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("Ryd navnet")
                }
            }
            .padding(.leading, 14).padding(.trailing, 6)
            .frame(minHeight: 54).fadedInputSurface(focused: naming).disabled(busy)
            FadedDetailText("Du kan ændre navnet, inden du opretter stemmen. Højst 60 tegn.")
        }
    }

    private var referenceCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                Text("Stemmeprøve").font(.headline)
                FadedDetailText("Brug 10–60 sekunders tydelig tale uden musik. 25–30 sekunder er bedst. Lydfiler må fylde op til 20 MB.")
                if recorder.recording {
                    ProgressView(value: min(1, recorder.seconds / 30))
                    Text("\(Int(recorder.seconds)) af 30 sekunder").monospacedDigit()
                    FadedSecondaryButton("Stop optagelsen", icon: "stop.circle") { recorder.stop() }
                } else if recorder.waiting {
                    ProgressView("Venter på mikrofonen…")
                } else {
                    if let reference {
                        Divider()
                        Label {
                            Text(verbatim: imported?.filename ?? "Mikrofonoptagelse")
                                .font(.headline).fixedSize(horizontal: false, vertical: true)
                        } icon: { Image(systemName: "waveform") }
                        .accessibilityIdentifier("voice.create.reference")
                        if reference == inspected, let duration {
                            Text("\(duration.formatted(.number.precision(.fractionLength(1)))) sekunder")
                                .font(.subheadline).monospacedDigit().foregroundStyle(palette.secondary)
                        }
                        FadedSecondaryButton(preview.playing ? "Stop afspilning" : "Hør optagelsen",
                                             icon: preview.playing ? "stop.circle" : "play.circle") {
                            if preview.playing { preview.stop() }
                            else {
                                naming = false; notice = nil
                                do { try preview.play(reference) }
                                catch { notice = "Lydfilen kunne ikke afspilles. Prøv en anden optagelse." }
                            }
                        }.accessibilityIdentifier("voice.create.preview")
                        Button(imported == nil ? "Slet optagelse" : "Fjern lydkopi", systemImage: "trash", role: .destructive) {
                            clearReference(); suggestName(nil); notice = nil
                        }.frame(minHeight: 44)
                        FadedDetailText(imported == nil
                            ? "Optagelsen slettes, når du erstatter den, opretter stemmen eller lukker."
                            : "Kun den midlertidige kopi fjernes. Originalen bevares i Filer.")
                        Divider()
                    }
                    FadedSecondaryButton(reference == nil ? "Optag med mikrofonen" : "Optag igen", icon: "mic") {
                        preview.stop(); naming = false; notice = nil; recorder.start()
                    }
                    FadedSecondaryButton(reference == nil ? "Vælg en lydfil" : "Vælg en anden lydfil", icon: "folder") {
                        preview.stop(); naming = false; choosing = true
                    }
                }
                if let message = recorder.notice { FadedDetailText(message) }
            }.disabled(busy)
        }
    }

    private func suggestName(_ original: URL?) {
        draft.suggest(from: original, existing: ClonedVoiceManager.shared.voices.map(\.name))
    }

    private func importFile(_ url: URL) throws {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        let ext = url.pathExtension.lowercased()
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              (1...20_000_000).contains(info.fileSize ?? 0),
              ["wav","mp3","m4a","aac","aiff","aif","caf","flac"].contains(ext) else { throw ClonedVoice.Failure.recording }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("FadedAI-reference-" + UUID().uuidString + "." + ext)
        do { try FileManager.default.copyItem(at: url, to: copy) }
        catch { try? FileManager.default.removeItem(at: copy); throw error }
        clearReference()
        imported = ImportedAudio(copy: copy, filename: url.lastPathComponent)
        suggestName(url)
        notice = nil
    }

    private func clearImported() {
        if let imported { try? FileManager.default.removeItem(at: imported.copy) }
        imported = nil
    }

    private func clearReference() {
        preview.stop()
        recorder.clear()
        clearImported()
        duration = nil
        inspected = nil
    }

    private func create() {
        guard blocked == nil, let reference else { return }
        preview.stop(); naming = false; busy = true; notice = nil
        let name = draft.cleanName
        operation = Task {
            defer {
                if leaving || made != nil { clearReference() }
                busy = false; operation = nil
            }
            do { made = try await ClonedVoiceManager.shared.create(name: name, reference: reference) }
            catch { if !Task.isCancelled { notice = (error as? ClonedVoice.Failure)?.errorDescription ?? "Prøven kunne ikke oprettes. Tjek optagelsen og den ledige plads, og prøv igen." } }
        }
    }
}
