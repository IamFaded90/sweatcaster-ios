import AVFoundation
import MusicWorkbenchRuntime
import PhotosUI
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
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoTarget: ClonedVoice.Voice?
    var body: some View {
        Section("Din egen stemme · på iPhone") {
            if let progress = manager.progress {
                ProgressView("Henter stemmepakken · \(progress.formatted(.percent.precision(.fractionLength(0))))", value: progress)
                Button("Sæt hentning på pause") { manager.pause() }
            } else if manager.installed {
                MusicPictureButton(title: "Lav din egen stemme", art: .mic, symbol: "mic.fill", height: 128) {
                    stop()
                    createVoice()
                }.accessibilityIdentifier("voice.create.open")
                .accessibilityHint("Optag din stemme, eller vælg en lydfil på iPhone")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    MusicPictureButton(title: manager.partial ? "Fortsæt hentning" : "Hent stemmepakken",
                                       art: .mic, symbol: "arrow.down.circle", height: 128) {
                        stop(); manager.download()
                    }
                    FadedDetailText("Optag din stemme efter hentning. Både optagelse og oplæsning virker uden PC.")
                }
            }
            ForEach(manager.voices) { voice in
                let local = DownloadedAgentVoice(code: "clone." + voice.id.uuidString.lowercased())
                let ready = manager.installed && ClonedVoice.Store().ready(voice.id)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        voiceImage(voice).id(manager.imageRevision)
                        Text(voice.name).font(.headline); Spacer()
                        if selected == local.id { Image(systemName: "checkmark.circle.fill") }
                        Button { preview(local) } label: { Image(systemName: previewing == local.id ? "stop.circle" : "play.circle").font(.title2) }
                            .frame(width: 44, height: 44).buttonStyle(.borderless)
                            .accessibilityLabel((previewing == local.id ? "Stop " : "Hør ") + voice.name).disabled(!ready)
                        Button(role: .destructive) { removing = voice } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }.buttonStyle(.borderless).accessibilityLabel("Slet " + voice.name)
                    }
                    if manager.installed && !ready { FadedDetailText("Stemmens lyddata mangler. Opret den igen fra en optagelse.") }
                    else if ready && !voice.previewApproved { FadedDetailText("Prøvestemme · hør den før du vælger den") }
                    if ready {
                        // Ærlig status for datastien til sangstudiet: kun stemmer
                        // med en gemt reference.wav kan vælges som sangstemme.
                        FadedDetailText(manager.hasSongReference(voice)
                            ? "Sangreference er gemt · stemmen kan vælges som sangstemme i Sangstudiet."
                            : "Ingen sangreference gemt · opret stemmen igen fra optagelsen for at kunne bruge den som sangstemme.")
                        HStack(spacing: 12) {
                            Button("Vælg billede til stemmen") { photoTarget = voice; showPhotoPicker = true }
                                .frame(minHeight: 44)
                            if manager.voiceImageData(voice) != nil {
                                Button("Fjern billede", role: .destructive) { manager.removeVoiceImage(voice) }
                                    .frame(minHeight: 44)
                            }
                        }
                        if manager.voiceImageData(voice) != nil {
                            FadedDetailText("Fjern billede sletter kun billedfilen. Stemmen og dens lyddata bevares.")
                        }
                    }
                    Button(selected == local.id ? "Valgt" : voice.previewApproved ? "Brug stemmen" : "Godkend og brug stemmen") {
                        manager.approve(voice)
                        if manager.voices.first(where: { $0.id == voice.id })?.previewApproved == true { choose(local.id) }
                    }.buttonStyle(.bordered).frame(minHeight: 44).disabled(!ready || selected == local.id)
                }
            }
            if let notice = manager.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            DisclosureGroup("Om stemmepakken") {
                Link("ChatterboxCoreML · kilde og model", destination: URL(string: "https://github.com/iliasaz/chatterbox-coreml")!).font(.footnote)
                if manager.progress == nil && (manager.installed || manager.partial) {
                    Button(manager.installed ? "Slet kun stemmepakken" : "Slet delvist hentet pakke", role: .destructive) { removeModel = true }
                        .frame(minHeight: 44)
                }
            }
        }.museRowSurface()
        .onAppear { manager.refresh() }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .task(id: photoItem) {
            guard let item = photoItem, let target = photoTarget else { return }
            defer { if photoItem == item { photoItem = nil; photoTarget = nil } }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw ClonedVoice.Failure.recording }
                guard photoItem == item, photoTarget?.id == target.id else { return }
                manager.setVoiceImage(target, data: data)
            } catch { if photoItem == item { manager.notice = "Billedet kunne ikke åbnes. Prøv et andet billede." } }
        }
        .confirmationDialog("Slet \(removing?.name ?? "stemmen") fra telefonen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { voice in
            Button("Slet stemmen", role: .destructive) { stop(); manager.remove(voice); removing = nil }
        } message: { _ in
            Text("Stemmens lyddata, en gemt sangreference og et stemmebillede slettes fra telefonen. Hvis stemmen er valgt i en chat, skal du vælge en anden bagefter.")
        }
        .confirmationDialog("Slet modelpakken? Dine navngivne stemmer bevares.", isPresented: $removeModel, titleVisibility: .visible) {
            Button("Slet modelpakken", role: .destructive) { stop(); Task { await manager.removeModel() } }
        }
    }

    /// Stemmebillede fra managerens fil i stemmens mappe; pladsholder uden billede.
    /// Kalderen sætter .id(manager.imageRevision), så billedet tegnes igen,
    /// når det skiftes, selv om stemmelisten er uændret.
    @ViewBuilder private func voiceImage(_ voice: ClonedVoice.Voice) -> some View {
        if let data = manager.voiceImageData(voice), let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: 44, height: 44).clipShape(Circle())
                .accessibilityLabel("Billede til " + voice.name)
        } else {
            Image(systemName: "person.crop.circle")
                .font(.title).frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
    }
}

