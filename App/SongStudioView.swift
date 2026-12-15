import SwiftUI
import UniformTypeIdentifiers

@MainActor struct SongStudioView: View {
    let api: LiveAPI?
    let initial: SongDraft?
    @ObservedObject private var session = SongStudioSession.shared
    init(api: LiveAPI?, initial: SongDraft? = nil) {
        self.api = api
        self.initial = initial
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.fadedPalette) private var palette
    @ObservedObject private var library = MusicLibrary.shared
    @ObservedObject private var phone = PhoneSongStudio.shared
    private var onPhone: Bool { get { session.onPhone } nonmutating set { session.onPhone = newValue } }
    private var draft: SongDraft { get { session.draft } nonmutating set { session.draft = newValue } }
    private var previous: SongDraft? { get { session.previous } nonmutating set { session.previous = newValue } }
    private var catalog: SongStudioCatalog? { get { session.catalog } nonmutating set { session.catalog = newValue } }
    private var favoriteID: String { get { session.favoriteID } nonmutating set { session.favoriteID = newValue } }
    private var sourceName: String { get { session.sourceName } nonmutating set { session.sourceName = newValue } }
    private var voiceName: String { get { session.voiceName } nonmutating set { session.voiceName = newValue } }
    private var phoneMusicURL: URL? { get { session.phoneMusicURL } nonmutating set { session.phoneMusicURL = newValue } }
    private var phoneVoiceURL: URL? { get { session.phoneVoiceURL } nonmutating set { session.phoneVoiceURL = newValue } }
    private var phoneMusicName: String { get { session.phoneMusicName } nonmutating set { session.phoneMusicName = newValue } }
    private var phoneVoiceName: String { get { session.phoneVoiceName } nonmutating set { session.phoneVoiceName = newValue } }
    @State private var pendingSongRemoval: SongRemovalRequest?
    @State private var pendingModelRemoval: ModelRemoval?
    private enum ModelRemoval { case full, reference }
    @State private var picking = false
    @State private var pickingVoice = false
    @State private var pickingStyle = false
    @State private var suggestionCategory = SongPrompt.Category.genre
    @State private var showWorkbench = false
    @State private var contextVisible = false
    @State private var songPreview: (file: URL, id: UUID)?
    @State private var songPreviewFailure: URL?
    private var isSongPreviewing: Bool { songPreview != nil && songPreview?.id == workbench.playbackID }
    private enum InputField: Hashable { case title, prompt, lyrics }
    @FocusState private var focusedField: InputField?
    @ObservedObject private var workbench = MusicWorkbench.shared
    private var busy: Bool { get { session.busy } nonmutating set { session.busy = newValue } }
    private var notice: String? { get { session.notice } nonmutating set { session.notice = newValue } }
    private var task: Task<Void, Never>? { get { session.task } nonmutating set { session.task = newValue } }
    private var referenceSources: [AgentWebSources.Source] { get { session.referenceSources } nonmutating set { session.referenceSources = newValue } }
    private var currentProblem: String? {
        var value = draft
        if onPhone {
            value.source = phoneMusicURL.map { _ in Data([0]) }
            value.voice = phoneVoiceURL.map { _ in Data([0]) }
            value.styleReference = session.phoneStyleURL.map { _ in Data([0]) }
        } else {
            if value.source == nil, phoneMusicURL != nil { value.source = Data([0]) }
            if value.voice == nil, phoneVoiceURL != nil { value.voice = Data([0]) }
            if value.styleReference == nil, session.phoneStyleURL != nil { value.styleReference = Data([0]) }
        }
        if let problem = value.phoneReferenceProblem(sourceSeconds: session.phoneMusicSeconds) { return problem }
        return value.problem
    }
    private var musicReferenceName: String { phoneMusicURL != nil ? phoneMusicName : sourceName }
    private var voiceReferenceName: String { phoneVoiceURL != nil ? phoneVoiceName : voiceName }
    private var catalogRevision: Int { get { session.catalogRevision } nonmutating set { session.catalogRevision = newValue } }
    private var lastPCUpdate: Date? { session.lastPCUpdate }
    private var pcStatusUnavailable: Bool { get { session.pcStatusUnavailable } nonmutating set { session.pcStatusUnavailable = newValue } }
    private var currentPCJob: SongJob? { catalog?.jobs.first { $0.id == draft.id } }
    private var createTitle: String {
        if !onPhone, let pending = session.pendingPCSubmission {
            if api == nil { return "Forbind PC’en for at tjekke sangen" }
            if pending.checked && !pcStatusUnavailable {
                return pending.draft == nil ? "Gå til en ny sang" : "Send samme forsøg igen"
            }
            return "Tjek om PC’en modtog sangen"
        }
        if !onPhone, let job = currentPCJob, !job.finished, previous == draft {
            return "Opdatér status på sangen"
        }
        if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Giv sangen en titel" }
        if draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Beskriv din sang" }
        if draft.mode == .remix && phoneMusicURL == nil && draft.source == nil { return "Vælg lydfil til remix" }
        if onPhone && !phone.installed { return "Hent ACE-Step på iPhone" }
        if onPhone && needsPhoneReferences && !phone.referenceReady { return "Hent modeldele til lydreference" }
        if !onPhone && catalog?.ready != true { return "Opdatér PC-status" }
        if onPhone {
            return phoneVoiceURL == nil ? "Skab sang på iPhone" : "Lav 30 sekunders stemmeprøve"
        }
        if currentPCJob?.state == "failed" { return "Start et nyt forsøg på PC" }
        return draft.voice == nil && phoneVoiceURL == nil ? "Skab sang på PC" : "Lav kort stemmeprøve"
    }
    private var needsPhoneReferences: Bool {
        phoneMusicURL != nil || phoneVoiceURL != nil || session.phoneStyleURL != nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Musik, du selv er med til at skabe").font(.title2.bold())
                    Text("Lav en ny sang, brug en favorit som inspiration, eller giv en lydfil en ny stil. Originalen bliver bevaret.").foregroundStyle(.secondary)
                    projectCard
                    Button {
                        stopSongPreview()
                        focusedField = nil; showWorkbench = true
                    } label: {
                        Label(workbench.busy ? workbench.status : "YouTube, vokal og lydmix", systemImage: "waveform.path")
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    }.buttonStyle(.plain).fadedGlassSurface(radius: 18, interactive: true)
                    Picker("Skab sangen på", selection: $session.onPhone) {
                        Label("iPhone", systemImage: "iphone").tag(true)
                        Label("PC", systemImage: "desktopcomputer").tag(false)
                    }.pickerStyle(.segmented).disabled(busy || phone.busy || phone.referenceBusy)
                    if onPhone { DisclosureGroup("RAM og andre lokale AI-opgaver") { PhoneResourceStatusView() } }
                    if !onPhone { activePCSongs }
                    if onPhone {
                        Label("ACE-Step 1.5 · musik med vokal · uden PC efter hentning", systemImage: "iphone")
                        Text("Du kan skifte side i FadedAI, mens sangen skabes. Hold appen åben; iPhone kan stoppe arbejdet i baggrunden. Første klargøring kan tage ekstra tid. Start med 30 sekunder.").font(.caption).foregroundStyle(.secondary)
                        if !phone.installed {
                            FadedSecondaryButton("Hent ACE-Step · ca. 10 GB", icon: "arrow.down.circle") { phone.download() }.disabled(busy || phone.busy || phone.referenceBusy)
                            if !phone.busy && !phone.referenceBusy && phone.hasModelFolder {
                                Button("Ryd rester af sangmodellen", systemImage: "trash", role: .destructive) { pendingModelRemoval = .full }
                                    .frame(minHeight: 44).disabled(busy)
                            }
                            Text("ACE-Step 1.5 2B · MIT · iPhone-port af Yu Yao-Hsing. Modellen hentes én gang og fylder cirka 10 GB udpakket.").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button("Slet sangmodellen fra iPhone", systemImage: "trash", role: .destructive) { pendingModelRemoval = .full }.disabled(busy || phone.busy || phone.referenceBusy)
                            if phone.referenceBusy {
                                ProgressView(phone.deletingReferenceModel ? "Sletter modeldele…" : phone.referenceProgress)
                                if !phone.deletingReferenceModel {
                                    Button("Stop klargøring", systemImage: "stop.circle") { phone.cancelReferenceModel() }.frame(minHeight: 44)
                                }
                            } else if phone.referenceReady {
                                Label("Modeldele til lydreference er hentet", systemImage: "checkmark.circle")
                                Button("Slet modeldelene til lydreference", systemImage: "trash", role: .destructive) { pendingModelRemoval = .reference }.disabled(busy || phone.busy)
                            } else {
                                FadedSecondaryButton("Hent lydreference · ca. 380 MB", icon: "arrow.down.circle") { phone.downloadReferenceModel() }.disabled(busy || phone.busy)
                                Text("Bruges til remix og stemmeprøve. Klargøringen kræver ca. 1,5 GB ledig plads. Første prøve skal testes på iPhone.").font(.caption).foregroundStyle(.secondary)
                                Button("Slet delvist hentede modeldele", systemImage: "trash", role: .destructive) { pendingModelRemoval = .reference }.disabled(busy || phone.busy)
                            }
                        }
                        if phone.busy && !phone.showingSongStatus {
                            if let fraction = phone.downloadFraction {
                                VStack(alignment: .leading, spacing: 8) {
                                    ProgressView(value: fraction)
                                    Text(phone.progress).font(.subheadline)
                                    if !phone.downloadSize.isEmpty {
                                        Text(phone.downloadSize + " · \(Int(fraction * 100)) %")
                                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                }.accessibilityElement(children: .combine)
                            } else {
                                ProgressView(phone.deletingModel ? "Sletter sangmodellen…" : phone.progress)
                            }
                            if !phone.deletingModel {
                                Button(phone.downloadFraction == nil ? "Stop forsøget" : "Stop hentning", systemImage: "stop.circle") { phone.cancel() }.frame(minHeight: 44)
                            }
                        }
                        if !phone.showingSongStatus, let notice = phone.notice { Text(notice).foregroundStyle(.secondary) }
                    } else if api == nil {
                        Label("Forbind PC’en for at skabe musik. Dine færdige sange kan afspilles uden PC.", systemImage: "desktopcomputer")
                    } else if catalog?.ready != true {
                        Label("Musikmotoren skal være klar på PC’en. Din beskrivelse kan skrives imens.", systemImage: "music.note")
                    }
                    FadedCard {
                        VStack(alignment: .leading, spacing: 14) {
                            songInputs.disabled(busy || phone.busy || phone.referenceBusy)
                            if !onPhone, currentPCJob?.state == "failed", let job = currentPCJob {
                                Label(job.progressTitle, systemImage: "exclamationmark.circle").font(.headline)
                                Text(job.notice).foregroundStyle(palette.text).textSelection(.enabled)
                                Text("Et nyt forsøg opretter en ny sangopgave. Din beskrivelse og lydreference er bevaret.")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else if !busy, let notice { Text(notice).foregroundStyle(.secondary) }
                            if let problem = currentProblem {
                                Label(problem, systemImage: "info.circle").font(.subheadline).foregroundStyle(palette.text)
                            }
                            if onPhone && needsPhoneReferences && !phone.referenceReady {
                                Text("Hent først modeldelene til lydreference ovenfor.").font(.caption).foregroundStyle(.secondary)
                            }
                            FadedPrimaryButton(createTitle, icon: "music.note") { create() }
                                .disabled(busy || phone.busy || phone.referenceBusy)
                        }
                    }
                    let jobs = phone.songs + (catalog?.jobs ?? [])
                    if !jobs.isEmpty {
                        Text("Dine sange og forsøg").font(.title3.bold())
                        ForEach(jobs.filter { $0.state != "removed" && (onPhone || $0.finished) }) { job in
                            FadedCard {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(job.title).font(.headline)
                                    Text(job.notice).font(.subheadline).foregroundStyle(.secondary)
                                    if job.state == "completed" {
                                        Button("Ret i chat", systemImage: "pencil") {
                                            stopSongPreview()
                                            session.chooseRevision(job)
                                        }
                                            .frame(minHeight: 44)
                                        if let version = SongVersion.Store().read(job.id) {
                                            Text("Ny version · " + version.instruction).font(.caption).foregroundStyle(.secondary)
                                        }
                                        completedSongActions(job)
                                    }
                                    Button("Slet sang og forsøg", systemImage: "trash", role: .destructive) { requestRemoval(job) }.frame(minHeight: 44)
                                }.disabled(busy || phone.busy || phone.referenceBusy)
                            }
                        }
                    }
                }.padding()
            }.background { MusicBackdrop() }.navigationTitle("Sangstudie")
                .safeAreaInset(edge: .top, spacing: 0) { if focusedField == nil { songStatus } }
                .confirmationDialog("Slet sang og forsøg?", isPresented: Binding(
                    get: { pendingSongRemoval != nil }, set: { if !$0 { pendingSongRemoval = nil } }),
                    titleVisibility: .visible, presenting: pendingSongRemoval) { request in
                    Button(request.computer == nil ? "Slet på iPhone" : "Slet på PC og iPhone", role: .destructive) {
                        remove(request)
                    }.disabled(busy || phone.busy || phone.referenceBusy)
                } message: { request in
                    Text("»\(request.job.title)« fjernes fra bibliotek, favoritter, playlister og kø. Forsøget, lydfilen, omslaget og den gemte remixreference slettes. Originaler i Filer og dine eksporter bevares." +
                         (request.computer == nil ? "" : " PC’en kan fortsætte et igangværende forsøg."))
                }
                .confirmationDialog("Slet modeldata på iPhone?", isPresented: Binding(
                    get: { pendingModelRemoval != nil }, set: { if !$0 { pendingModelRemoval = nil } }),
                    titleVisibility: .visible, presenting: pendingModelRemoval) { selection in
                    Button(selection == .full ? "Slet ACE-Step og modeldele" : "Slet kun modeldele til lydreference",
                           role: .destructive) {
                        guard !busy && !phone.busy && !phone.referenceBusy else { return }
                        if selection == .full { phone.removeModel() } else { phone.removeReferenceModel() }
                    }.disabled(busy || phone.busy || phone.referenceBusy)
                } message: { selection in
                    Text(selection == .full
                         ? "Sletter ACE-Step, modeldele til lydreference og delvise hentninger. Dine sange bevares. Modellen kan hentes igen."
                         : "Fjerner modeldele til lydreference. ACE-Step og dine sange bevares. Du kan hente delene igen.")
                }
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Opdatér", systemImage: "arrow.clockwise") { refresh() }.disabled(busy) }
                }
                .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { result in
                    switch result { case .success(let url):
                        importAudio(url, voice: pickingVoice, style: pickingStyle)
                    case .failure: notice = "Lydfilen kunne ikke vælges." }
                }
                .sheet(isPresented: $session.showRevision) { SongRevisionChat(api: api) }
                .sheet(isPresented: $showWorkbench) { MusicWorkbenchView(onPhone: onPhone) }
                .onChange(of: draft.instrumental) { _, value in
                    if value { draft.voice = nil; voiceName = ""; session.clearPhoneVoice() }
                }
                .onChange(of: draft.mode) { _, value in
                    if value == .new { draft.source = nil; sourceName = ""; session.clearPhoneMusic() }
                    if value != .remix { session.clearStyleReference() }
                    if value == .remix, draft.keepsOriginalLyrics, let original = session.originalLyrics { draft.lyrics = original }
                }
                .onChange(of: draft.lyricsChoice) { old, value in
                    guard draft.mode == .remix else { return }
                    if old != .new, value == .new { session.originalLyrics = draft.lyrics; draft.lyrics = "" }
                    else if value != .new { draft.lyrics = session.originalLyrics ?? "" }
                }
                .onChange(of: onPhone) { _, value in
                    if (value && phoneVoiceURL != nil) || (!value && draft.voice != nil) { draft.seconds = 30 }
                    if !value { refresh() }
                }
                .task {
                    if let initial, session.appliedInitialID != initial.id, !busy, !phone.busy {
                        session.clearPhoneMusic(); session.clearPhoneVoice(); session.clearStyleReference()
                        draft = initial; previous = nil; session.appliedInitialID = initial.id
                    }
                    session.connectCatalog(api)
                    refresh(); await phone.refreshReferenceModel()
                }
                .onChange(of: api?.queueTargetID) { session.connectCatalog(api); refresh() }
                .onChange(of: busy) { _, value in
                    if !value, session.connectionID != api?.queueTargetID { session.connectCatalog(api); refresh() }
                }
                .task(id: onPhone) { await refreshActivePCSongs() }
                .onAppear { contextVisible = true; AssistantContextStore.shared.publish(session.assistantContext) }
                .onDisappear { contextVisible = false; stopSongPreview() }
                .onChange(of: phase) { _, value in
                    if value == .background { stopSongPreview() }
                }
                .onChange(of: session.assistantContext) { _, value in
                    if contextVisible { AssistantContextStore.shared.publish(value, refreshing: true) }
                }
                // Work is owned by the session and PhoneSongStudio, not this view.
        }
    }

    @ViewBuilder private func completedSongActions(_ job: SongJob) -> some View {
        let file = SongLibrary().localURL(SongLibrary.trackID(job.id))
        if let file {
            let playing = isSongPreviewing && songPreview?.file == file
            FadedSecondaryButton(playing ? "Stop prøve" : "Forhåndslyt", icon: playing ? "stop.fill" : "headphones") {
                audition(file)
            }
            .accessibilityHint(playing ? "Stopper lydprøven" : "Afspiller op til 30 sekunder")
            .disabled(workbench.busy)
            if songPreviewFailure == file {
                FadedDetailText("Lydprøven kunne ikke afspilles. Tryk Forhåndslyt igen.")
            }
            if let original = SongLibrary().remixOriginalURL(for: job.id) {
                SongRemixReview(original: original, result: file, seconds: job.seconds,
                                playing: isSongPreviewing ? songPreview?.file : nil, stop: stopSongPreview) { playOriginal in
                    compareRemix(original: original, result: file, seconds: job.seconds, playOriginal: playOriginal)
                }.disabled(workbench.busy)
            }
            ViewThatFits(in: .horizontal) {
                HStack { songLibraryActions(job, file: file) }
                VStack(alignment: .leading) { songLibraryActions(job, file: file) }
            }
            .buttonStyle(.bordered)
        } else if !phone.songs.contains(where: { $0.id == job.id }) {
            if let api, api.queueTargetID == session.connectionID {
                FadedSecondaryButton("Hent til Musik", icon: "arrow.down.circle") { download(job) }
            } else {
                FadedDetailText("Forbind PC’en for at hente og forhåndslytte sangen.")
            }
        }
    }

    @ViewBuilder private func songLibraryActions(_ job: SongJob, file: URL) -> some View {
        Button("Mix", systemImage: "slider.horizontal.3") {
            stopSongPreview()
            workbench.importFile(file, title: job.title)
            showWorkbench = true
        }.frame(minHeight: 44).disabled(workbench.busy)
        ShareLink(item: file) {
            Label("Del lydfil", systemImage: "square.and.arrow.up")
        }.frame(minHeight: 44)
        Button("Afspil", systemImage: "play.fill") {
            stopSongPreview()
            MusicPlayer.shared.play(.init(id: SongLibrary.trackID(job.id), title: job.title,
                                          artist: "Skabt i FadedAI", duration: job.seconds))
        }.frame(minHeight: 44)
    }

    private func audition(_ file: URL, maximumSeconds: Double? = 30) {
        if isSongPreviewing, songPreview?.file == file {
            stopSongPreview()
            return
        }
        if let id = workbench.preview(file, maximumSeconds: maximumSeconds, togglesCurrent: false) {
            songPreview = (file, id)
            songPreviewFailure = nil
        } else {
            songPreviewFailure = file
        }
    }

    private func stopSongPreview() {
        if let songPreview { workbench.stopPlayback(ifCurrent: songPreview.id) }
        songPreview = nil
    }

    private func compareRemix(original: URL, result: URL, seconds: Double, playOriginal: Bool) {
        let file = playOriginal ? original : result
        if let id = workbench.compare(original: original, version: result, seconds: seconds, playOriginal: playOriginal) {
            songPreview = (file, id)
            songPreviewFailure = nil
        } else {
            songPreviewFailure = result
        }
    }

    @ViewBuilder private var songStatus: some View {
        if busy {
            statusBanner(title: notice ?? "Gør klar…", spinning: true, action: {
                Button(session.pendingPCSubmission == nil ? "Stop" : "Stop ventetid") { task?.cancel() }
            })
        } else if phone.busy {
            let title = phone.notice ?? (phone.deletingModel ? "Sletter sangmodellen…" : phone.progress)
            statusBanner(title: title, detail: phone.showingSongStatus
                ? "På iPhone · hold appen åben" : phone.downloadSize,
                spinning: true, action: {
                    if !phone.deletingModel { Button("Stop") { phone.cancel() } }
                })
        } else if phone.referenceBusy {
            statusBanner(title: phone.deletingReferenceModel ? "Sletter modeldele…" : phone.referenceProgress,
                detail: "Lydreference på iPhone", spinning: true, action: {
                    if !phone.deletingReferenceModel { Button("Stop") { phone.cancelReferenceModel() } }
                })
        } else if !onPhone, let pending = session.pendingPCSubmission {
            let missing = pending.checked && !pcStatusUnavailable
            let title = pending.lookupUnavailable ? "Opdatér PC-delen for at tjekke sangjobbet"
                : missing ? "Forsøget vises endnu ikke på PC’en" : "PC’en har endnu ikke bekræftet sangen"
            statusBanner(title: title,
                detail: pending.receipt.title + (pending.draft == nil
                    ? " · Jobnummer gemt på iPhone." : " · Kladden er bevaret."), icon: "wifi.exclamationmark", action: {
                    Button("Tjek status") { refresh() }.disabled(api?.queueTargetID != pending.targetID)
                })
        } else if !onPhone, let job = currentPCJob {
            let stale = !job.finished && (pcStatusUnavailable || api == nil)
            statusBanner(title: stale ? "Mangler nyt svar fra PC’en" : job.progressTitle,
                detail: stale ? "Senest set: " + job.progressTitle : job.title,
                icon: job.state == "completed" ? "checkmark.circle" : "exclamationmark.circle",
                spinning: !stale && !job.finished, action: {
                    if stale { Button("Tjek status") { refresh() }.disabled(api == nil) }
                })
        } else if onPhone, phone.showingSongStatus, let message = phone.notice {
            statusBanner(title: message, icon: phone.songs.contains { $0.id == draft.id } ? "checkmark.circle" : "info.circle") {
                EmptyView()
            }
        }
    }

    private func statusBanner<Action: View>(title: String, detail: String? = nil, icon: String = "waveform",
                                            spinning: Bool = false, @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if spinning { ProgressView().accessibilityHidden(true) }
            else { Image(systemName: icon).foregroundStyle(palette.cyan).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.bold()).accessibilityAddTraits(.updatesFrequently)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            action().font(.subheadline).frame(minHeight: 44)
        }.padding(.horizontal, 12).padding(.vertical, 6)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .padding(.horizontal, 16).padding(.bottom, 4)
    }

    private var projectCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                Label(draft.title.isEmpty ? "Dit musikprojekt" : draft.title, systemImage: "square.stack.3d.up").font(.headline)
                Text(draft.mode.title + " · " + (onPhone ? "På iPhone" : "På PC")).font(.caption).foregroundStyle(palette.secondary)
                projectAsset("Sang A · grundlag", name: musicReferenceName, url: phoneMusicURL)
                if draft.mode == .remix { projectAsset("Sang B · stil", name: session.phoneStyleName, url: session.phoneStyleURL) }
                if !draft.instrumental { projectAsset("Din stemmereference", name: voiceReferenceName, url: phoneVoiceURL) }
                if let original = phoneMusicURL {
                    FadedSecondaryButton("Åbn original, vokal og instrumenter", icon: "slider.horizontal.3") {
                        stopSongPreview()
                        if workbench.importedSourceURL != original || workbench.source == nil {
                            workbench.importFile(original, title: musicReferenceName.isEmpty ? "Sang A" : musicReferenceName)
                        }
                        showWorkbench = true
                    }.disabled(workbench.busy)
                    if let savedOriginal = SongLibrary().remixOriginalURL(for: draft.id),
                       let result = SongLibrary().localURL(SongLibrary.trackID(draft.id)),
                       let finished = SongLibrary().storedJob(SongLibrary.trackID(draft.id)) {
                        SongRemixReview(original: savedOriginal, result: result, seconds: finished.seconds,
                                        playing: isSongPreviewing ? songPreview?.file : nil, stop: stopSongPreview) { playOriginal in
                            compareRemix(original: savedOriginal, result: result, seconds: finished.seconds, playOriginal: playOriginal)
                        }.disabled(workbench.busy)
                    }
                }
                if isSongPreviewing { Button("Stop projektets lyd", systemImage: "stop.circle", action: stopSongPreview).frame(minHeight: 44) }
                if let message = workbench.notice { Text(message).font(.caption).foregroundStyle(palette.secondary) }
            }
        }
    }

    private func projectAsset(_ title: String, name: String, url: URL?) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(name.isEmpty ? "Ingen valgt" : name).font(.caption).foregroundStyle(palette.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if let url {
                let playing = isSongPreviewing && songPreview?.file == url
                Button { audition(url, maximumSeconds: nil) } label: {
                    Image(systemName: playing ? "stop.fill" : "play.fill").frame(width: 44, height: 44)
                }.accessibilityLabel((playing ? "Stop " : "Afspil ") + title)
            }
        }
    }
    @ViewBuilder private var songInputs: some View {
        Picker("Hvad vil du lave?", selection: $session.draft.mode) {
            ForEach(SongMode.allCases) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented)
        songTextField("Sangens titel", placeholder: "Sangens titel",
                      text: $session.draft.title, field: .title, lines: 1...1)
        songTextField("Musikkens stil", placeholder: "Fx mørk house, varm vokal og et stort omkvæd",
                      text: $session.draft.prompt, field: .prompt, lines: 3...7)
        styleSuggestions
        Toggle("Giv min beskrivelse flere musikdetaljer", isOn: $session.draft.enhancePrompt)
        if draft.enhancePrompt && !draft.prompt.isEmpty {
            DisclosureGroup("Se beskrivelsen, motoren får") {
                Text(SongPrompt.expanded(draft.prompt, instrumental: draft.instrumental)).font(.caption).textSelection(.enabled)
            }
        }
        if !library.saved.favorites.isEmpty {
            Picker("Vælg fra favoritter", selection: $session.favoriteID) {
                Text("Ingen favorit valgt").tag("")
                ForEach(library.saved.favorites) { Text($0.title + " · " + $0.artist).tag($0.id) }
            }.onChange(of: favoriteID) { _, _ in chooseFavorite() }
        }
        if !draft.favorite.isEmpty {
            Text("Valgt favorit: " + draft.favorite).font(.caption).foregroundStyle(.secondary)
            Text(musicReferenceName.isEmpty
                ? "Kun navn og kunstner er valgt. Beskriv, hvad du kan lide ved musikken, eller tilføj en lydreference."
                : onPhone ? "Den lokale lydfil bruges som reference på iPhone." : "Op til tre minutter af lydfilen bruges som reference.").font(.caption).foregroundStyle(.secondary)
            Button(phoneMusicURL == nil ? "Find stilen i min favorit" : "Analysér lyden og foreslå stil", systemImage: "waveform") { suggest(style: true) }.frame(minHeight: 44)
            if !referenceSources.isEmpty {
                DisclosureGroup("Kilder til musikstilen") {
                    ForEach(referenceSources, id: \.url) { Link($0.title, destination: $0.url).font(.caption) }
                }
            }
        }
        if draft.mode != .new {
            let musicName = musicReferenceName
            Button(musicName.isEmpty ? "Vælg lydfil" : "Skift lydfil · " + musicName, systemImage: "waveform") {
                pickingVoice = false; pickingStyle = false; picking = true
            }.frame(minHeight: 44)
            Text("MP3, M4A/AAC, WAV, FLAC, AIFF eller CAF.")
                .font(.caption).foregroundStyle(.secondary)
            if draft.mode == .remix {
                Text("Vælg en lydfil, der varer mindst så længe som dit remix. De første tre minutter kan bruges.")
                    .font(.caption).foregroundStyle(.secondary)
                remixControls
            }
            if phoneMusicURL != nil || draft.source != nil {
                Button("Fjern musikreference", role: .destructive) {
                    session.clearPhoneMusic()
                }
            }
        }
        Toggle("Instrumental · uden sang", isOn: $session.draft.instrumental)
        if !draft.instrumental {
            Picker("Sangsprog", selection: $session.draft.language) {
                Text("Dansk").tag("da"); Text("Engelsk").tag("en")
            }
            if draft.mode == .remix {
                Picker("Sangtekst", selection: Binding(get: { draft.lyricsChoice ?? .original }, set: { draft.lyricsChoice = $0 })) {
                    ForEach(SongLyricsChoice.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                if draft.lyricsChoice != .new {
                    Toggle("Behold originalens indspillede vokal", isOn: Binding(
                        get: { draft.preserveRecordedVocal == true }, set: { draft.preserveRecordedVocal = $0 }))
                    if draft.keepsRecordedVocal {
                        Text("Vokalen isoleres og lægges over det nye instrumentale remix i samme tempo. Der tilføjes ingen rumklang. Adskillelsen kan efterlade lyd fra originalen.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !draft.keepsRecordedVocal {
            songTextField("Sangtekst",
                          placeholder: draft.keepsOriginalLyrics ? "Originalens sangtekst · indsæt og ret her" : "Tomt felt giver en ny sangtekst",
                          text: $session.draft.lyrics, field: .lyrics, lines: 4...12)
            if draft.keepsOriginalLyrics {
                Text("Ved dine egne FadedAI-sange genbruges den gemte tekst. Ved importerede sange kan du indsætte teksten eller forsøge at læse den fra lyden. Den nye vokal kan afvige fra originalens indspilning.").font(.caption).foregroundStyle(.secondary)
                Button("Find teksten i originalens lyd", systemImage: "text.magnifyingglass") { transcribeOriginalLyrics() }.frame(minHeight: 44)
            } else {
                Button("Skriv et nyt tekstforslag", systemImage: "pencil.and.sparkles") { suggest(style: false) }.frame(minHeight: 44)
            }
            DisclosureGroup("Prøv med din egen sangstemme") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Vælg en ren optagelse af dig selv. Det første forsøg er et kort omkvæd; resultatet er en stemmereference og kan afvige fra din rigtige stemme.").font(.subheadline)
                    let name = voiceReferenceName
                    Button(name.isEmpty ? "Vælg min egen optagelse" : "Skift optagelse · " + name, systemImage: "mic") {
                        pickingVoice = true; pickingStyle = false; picking = true
                    }.frame(minHeight: 44)
                    if phoneVoiceURL != nil || draft.voice != nil {
                        Button("Fjern stemmereference", role: .destructive) {
                            session.clearPhoneVoice()
                        }
                    }
                    Text("Din personlige iPhone-stemme til oplæsning bliver bevaret. Sangprøven bruger optagelsen, du vælger her.").font(.caption).foregroundStyle(.secondary)
                }
            }
            } else if phoneVoiceURL != nil || draft.voice != nil {
                Button("Fjern stemmereference for at beholde originalens vokal", role: .destructive) { session.clearPhoneVoice() }
            }
        }
        HStack {
            Text("Længde")
            Slider(value: $session.draft.seconds, in: 10...180, step: 10).disabled(phoneVoiceURL != nil || draft.voice != nil)
            Text("\(Int(draft.seconds)) sek.").font(.caption.monospacedDigit())
        }
    }

    private func songTextField(_ title: String, placeholder: String, text: Binding<String>,
                               field: InputField, lines: ClosedRange<Int>) -> some View {
        TextField(title, text: text, prompt: Text(placeholder).foregroundStyle(palette.secondary),
                  axis: field == .title ? .horizontal : .vertical)
            .focused($focusedField, equals: field)
            .textFieldStyle(.plain).foregroundStyle(palette.text).lineLimit(lines)
            .padding(12).frame(minHeight: 48)
            .fadedGlassSurface(radius: FadedRadius.small, tint: palette.raised,
                               border: focusedField == field ? palette.lime : palette.border)
    }

    private var styleSuggestions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Tilføj musikdetaljer", selection: $suggestionCategory) {
                ForEach(SongPrompt.Category.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SongPrompt.suggestions(for: draft.prompt, category: suggestionCategory)) { suggestion in
                        Button(suggestion.title, systemImage: "plus") {
                            let updated = SongPrompt.applying(suggestion, to: draft.prompt)
                            if updated == draft.prompt { notice = "Beskrivelsen er fuld. Forkort den for at tilføje flere detaljer." }
                            else { draft.prompt = updated }
                        }.buttonStyle(.bordered).frame(minHeight: 44)
                            .accessibilityHint("Tilføjer " + suggestion.text + " til din beskrivelse")
                    }
                }
            }
        }
    }

    private var remixControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hvor tæt skal remixet følge originalen?").font(.subheadline.weight(.semibold))
            Slider(value: Binding(get: { draft.effectiveCoverStrength }, set: { draft.coverStrength = $0 }), in: 0.25...1, step: 0.05)
                .accessibilityLabel("Lighed med originalen").accessibilityValue("\(Int(draft.effectiveCoverStrength * 100)) procent")
            HStack { Text("Mere frihed"); Spacer(); Text("Tæt på originalen") }.font(.caption).foregroundStyle(.secondary)
            Text("Styrer, hvor meget sangens opbygning styrer den nye version. Det er ikke en procentvis lydblanding.").font(.caption).foregroundStyle(.secondary)
            Button(session.phoneStyleName.isEmpty ? "Tilføj sang B som stilreference" : "Skift sang B · " + session.phoneStyleName, systemImage: "waveform.badge.plus") {
                pickingVoice = false; pickingStyle = true; picking = true
            }.frame(minHeight: 44)
            Text("Sang A giver grundlaget. Sang B giver inspiration til klang og produktion; din beskrivelse bestemmer den ønskede retning.").font(.caption).foregroundStyle(.secondary)
            if session.phoneStyleURL != nil || draft.styleReference != nil {
                Button("Fjern sang B", role: .destructive) { session.clearStyleReference() }.frame(minHeight: 44)
            }
        }
    }

    private var activePCSongs: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach((catalog?.jobs ?? []).filter { !$0.finished }) { job in
                FadedCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "waveform").foregroundStyle(palette.cyan)
                            Text(job.title).font(.headline)
                            Spacer()
                            if pcStatusUnavailable || api == nil {
                                Image(systemName: "wifi.exclamationmark").accessibilityLabel("Mangler nyt svar fra PC’en")
                            } else {
                                ProgressView().accessibilityLabel(job.progressTitle)
                            }
                        }
                        Text(pcStatusUnavailable || api == nil ? "Senest set: " + job.progressTitle : job.progressTitle)
                            .font(.subheadline.weight(.semibold))
                        HStack(spacing: 6) {
                            ForEach(0..<4) { step in
                                Capsule().fill(step <= job.progressStep ? palette.cyan : palette.border)
                                    .frame(height: 4)
                            }
                        }.accessibilityLabel("Trin \(min(4, job.progressStep + 1)) af 4. Ingen tidsprognose.")
                        Text(job.notice).font(.subheadline).foregroundStyle(palette.secondary)
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let elapsed = max(0, Int(context.date.timeIntervalSince1970 - job.created))
                            Text("Tid siden bestilling · \(elapsed / 60) min \(elapsed % 60) sek")
                                .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                        }
                        if pcStatusUnavailable || api == nil {
                            Label("Forbindelsen mangler. PC’en kan stadig arbejde på sangen.", systemImage: "wifi.exclamationmark")
                                .font(.caption).foregroundStyle(palette.secondary)
                        }
                        if let lastPCUpdate {
                            Text("Senest kontakt med PC · " + lastPCUpdate.formatted(date: .omitted, time: .standard))
                                .font(.caption).foregroundStyle(palette.secondary)
                        }
                        Button("Slet forsøg", systemImage: "trash", role: .destructive) { requestRemoval(job) }
                            .frame(minHeight: 44).disabled(busy)
                    }
                }
            }
        }
    }

    private func chooseFavorite() {
        referenceSources = []
        guard let track = library.saved.favorites.first(where: { $0.id == favoriteID }) else {
            draft.favorite = ""; draft.source = nil; sourceName = ""; session.clearPhoneMusic(); return
        }
        draft.favorite = String((track.title + " · " + track.artist).prefix(220))
        draft.source = nil; sourceName = ""; session.clearPhoneMusic()
        if draft.mode == .new { draft.mode = .inspiration }
        if let local = library.localURL(track) {
            importAudio(local, voice: false, name: track.title, originalLyrics: SongLibrary().storedJob(track.id)?.lyrics)
        }
    }
    private func transcribeOriginalLyrics() {
        guard !busy, !phone.busy, !phone.referenceBusy else { return }
        guard let source = phoneMusicURL else {
            notice = "Vælg originalens lydfil først."; pickingVoice = false; pickingStyle = false; picking = true; return
        }
        let language = draft.language
        guard !AgentWhisper.availableModels(for: language).isEmpty else {
            notice = "Hent først en offline-talemodel under Indstillinger → Stemmer. Du kan også indsætte sangteksten selv."; return
        }
        busy = true; notice = "Lytter efter sangteksten…"
        task = Task {
            defer { busy = false }
            do {
                let text = try await SongReferenceAudio.transcribeLyrics(source, language: language)
                try Task.checkCancellation()
                guard phoneMusicURL == source else { return }
                draft.lyrics = text
                notice = "Tekstforslaget er klar. Ret ord og omkvæd før remixet startes; sang kan være svær at genkende."
                focusedField = .lyrics
            } catch {
                notice = Task.isCancelled ? "Tekstgenkendelsen er stoppet. Din tekst er bevaret."
                    : "Sangteksten kunne ikke læses. Indsæt den selv, eller prøv en tydeligere vokaloptagelse."
            }
        }
    }
    private func suggest(style: Bool) {
        guard !SongTextAssistant.readyModels.isEmpty || (style && phoneMusicURL != nil) else { notice = "Vælg en klar telefonmodel for at få tekstforslag. Du kan også skrive selv."; return }
        busy = true; notice = nil
        let favorite = draft.favorite, prompt = draft.prompt
        task = Task {
            defer { busy = false }
            do {
                var evidence = ""
                if style, let reference = phoneMusicURL {
                    notice = "Måler tempo og niveau i lydreferencen…"
                    let measured = try await AssistantAudioAnalysis.read(reference)
                    evidence = measured.summary
                    referenceSources = []
                    if SongTextAssistant.readyModels.isEmpty { notice = evidence; return }
                } else if style {
                    let research = try await AgentInternetTools.research(query: favorite + " song music genre tempo instrumentation review", api: api)
                    try Task.checkCancellation()
                    referenceSources = research.sources
                    evidence = String(research.context.prefix(6_000))
                }
                let question = style
                    ? "Beskriv musikstilen i denne favorit på engelsk til en helt ny sang: " + favorite
                    : "Skriv en ny kort sangtekst på " + (draft.language == "en" ? "engelsk" : "dansk") + " til: " + prompt
                let rules = style
                    ? "Brug kilderne som data. BPM er et usikkert estimat; RMS er lydniveau, aldrig genre eller instrumenter. Bevar brugerens ønskede stil: " + String(prompt.prefix(400)) + ". Beskriv kun genre, tempo, instrumenter og stemning, som kilderne eller brugerens ønsker støtter. Ingen kunstnernavne eller kopieret tekst. Højst 900 tegn. Svar kun med musikbeskrivelsen. <kilder>" + evidence + "</kilder>"
                    : "Skriv en original tekst med et vers og et omkvæd mærket [Verse] og [Chorus]. Ingen forklaring. Brug aldrig sangtekster fra kendte sange. Højst 2.000 tegn."
                let text = try await SongTextAssistant.respond(question: question, rules: rules) { notice = $0 }
                try Task.checkCancellation()
                if style { draft.prompt = String(text.prefix(1_500)); notice = "Stilforslaget er klar. Ret gerne beskrivelsen før du laver sangen.\n" + String(evidence.prefix(600)) }
                else { draft.lyrics = String(text.prefix(6_000)) }
            } catch { if !Task.isCancelled { notice = "Forslaget kunne ikke laves. " + error.localizedDescription } }
        }
    }
    private func importAudio(_ url: URL, voice: Bool, style: Bool = false, name: String? = nil, originalLyrics: String? = nil) {
        guard !busy, !phone.busy, !phone.referenceBusy else { return }
        let toPhone = onPhone
        busy = true; notice = nil
        task = Task {
            defer { busy = false }
            do {
                notice = "Læser og klargør lydfilen…"
                // Keep one durable selection for both routes. Switching devices
                // must not drop it or revive a previous PC reference.
                let imported = try await SongReferenceAudio.importPhone(url, voice: voice || style)
                var accepted = false
                defer { if !accepted { SongReferenceAudio.discardPhoneCopy(imported.url) } }
                let data = toPhone ? nil : try await SongReferenceAudio.prepare(imported.url, seconds: voice || style ? 30 : 180)
                try Task.checkCancellation()
                let selectedName = name ?? url.lastPathComponent
                if style {
                    session.clearStyleReference()
                    session.phoneStyleURL = imported.url; session.phoneStyleName = selectedName
                    draft.styleReference = data
                } else if voice {
                    session.clearPhoneVoice()
                    phoneVoiceURL = imported.url; phoneVoiceName = selectedName; draft.seconds = 30
                    draft.voice = data; voiceName = selectedName
                } else {
                    session.clearPhoneMusic()
                    phoneMusicURL = imported.url; phoneMusicName = selectedName
                    session.phoneMusicSeconds = imported.seconds
                    draft.source = data; sourceName = selectedName
                    session.originalLyrics = originalLyrics
                    if draft.keepsOriginalLyrics { draft.lyrics = originalLyrics ?? "" }
                    if draft.mode == .remix && imported.seconds >= 10 {
                        draft.seconds = min(draft.seconds, imported.seconds.rounded(.down))
                    }
                }
                accepted = true
                notice = "Lydreferencen er klar · \(Int(imported.seconds)) sek. · " + (toPhone ? "iPhone" : "PC")
            } catch {
                if Task.isCancelled { notice = "Valg af lydfil blev stoppet. Den tidligere reference er bevaret." }
                else { AppDiagnostics.record(error); notice = SongAudioFailure.message(error, operation: .referenceImport) }
            }
        }
    }
    private func refresh(showReadiness: Bool = false) {
        guard !busy, !onPhone, let api else { return }
        catalogRevision &+= 1
        busy = true; notice = "Henter sangstatus fra PC’en…"
        task = Task {
            defer { busy = false }
            do {
                let updated = try await session.fetchPCCatalog(api, recheckUnavailable: true)
                try Task.checkCancellation()
                session.acceptPCCatalog(updated, from: api)
                if showReadiness {
                    notice = catalog?.ready == true
                        ? "Sangmotoren på PC’en er klar. Tryk Skab sang på PC for at starte."
                        : "PC’en svarer, men sangmotoren er ikke startet endnu. Start den via FadedAI-genvejen på PC’en."
                } else { notice = nil }
            }
            catch {
                if !Task.isCancelled { pcStatusUnavailable = true; notice = AppErrorPresentation(error).title }
                else { notice = "Statusopdateringen blev stoppet. Kladden er bevaret." }
            }
        }
    }
    /// The job continues on the PC if this view closes. Only poll while a PC
    /// job is active and this view is showing the PC; preserve the last known
    /// list during transient disconnections.
    private func refreshActivePCSongs() async {
        guard !onPhone, let api else { return }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(5)) }
            catch { return }
            guard !Task.isCancelled else { return }
            guard phase == .active else { continue }
            guard !busy, session.needsPCStatus else { continue }
            await session.pollPC(api)
        }
    }
    private func create() {
        guard !busy else { return }
        guard !phone.busy, !phone.referenceBusy else {
            notice = "Der kører allerede et arbejde med sangmodellen på iPhone. Vent, eller vælg iPhone og stop det først."; return
        }
        focusedField = nil
        if !onPhone, let pending = session.pendingPCSubmission {
            guard let api, api.queueTargetID == pending.targetID else {
                notice = "Forbind den PC, der modtog forsøget, for at tjekke sangen. Du kan vælge iPhone for en ny lokal sang."
                return
            }
            if !pending.checked || pcStatusUnavailable {
                refresh(); return
            }
            guard let input = pending.draft else { session.dismissUnreceivedSong(); return }
            busy = true
            catalogRevision &+= 1
            task = Task {
                defer { busy = false }
                await session.submitPCSong(input, to: api)
            }
            return
        }
        if !onPhone, let job = currentPCJob, !job.finished, previous == draft {
            refresh(); return
        }
        if let problem = currentProblem {
            notice = problem
            if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.title.count > 100 {
                focusedField = .title
            } else if draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.prompt.count > 1_500 {
                focusedField = .prompt
            } else if draft.lyrics.count > 6_000 || draft.keepsOriginalLyrics && !draft.keepsRecordedVocal && draft.lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                focusedField = .lyrics
            } else if draft.mode == .remix && phoneMusicURL == nil && draft.source == nil {
                pickingVoice = false; pickingStyle = false; picking = true
            }
            return
        }
        if onPhone {
            guard phone.installed else { phone.download(); return }
            if needsPhoneReferences && !phone.referenceReady {
                phone.downloadReferenceModel(); return
            }
        } else {
            guard api != nil else {
                notice = "PC’en er ikke forbundet. Forbind den via PC-status i appen, eller vælg iPhone ovenfor."; return
            }
            guard catalog?.ready == true else {
                notice = "Kontrollerer sangmotoren på PC’en…"
                refresh(showReadiness: true); return
            }
            if draft.mode == .remix && catalog?.remixControls != true {
                notice = "Opdatér FadedAI på PC’en for at bruge de nye remixvalg. Kladden er bevaret."; return
            }
            if draft.keepsRecordedVocal && catalog?.recordedVocalRemix != true {
                notice = "PC’en skal have den nye vokaladskillelse klar. Opdatér PC-delen, eller slå Behold originalens indspillede vokal fra."; return
            }
        }
        if onPhone && phone.songs.contains(where: { $0.id == draft.id }) {
            draft.id = UUID(); previous = nil
        }
        let toPhone = onPhone
        catalogRevision &+= 1
        busy = true; notice = "Gør sangen klar…"
        task = Task {
            defer { busy = false }
            do {
                if !toPhone { try await session.preparePCReferences() }
                if draft.shouldWriteLyrics {
                    notice = "Skriver en ny sangtekst på telefonen…"
                    let question = "Skriv en ny kort sangtekst på " + (draft.language == "en" ? "engelsk" : "dansk") + " til: " + draft.prompt
                    let text = try await SongTextAssistant.respond(question: question,
                        rules: "Skriv en original sangtekst med [Verse] og [Chorus]. Kun teksten, højst 2.000 tegn. Ingen kendte sangtekster.") { notice = $0 }
                    try Task.checkCancellation()
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        notice = "Tekstforslaget var tomt. Skriv selv en tekst eller vælg Instrumental."; return
                    }
                    draft.lyrics = String(text.prefix(6_000))
                }
                if toPhone {
                    if session.hasPendingPCJob(draft.id) || catalog?.jobs.contains(where: { $0.id == draft.id }) == true {
                        draft.id = UUID(); previous = nil
                    }
                    notice = nil
                    phone.create(draft, musicReference: phoneMusicURL, voiceReference: phoneVoiceURL, styleReference: session.phoneStyleURL); return
                }
                guard let api else {
                    notice = "Forbind PC’en, eller vælg iPhone for at skabe sangen på telefonen."; return
                }
                if session.hasPendingPCJob(draft.id) || draft.needsNewPCJob(previous: previous, knownJob: currentPCJob) {
                    draft.id = UUID()
                }
                previous = draft; let input = draft
                if input.mode == .remix, let original = input.source {
                    notice = "Gemmer musikreferencen til sammenligning…"
                    do { try await SongLibrary().preserveRemixOriginal(for: input.id, bytes: original) }
                    catch { if !Task.isCancelled { AppDiagnostics.record(error) } }
                }
                try Task.checkCancellation()
                await session.submitPCSong(input, to: api)
            } catch {
                if Task.isCancelled {
                    notice = "Klargøringen blev stoppet. Kladden er bevaret."
                } else {
                    AppDiagnostics.record(error)
                    let detail = (error as? SongTextPreparation.Failure)?.errorDescription ?? PhoneSongStudio.failureMessage(error)
                    notice = detail + " Kladden er bevaret."
                }
            }
        }
    }
    private func download(_ job: SongJob) {
        guard !busy, let api, api.queueTargetID == session.connectionID else { return }
        busy = true; notice = nil
        task = Task {
            defer { busy = false }
            do {
                let audio = try await api.songAudio(job.id)
                try Task.checkCancellation()
                var track = try await AssistantMediaCheck.saveSong(audio, job: job)
                // Cover art is optional: never lose a successfully saved song if rendering fails.
                track.artwork = try? SongCover.save(title: job.title, id: job.id)
                library.addGenerated(track); notice = "Sangen ligger nu i Mit bibliotek og kan afspilles uden PC."
            } catch { if !Task.isCancelled { notice = "Sangen kunne ikke gemmes. " + error.localizedDescription } }
        }
    }

    private func requestRemoval(_ job: SongJob) {
        let local = phone.songs.contains { $0.id == job.id }
        let target = local ? nil : api?.queueTargetID
        guard local || (target != nil && target == session.connectionID) else {
            notice = "Forbind den PC, der har sangen, før du sletter forsøget."
            return
        }
        pendingSongRemoval = SongRemovalRequest(job: job, computer: target)
    }

    private func remove(_ request: SongRemovalRequest) {
        guard !busy, !phone.busy, !phone.referenceBusy,
              request.stillMatches(local: phone.songs, remote: catalog?.jobs ?? [],
                                   connected: api?.queueTargetID == session.connectionID ? session.connectionID : nil)
        else { notice = "Sangen eller forbindelsen er ændret. Tjek forsøget igen før sletning."; return }
        let job = request.job
        if let songPreview, songPreview.file == SongLibrary().localURL(SongLibrary.trackID(job.id)) {
            stopSongPreview()
        }
        if request.computer == nil { phone.remove(job); return }
        guard !busy, let api, api.queueTargetID == session.connectionID else { return }
        catalogRevision &+= 1
        busy = true; notice = nil
        task = Task {
            defer { busy = false }
            do {
                try Task.checkCancellation()
                guard session.connectionID == request.computer else {
                    notice = "Forbindelsen blev ændret. Ingen sletning sendt."
                    return
                }
                let result = try await api.removeSong(job.id)
                guard session.connectionID == request.computer,
                      !phone.songs.contains(where: { $0.id == job.id }) else {
                    notice = "Forsøget blev slettet på den valgte PC. Forbindelsen eller musiklisten ændrede sig, så lokale filer er bevaret."
                    return
                }
                let track = MusicTrack(id: SongLibrary.trackID(job.id), title: job.title, artist: "Skabt i FadedAI")
                library.deleteDownload(track)
                let localFilesRemain = SongLibrary().containsStoredFiles(job.id)
                var noteRemains = false
                if !localFilesRemain {
                    do { try SongVersion.Store().remove(job.id) }
                    catch { noteRemains = true }
                }
                if let old = catalog {
                    catalog = SongStudioCatalog(ready: old.ready, voiceReference: old.voiceReference,
                                                jobs: old.jobs.filter { $0.id != job.id }, remixControls: old.remixControls,
                                                recordedVocalRemix: old.recordedVocalRemix)
                }
                if draft.id == job.id { draft.id = UUID(); previous = nil }
                notice = localFilesRemain
                    ? "Sangen blev slettet på PC’en, men kopien på iPhone kunne ikke slettes. Prøv i musikbiblioteket."
                    : "Sangen og forsøget er slettet."
                if noteRemains { notice = (notice ?? "") + " Versionsnoten kunne ikke slettes." }
                if result.engineMayContinue ?? true {
                    notice = (notice ?? "") + " PC’ens musikmotor kan fortsætte med at arbejde, indtil det aktive forsøg er færdigt."
                }
                if result.cleanupPending == true {
                    notice = (notice ?? "") + " PC’en prøver at fjerne de sidste filer, når de ikke længere er i brug."
                }
                do {
                    let updated = try await session.fetchPCCatalog(api)
                    session.acceptPCCatalog(updated, from: api)
                }
                catch { notice = (notice ?? "") + " Sanglisten kunne ikke opdateres; prøv Opdatér senere." }
            } catch { notice = "Sangen kunne ikke slettes. " + error.localizedDescription }
        }
    }
}

