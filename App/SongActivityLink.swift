import SwiftUI

/// One shared song task remains reachable while the user changes tabs.
@MainActor struct SongActivityLink: View {
    let api: LiveAPI?
    var includeFinished = false
    var compact = false
    @ObservedObject private var session = SongStudioSession.shared
    @ObservedObject private var phone = PhoneSongStudio.shared
    @ObservedObject private var workbench = MusicWorkbench.shared
    @ObservedObject private var library = MusicLibrary.shared
    @State private var showStudio = false
    @State private var showWorkbench = false
    @State private var selection: SongResultSelection?
    @State private var savedJobs: [SongJob] = []
    @Environment(\.scenePhase) private var phase
    private var jobs: [SongJob] {
        let all = phone.songs + (session.catalog?.jobs ?? []) + savedJobs
        var seen = Set<UUID>()
        return all.filter { seen.insert($0.id).inserted }.sorted { $0.created > $1.created }
    }
    private var active: SongJob? { jobs.first { !$0.finished } }
    private var waitingForPC: Bool { session.pcStatusUnavailable || api == nil }
    private var pending: SongStudioSession.PendingPCSubmission? { session.pendingPCSubmission }
    var body: some View {
        VStack(spacing: 8) {
            if phone.busy || session.busy || active != nil || pending != nil || workbench.busy {
                Button {
                    if workbench.busy { showWorkbench = true }
                    else if !phone.busy, !session.busy, pending == nil, let active { open(active) }
                    else {
                        if !phone.busy, !session.busy, let pending, api?.queueTargetID == pending.targetID {
                            session.onPhone = false
                        }
                        showStudio = true
                    }
                } label: {
                    HStack(spacing: 10) {
                        if !workbench.busy && !phone.busy && !session.busy &&
                            (waitingForPC || pending?.checked == true || pending?.lookupUnavailable == true) {
                            Image(systemName: "desktopcomputer")
                        } else { ProgressView() }
                        if !compact {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(activityTitle)
                                .font(.subheadline.bold()).lineLimit(1)
                            Text(workbench.busy ? workbench.status : phone.busy ? phone.progress : session.busy ? session.notice ?? "Gør klar…" :
                                waitingForPC ? "Afventer status fra PC’en" :
                                pending?.lookupUnavailable == true ? "Opdatér PC-delen for at tjekke sangjobbet" :
                                pending?.checked == true ? (pending?.draft == nil ? "PC’en fandt ikke den gemte sangopgave"
                                    : "Klar til at prøve at sende samme job igen") :
                                pending != nil ? "Tjekker samme job på PC’en" : active?.progressTitle ?? "Arbejder…")
                                .font(.caption).lineLimit(2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                        } else { Image(systemName: "music.note") }
                    }.accessibilityLabel(activityTitle).padding(10).frame(minHeight: 44).background(.thinMaterial, in: .rect(cornerRadius: 16))
                }.buttonStyle(.plain)
            }
            if includeFinished {
                ForEach(jobs.filter { $0.finished && $0.state != "removed" }.prefix(4)) { job in
                    Button { open(job) } label: {
                        HStack {
                            Image(systemName: job.state == "completed" ? "waveform" : "exclamationmark.circle")
                            VStack(alignment: .leading) {
                                Text(job.title).font(.headline)
                                Text(job.state == "completed" ? "Klar til at lytte og redigere" : "Se hvad der stoppede sangen")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(); Image(systemName: "chevron.right")
                        }.padding().frame(minHeight: 44).background(.thinMaterial, in: .rect(cornerRadius: 16))
                    }.buttonStyle(.plain)
                }
            }
        }
        .sheet(isPresented: $showStudio) { SongStudioView(api: api) }
        .sheet(isPresented: $showWorkbench) { MusicWorkbenchView(onPhone: true) }
        .sheet(item: $selection) { selected in
            NavigationStack { SongResultView(selection: selected, api: api, closeButton: true) }
        }
        .onChange(of: library.saved.downloads, initial: true) { _, tracks in
            if includeFinished {
                savedJobs = tracks.compactMap { SongLibrary().storedJob($0.id) }
            }
        }
        .task(id: "\(api?.queueTargetID ?? ""):\(phase == .active)") {
            guard phase == .active else { return }
            session.connectCatalog(api)
            guard let api else { return }
            await session.pollPC(api)
            if includeFinished { return }
            // The dock owns polling across tab changes; requests never resubmit the song.
            while !Task.isCancelled {
                if phase == .active, !session.busy {
                    session.connectCatalog(api)
                }
                if phase == .active, session.needsPCStatus {
                    await session.pollPC(api)
                }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }

    private var activityTitle: String {
        if workbench.busy { return "Lydværkstedet arbejder" }
        if phone.busy || session.busy { return pending?.receipt.title ?? session.draft.title }
        return pending?.receipt.title ?? active?.title ?? session.draft.title
    }

    private func open(_ job: SongJob) {
        let target = session.catalog?.jobs.contains(where: { $0.id == job.id }) == true ? session.connectionID : nil
        selection = SongResultSelection(id: job.id, title: job.title, pcTarget: target, snapshot: job)
    }
}

struct SongResultSelection: Identifiable {
    let id: UUID
    let title: String
    let pcTarget: String?
    let snapshot: SongJob?
}

/// This view is tied to one immutable job ID, including during reconnects.
@MainActor struct SongResultView: View {
    let selection: SongResultSelection
    let api: LiveAPI?
    var closeButton = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var session = SongStudioSession.shared
    @ObservedObject private var phone = PhoneSongStudio.shared
    @ObservedObject private var workbench = MusicWorkbench.shared
    @ObservedObject private var library = MusicLibrary.shared
    @State private var fetched: SongJob?
    @State private var observedAt: Date?
    @State private var statusMissing = false
    @State private var refreshing = false
    @State private var refreshID = 0
    @State private var load: Task<Void, Never>?
    @State private var notice: String?
    @State private var edit = false
    @State private var showStudio = false
    @State private var previewID: UUID?

    private var pc: LiveAPI? {
        guard let api, api.queueTargetID == selection.pcTarget else { return nil }
        return api
    }
    private var trackID: String { SongLibrary.trackID(selection.id) }
    private var resultURL: URL? { SongLibrary().localURL(trackID) }
    private var editAPI: LiveAPI? { resultURL == nil ? pc : api }
    private var catalogJob: SongJob? {
        guard let target = selection.pcTarget, session.connectionID == target else { return nil }
        return session.catalog?.jobs.first { $0.id == selection.id }
    }
    private var job: SongJob? {
        if let local = phone.songs.first(where: { $0.id == selection.id }) ?? SongLibrary().storedJob(trackID) {
            return local
        }
        let candidates = [fetched, catalogJob, selection.snapshot].compactMap { $0 }
        return candidates.max { earlier, later in
            if earlier.finished != later.finished { return !earlier.finished }
            return (earlier.progress?.updated ?? earlier.created) < (later.progress?.updated ?? later.created)
        }
    }
    private var version: SongVersion? { SongVersion.Store().read(selection.id) }
    private var originalURL: URL? {
        SongLibrary().remixOriginalURL(for: selection.id) ??
        version.flatMap { SongLibrary().localURL(SongLibrary.trackID($0.parent)) }
    }
    private var isPreviewing: Bool {
        previewID != nil && previewID == workbench.playbackID
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                FadedCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(job?.title ?? selection.title, systemImage: "waveform").font(.title2.bold())
                        if let job {
                            Text(job.mode.title + " · " + job.seconds.formatted(.number.precision(.fractionLength(0))) + " sek.")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(job.state == "removed" ? "Sangen er slettet" : job.progressTitle).font(.headline)
                            if job.finished { Text(job.notice).font(.subheadline).foregroundStyle(.secondary) }
                            if let version { Text(version.instruction).font(.subheadline) }
                        }
                        if job?.finished != true { status }
                    }
                }
                if let job, job.state == "completed" { completed(job) }
                if job?.state == "failed" {
                    MusicPictureButton(title: "Åbn Sangstudiet", art: .mic, symbol: "waveform", height: 100) { showStudio = true }
                }
                if let notice { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                if load != nil {
                    ProgressView("Kontrollerer og henter lyden…")
                    Button("Stop hentning", systemImage: "xmark.circle") { load?.cancel() }.frame(minHeight: 44)
                }
            }.padding()
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .background { MusicBackdrop() }
        .navigationTitle("Sangresultat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if closeButton { Button("Luk") { dismiss() } } }
        .sheet(isPresented: $edit) { SongRevisionChat(api: editAPI) }
        .sheet(isPresented: $showStudio) { SongStudioView(api: api) }
        .task(id: "\(pc?.queueTargetID ?? ""):\(phase == .active):\(refreshID)") {
            guard phase == .active, let pc, job?.finished != true else { return }
            await follow(pc)
        }
        .onChange(of: pc?.queueTargetID) { _, _ in load?.cancel() }
        .onChange(of: phase) { _, value in
            if value == .background { stopPreview() }
        }
        .onDisappear {
            load?.cancel()
            stopPreview()
        }
    }

    @ViewBuilder private var status: some View {
        if selection.pcTarget != nil {
            if pc == nil { Label("Forbind samme PC for at se status", systemImage: "desktopcomputer") }
            else if statusMissing {
                Label("Kunne ikke hente PC-status", systemImage: "exclamationmark.circle")
                Button("Tjek samme job igen", systemImage: "arrow.clockwise") { refreshID &+= 1 }.frame(minHeight: 44)
            } else if refreshing || job != nil { ProgressView("Følger jobbet på PC’en") }
            if let stamp = observedAt ?? session.lastPCUpdate, catalogJob != nil || observedAt != nil {
                Text("Sidst bekræftet \(stamp.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
            }
        } else if phone.generatingSongID == selection.id && phone.busy {
            ProgressView(phone.progress.isEmpty ? "Skaber din sang…" : phone.progress)
                .accessibilityLabel("Sang på iPhone")
        } else {
            Text("Der er ingen lyd klar til denne sang. Se status i Sangstudiet.").font(.subheadline)
            MusicPictureButton(title: "Åbn Sangstudiet", art: .mic, symbol: "waveform", height: 100) { showStudio = true }
        }
    }

    @ViewBuilder private func completed(_ job: SongJob) -> some View {
        let isRemix = job.mode == .remix
        let listen = isRemix ? "Hør remixet" : "Hør sangen"
        if let resultURL {
            FadedPrimaryButton(listen, icon: "play.fill") {
                playResult(job)
            }
            if originalURL != nil {
                FadedSecondaryButton("Hør originalen", icon: "a.circle") { preview(job: job, original: true) }
                Text("Skift mellem de to udgaver ved samme tidspunkt.").font(.caption).foregroundStyle(.secondary)
            } else if isRemix {
                Text("Originalen er ikke tilgængelig som lydfil for dette remix.").font(.caption).foregroundStyle(.secondary)
            }
            if isPreviewing {
                Button("Stop lyd", systemImage: "stop.circle") { stopPreview() }.frame(minHeight: 44)
            }
            ShareLink(item: resultURL) { Label("Del lydfilen", systemImage: "square.and.arrow.up").frame(minHeight: 44) }
        } else if pc != nil {
            FadedPrimaryButton("Hent og lyt", icon: "arrow.down.circle") { fetchAudio(job) }.disabled(load != nil)
        } else {
            Label("Forbind PC’en, der lavede sangen, for at hente lyden.", systemImage: "desktopcomputer")
        }
        if resultURL != nil || pc != nil {
            FadedSecondaryButton("Redigér den her version", icon: "pencil") {
                stopPreview()
                edit = session.chooseRevision(job, prefersPhone: editAPI == nil, opensSheet: false)
            }.disabled(load != nil || session.busy || phone.busy)
        }
    }

    private func playResult(_ job: SongJob) {
        if originalURL != nil {
            preview(job: job, original: false)
        } else {
            workbench.stopPlayback()
            MusicPlayer.shared.play(library.saved.downloads.first { $0.id == trackID } ??
                .init(id: trackID, title: job.title, artist: "Skabt i FadedAI", duration: job.seconds))
        }
    }

    private func stopPreview() {
        if let previewID { workbench.stopPlayback(ifCurrent: previewID) }
        previewID = nil
    }

    private func preview(job: SongJob, original: Bool) {
        guard let originalURL, let resultURL, job.seconds.isFinite, job.seconds > 0 else { return }
        if let id = workbench.compare(original: originalURL, version: resultURL, seconds: job.seconds, playOriginal: original) {
            previewID = id
            notice = nil
        } else {
            notice = "Lyden kunne ikke afspilles. Prøv igen."
        }
    }

    private func fetchAudio(_ job: SongJob) {
        guard job.id == selection.id, load == nil, let pc else { return }
        notice = nil
        load = Task {
            defer { load = nil }
            do {
                let audio = try await pc.songAudio(job.id)
                try Task.checkCancellation()
                let track = try await AssistantMediaCheck.saveSong(audio, job: job)
                try Task.checkCancellation()
                library.addGenerated(track)
                playResult(job)
            } catch is CancellationError {
                notice = "Hentningen er stoppet. Du kan hente samme sang igen."
            } catch {
                notice = "Lyden kunne ikke hentes. Tryk Hent og lyt for at prøve igen."
            }
        }
    }

    private func follow(_ pc: LiveAPI) async {
        refreshing = true; statusMissing = false
        defer { refreshing = false }
        while !Task.isCancelled, job?.finished != true {
            do {
                let result = try await pc.songJob(selection.id)
                try Task.checkCancellation()
                guard result.id == selection.id else { throw APIError.malformed }
                fetched = result
                observedAt = .now
                if result.finished { return }
                try await Task.sleep(for: .seconds(5))
            } catch {
                if !Task.isCancelled { statusMissing = true }
                return
            }
        }
    }
}