@MainActor struct VoiceCloneCreationView: View {
    var language = "da-DK"
    var useVoice: ((String) -> String?)? = nil
    var destinationName = "chatten"
    var rate: Double = 1
    @StateObject private var sample = ChristelPlayer()
    @State private var removeSample = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @Environment(\.dynamicTypeSize) private var textSize
    private struct ImportedAudio {
        let copy: URL
        let filename: String
    }
    @StateObject private var recorder = ClonedVoiceRecorder()
    @StateObject private var preview = RecordingPreview()
    @State private var draft = ClonedVoice.Draft()
    @State private var imported: ImportedAudio?
    @State private var trimmed: ImportedAudio?
    @State private var trimStart = 0.0
    @State private var trimEnd = 0.0
    @State private var trimming = false
    @State private var trimTask: Task<Void, Never>?
    @State private var quality: ClonedVoice.Quality?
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

    /// Et trimmet uddrag (ægte ny lydfil fra WorkbenchAudio.excerpt) går forud
    /// for den utrimmede optagelse/fil; ellers er referencen som før.
    private var reference: URL? { recorder.recording ? nil : (trimmed?.copy ?? imported?.copy ?? recorder.url) }
    private var trimLength: Double { max(0, trimEnd - trimStart) }
    private var trimIsFullRange: Bool {
        guard let duration else { return true }
        return trimStart <= 0.05 && trimEnd >= duration - 0.05
    }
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
                        createdVoice(made)
                    } else {
                        referenceCard
                        nameField
                        if let notice { Text(notice).foregroundStyle(palette.coralText).textSelection(.enabled) }
                        if busy {
                            ProgressView("Opretter stemmen lokalt… Første gang kan det tage lidt tid.")
                            Button("Stop") { operation?.cancel() }.frame(minHeight: 44)
                        } else {
                            if let blocked, reference != nil {
                                Label(blocked, systemImage: "info.circle").font(.subheadline)
                                    .foregroundStyle(palette.secondary)
                                    .accessibilityIdentifier("voice.create.help")
                            }
                            if reference != nil {
                                FadedPrimaryButton("Opret prøvestemmen", icon: "waveform.path") { create() }
                                    .disabled(blocked != nil)
                                    .accessibilityIdentifier("voice.create.submit")
                            }
                        }
                    }
                }
                .foregroundStyle(palette.text).padding(FadedSpacing.edge)
                .frame(maxWidth: 620).frame(maxWidth: .infinity)
                .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.2), value: recorder.recording)
                .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.2), value: made?.id)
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
                guard let url = reference else { inspected = nil; duration = nil; quality = nil; return }
                let length = try? await AVURLAsset(url: url).load(.duration)
                guard !Task.isCancelled, url == reference else { return }
                if let seconds = length?.seconds, seconds.isFinite, seconds > 0 { duration = seconds }
                else { duration = nil }
                inspected = url
                // Ny reference starter utrimmet: hele filen er valgt.
                trimStart = 0; trimEnd = duration ?? 0
                // Kvalitet måles på selve filen; kan den ikke måles, vises intet tal.
                quality = nil
                if duration != nil, let measured = try? await ClonedVoice.Quality.measure(url),
                   !Task.isCancelled, url == reference {
                    quality = measured
                }
            }
            .onChange(of: recorder.recording) { _, recording in
                if recording { clearImported(); clearTrimmed(); suggestName(nil) }
            }
            .onChange(of: phase) { _, next in
                if next != .active { preview.stop(); sample.stop() }
                if next == .background { recorder.stop() }
            }
            .onDisappear {
                leaving = true
                preview.stop(); sample.stop()
                operation?.cancel(); trimTask?.cancel()
                if !busy { clearReference() }
            }
        }
    }

    private func createdVoice(_ voice: ClonedVoice.Voice) -> some View {
        let local = DownloadedAgentVoice(code: "clone." + voice.id.uuidString.lowercased())
        let playing = sample.playing || sample.loading
        let locale = language.hasPrefix("en") ? "en-US" : "da-DK"
        let line = LocalSpeechVoice.previewSentence(language: locale)
        return VStack(alignment: .leading, spacing: FadedSpacing.l) {
            Label("Prøven er gemt på iPhone", systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(palette.green)
            MusicPictureButton(title: playing ? "Stop prøven" : "Hør " + voice.name,
                               art: .headphones, symbol: playing ? "stop.circle" : "play.circle", height: 170) {
                notice = nil
                if playing { sample.stop() }
                else { sample.playDownloaded(text: line, voice: local, agentID: nil, language: locale, rate: rate) }
            }.accessibilityIdentifier("voice.create.listen")
            if sample.loading { ProgressView("Gør stemmen klar på iPhone…") }
            Text("“\(line)”").font(.body.italic()).foregroundStyle(palette.secondary)
            if let message = notice ?? sample.notice { Text(message).foregroundStyle(palette.coralText) }
            if let useVoice {
                FadedPrimaryButton("Brug stemmen til " + destinationName, icon: "checkmark.circle") {
                    sample.stop()
                    let manager = ClonedVoiceManager.shared
                    guard manager.installed, ClonedVoice.Store().ready(voice.id) else {
                        notice = "Stemmen er ikke længere klar. Tjek stemmelisten."; return
                    }
                    manager.approve(voice)
                    guard manager.voices.contains(where: { $0.id == voice.id && $0.previewApproved }) else {
                        notice = manager.notice ?? "Kunne ikke gemme valget."; return
                    }
                    if let message = useVoice(local.id) { notice = message } else { dismiss() }
                }.accessibilityIdentifier("voice.create.use")
            }
            FadedSecondaryButton("Tilbage til stemmerne", icon: "waveform") { dismiss() }
            Button("Slet prøven", systemImage: "trash", role: .destructive) {
                sample.stop(); removeSample = true
            }.frame(minHeight: 44)
            .confirmationDialog("Slet \(voice.name) fra telefonen?", isPresented: $removeSample, titleVisibility: .visible) {
                Button("Slet prøven", role: .destructive) {
                    let manager = ClonedVoiceManager.shared
                    manager.remove(voice)
                    if manager.voices.contains(where: { $0.id == voice.id }) {
                        notice = manager.notice ?? "Stemmen kunne ikke slettes."
                    } else { dismiss() }
                }
            }
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            Text("Navn på stemmen").font(.headline)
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
        }
    }

    private var referenceCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                Label("På din iPhone", systemImage: "iphone").font(.headline)
                if recorder.recording {
                    Text("Tal i dit normale tempo. Fortæl fx om din dag, eller læs højt herfra.")
                    Text("I dag står jeg ved vinduet og ser skyerne glide forbi. Lidt længere nede ad vejen står en cykel. Hvem mon har stillet den der? Jeg tager en jakke på og går en lille tur. Luften er frisk, og fra haven kan jeg høre fuglene synge.")
                        .font(.body).foregroundStyle(palette.secondary)
                    ProgressView(value: min(1, recorder.seconds / 30))
                    Text("\(Int(recorder.seconds)) af 30 sekunder").monospacedDigit()
                    FadedSecondaryButton("Stop optagelsen", icon: "stop.circle") { recorder.stop() }
                } else if recorder.waiting {
                    ProgressView("Venter på mikrofonen…")
                } else {
                    if let reference {
                        Divider()
                        Label {
                            Text(verbatim: trimmed?.filename ?? imported?.filename ?? "Mikrofonoptagelse")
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
                        if let quality { qualityView(quality) }
                        if let duration, duration >= 2, reference == inspected { trimControls(duration: duration, reference: reference) }
                        Button(imported == nil ? "Slet optagelse" : "Fjern lydkopi", systemImage: "trash", role: .destructive) {
                            clearReference(); suggestName(nil); notice = nil
                        }.frame(minHeight: 44)
                        FadedDetailText(imported == nil
                            ? "Optagelsen slettes, når du erstatter den, opretter stemmen eller lukker."
                            : "Kun den midlertidige kopi fjernes. Originalen bevares i Filer.")
                        Divider()
                    }
                    FadedDetailText("Tal tydeligt uden musik i 25–30 sekunder. Brug kun din egen stemme eller en stemme, du har fået lov at bruge.")
                    let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                    layout {
                        MusicPictureButton(title: reference == nil ? "Optag" : "Optag igen", art: .mic, symbol: "mic") {
                            preview.stop(); naming = false; notice = nil; recorder.start()
                        }.accessibilityIdentifier("voice.create.record")
                        MusicPictureButton(title: reference == nil ? "Vælg lydfil" : "Skift lydfil", art: .turntable, symbol: "folder") {
                            preview.stop(); naming = false; choosing = true
                        }.accessibilityIdentifier("voice.create.import")
                    }
                    FadedDetailText("Lydfil · 10–60 sekunder · højst 20 MB")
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

    private func clearTrimmed() {
        trimTask?.cancel(); trimTask = nil; trimming = false
        if let trimmed { try? FileManager.default.removeItem(at: trimmed.copy) }
        trimmed = nil
    }

    private func clearReference() {
        preview.stop()
        recorder.clear()
        clearImported()
        clearTrimmed()
        duration = nil
        inspected = nil
        quality = nil
    }

    /// Enkel, ægte kvalitetsvurdering af selve lydfilen (se ClonedVoice.Quality):
    /// kun stilhed og klipning, målt — ikke gættet.
    private func qualityView(_ quality: ClonedVoice.Quality) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(quality.verdict,
                  systemImage: quality.clips || quality.tooSilent ? "exclamationmark.triangle" : "checkmark.circle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(quality.clips || quality.tooSilent ? palette.coralText : palette.green)
            Text(quality.detail + " · målt på selve lydfilen")
                .font(.caption).foregroundStyle(palette.secondary)
        }.accessibilityIdentifier("voice.create.quality")
    }

    /// Trim med start/slut i sekunder. "Brug uddraget" laver en ægte ny lydfil
    /// med WorkbenchAudio.excerpt (samme funktion, som Musikværkstedet bruger);
    /// den oprindelige optagelse/fil ændres ikke. Forhåndslyt spiller fra
    /// startpunktet med den eksisterende RecordingPreview.play(from:).
    @ViewBuilder private func trimControls(duration: Double, reference: URL) -> some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            Divider()
            Text("Trim optagelsen").font(.headline)
            HStack(spacing: 8) {
                Text("Start").frame(width: 36, alignment: .leading)
                Slider(value: $trimStart, in: 0...duration, step: 0.1)
                    .onChange(of: trimStart) { _, value in
                        if value > trimEnd - 1 { trimStart = max(0, trimEnd - 1) }
                    }
                Text("\(trimStart.formatted(.number.precision(.fractionLength(1)))) sek.")
                    .monospacedDigit().font(.subheadline).frame(width: 64, alignment: .trailing)
            }.accessibilityIdentifier("voice.create.trim.start")
            HStack(spacing: 8) {
                Text("Slut").frame(width: 36, alignment: .leading)
                Slider(value: $trimEnd, in: 0...duration, step: 0.1)
                    .onChange(of: trimEnd) { _, value in
                        if value < trimStart + 1 { trimEnd = min(duration, trimStart + 1) }
                    }
                Text("\(trimEnd.formatted(.number.precision(.fractionLength(1)))) sek.")
                    .monospacedDigit().font(.subheadline).frame(width: 64, alignment: .trailing)
            }.accessibilityIdentifier("voice.create.trim.end")
            Text("Uddrag: \(trimLength.formatted(.number.precision(.fractionLength(1)))) sekunder · uddraget skal være 10–60 sekunder for at oprette stemmen.")
                .font(.caption).foregroundStyle(palette.secondary)
            FadedSecondaryButton(preview.playing ? "Stop afspilning" : "Hør fra startpunktet",
                                 icon: preview.playing ? "stop.circle" : "play.circle") {
                if preview.playing { preview.stop() }
                else {
                    naming = false; notice = nil
                    do { try preview.play(reference, from: trimStart) }
                    catch { notice = "Lydfilen kunne ikke afspilles. Prøv en anden optagelse." }
                }
            }.accessibilityIdentifier("voice.create.trim.preview")
            if trimming {
                ProgressView("Laver uddraget…")
            } else {
                FadedSecondaryButton("Brug uddraget", icon: "scissors") { applyTrim(source: reference) }
                    .disabled(trimIsFullRange)
                    .accessibilityIdentifier("voice.create.trim.apply")
            }
            if trimmed != nil {
                Button("Fortryd trim — brug hele optagelsen") {
                    preview.stop(); clearTrimmed(); notice = nil
                }.frame(minHeight: 44)
                .accessibilityIdentifier("voice.create.trim.undo")
            }
            FadedDetailText("Trim ændrer kun kopien her. Din oprindelige fil eller optagelse ændres ikke.")
        }
    }

    private func applyTrim(source: URL) {
        guard !trimming, trimLength >= 1 else { return }
        preview.stop(); naming = false; notice = nil; trimming = true
        let start = trimStart, seconds = trimLength
        let baseName = imported?.filename ?? "Mikrofonoptagelse"
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("FadedAI-voice-trim-" + UUID().uuidString + ".wav")
        trimTask = Task {
            defer { trimming = false; trimTask = nil }
            do {
                _ = try await WorkbenchAudio.excerpt(source, start: start, seconds: seconds, to: output)
                guard !Task.isCancelled else { try? FileManager.default.removeItem(at: output); return }
                if let old = trimmed { try? FileManager.default.removeItem(at: old.copy) }
                trimmed = ImportedAudio(copy: output, filename: baseName + " · uddrag")
                notice = "Uddraget er klar. Hør det, før du opretter stemmen."
            } catch {
                try? FileManager.default.removeItem(at: output)
                if !Task.isCancelled { notice = "Uddraget kunne ikke laves. Hele optagelsen er bevaret." }
            }
        }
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