@MainActor private struct SongRemixReview: View {
    let original: URL
    let result: URL
    let seconds: Double
    let playing: URL?
    let stop: () -> Void
    let play: (Bool) -> Void
    @State private var request: UUID?
    @State private var measurement: String?

    var body: some View {
        DisclosureGroup("Sammenlign original og remix") {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                ViewThatFits(in: .horizontal) {
                    HStack { playback }
                    VStack(alignment: .leading) { playback }
                }.buttonStyle(.bordered)
                FadedDetailText("Skift mellem sangene ved samme tidspunkt.")
                if request != nil {
                    ProgressView("Måler begge lydfiler…")
                    Button("Stop måling", systemImage: "stop.circle") { request = nil }.frame(minHeight: 44)
                } else {
                    Button("Tjek tempo og lydniveau", systemImage: "waveform.path") {
                        measurement = nil
                        request = UUID()
                    }.frame(minHeight: 44)
                }
                if let measurement { FadedDetailText(measurement) }
            }.padding(.top, FadedSpacing.s)
        }
        .task(id: request) {
            guard let started = request else { return }
            defer { if request == started { request = nil } }
            do {
                let excerpt = min(30, seconds)
                let before = try await AssistantAudioAnalysis.read(original, maximumSeconds: excerpt)
                let after = try await AssistantAudioAnalysis.read(result, maximumSeconds: excerpt)
                try Task.checkCancellation()
                let level = String(format: "Remixets niveau er ændret med %+.1f dB.", after.rmsDBFS - before.rmsDBFS)
                let peaks = after.nearClipFraction > max(0.001, before.nearClipFraction)
                    ? " Remixet har flere lydprøver tæt på maksimum. Lyt efter forvrængning."
                    : ""
                let measured = String(format: "%.1f", min(before.seconds, after.seconds))
                guard request == started else { return }
                measurement = "De første \(measured) sekunder. Original \(tempo(before)) · Remix \(tempo(after)). \(level)\(peaks)"
            } catch is CancellationError {
            } catch {
                guard request == started, !Task.isCancelled else { return }
                measurement = "Lydfilerne kunne ikke måles. Prøv at afspille dem, eller hent remixet igen."
            }
        }
    }

    @ViewBuilder private var playback: some View {
        Button("A · Original", systemImage: "play.fill") { play(true) }.frame(minHeight: 44)
            .accessibilityAddTraits(playing == original ? .isSelected : [])
        Button("B · Remix", systemImage: "play.fill") { play(false) }.frame(minHeight: 44)
            .accessibilityAddTraits(playing == result ? .isSelected : [])
        if playing == original || playing == result {
            Button("Stop", systemImage: "stop.fill", action: stop).frame(minHeight: 44)
        }
    }

    private func tempo(_ value: AssistantAudioMetrics) -> String {
        value.tempo.map { String(format: "ca. %.0f BPM", $0) } ?? "ukendt tempo"
    }
}

@MainActor enum SongCover {
    static func save(title: String, id: UUID) throws -> URL? {
        let view = ZStack {
            LinearGradient(colors: [Color(red: 0.04, green: 0.16, blue: 0.22), FadedBrand.blue, FadedBrand.mint],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().stroke(.white.opacity(0.2), lineWidth: 36).frame(width: 330).offset(x: 100, y: -100)
            VStack(alignment: .leading) {
                Text("FADED · ORIGINAL").font(.system(size: 18, weight: .bold, design: .monospaced)).tracking(3)
                Spacer()
                Image(systemName: "waveform").font(.system(size: 80))
                Text(title).font(.system(size: 42, weight: .bold)).lineLimit(4)
            }.padding(40).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white)
        }.frame(width: 512, height: 512)
        guard let image = ImageRenderer(content: view).uiImage, let data = image.pngData() else { return nil }
        let file = SongLibrary().root.appendingPathComponent(id.uuidString.lowercased() + ".png")
        try data.write(to: file, options: .atomic); return file
    }
}
