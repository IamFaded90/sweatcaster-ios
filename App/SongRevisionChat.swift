import SwiftUI

@MainActor struct SongRevisionChat: View {
    let api: LiveAPI?
    @ObservedObject private var session = SongStudioSession.shared
    @ObservedObject private var phone = PhoneSongStudio.shared
    @Environment(\.dismiss) private var dismiss
    private var result: SongJob? {
        let id = session.revisionAttempt?.id
        return phone.songs.first { $0.id == id } ?? session.catalog?.jobs.first { $0.id == id }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let song = session.revisionSource {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Label(song.title, systemImage: "waveform").font(.headline)
                                Text("Valgt sang · originalen bevares").font(.caption).foregroundStyle(.secondary)
                                playButton(song, title: "Hør originalen")
                            }
                        }
                        Text("Hvad vil du ændre?").font(.title2.bold())
                        Text("Skriv fx “behold omkvædet og giv den mere bas”. Den ændring justerer lyden på iPhone. Andre ændringer laver en ny remix-version med originalens lyd og sangtekst som reference; melodien kan ændre sig.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let result {
                            FadedCard {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(session.revisionAttempt?.instruction ?? "").font(.subheadline.bold())
                                    Text(result.notice)
                                    if result.state == "completed" {
                                        playButton(result, title: "Hør den nye version")
                                        Button("Sammenlign lydmålinger", systemImage: "waveform.path") {
                                            session.compareAudio(original: song, result: result, api: api)
                                        }.disabled(working)
                                        if SongLibrary().localURL(SongLibrary.trackID(result.id)) == nil {
                                            Button("Hent den nye version", systemImage: "arrow.down.circle") { session.downloadRevision(result, api: api) }
                                        }
                                        Button("Ret videre i denne version", systemImage: "pencil") { session.chooseRevision(result) }
                                    }
                                }
                            }
                        }
                        if session.busy { ProgressView(session.notice ?? "Gør klar…") }
                        else if phone.busy { ProgressView(phone.progress) }
                        else if let result, !result.finished { ProgressView(result.progressTitle) }
                        if let notice = session.notice { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                        if let notice = phone.notice, session.onPhone { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle("Remix på iPhone", isOn: $session.onPhone).disabled(working)
                            TextField("Beskriv ændringen…", text: $session.revisionInstruction, axis: .vertical)
                                .lineLimit(2...6).textFieldStyle(.plain).padding(12)
                                .background(.thinMaterial, in: .rect(cornerRadius: 14)).disabled(working)
                            Button("Behold omkvædet · mere bas", systemImage: "slider.horizontal.3") {
                                session.revisionInstruction = "Behold omkvædet og giv den mere bas"
                            }.font(.subheadline).frame(minHeight: 44).disabled(working)
                            if working {
                                Button("Stop ventetiden", systemImage: "stop.circle") { session.task?.cancel(); if session.onPhone { phone.cancel() } }
                                Text("Et modtaget PC-job kan fortsætte. Du kan lukke denne side og komme tilbage.").font(.caption)
                            } else {
                                FadedPrimaryButton("Send ændring", icon: "arrow.up") { session.reviseSong(api: api) }
                                    .disabled(session.revisionInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.revisionInstruction.count > 800)
                            }
                        }
                    }
                }.padding()
            }
            .background { FadedBackground() }
            .navigationTitle("Ret sangen i chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Tilbage") { dismiss() } }
            .onAppear {
                AssistantContextStore.shared.publish(session.assistantContext)
                if session.autoRevision { session.autoRevision = false; session.reviseSong(api: api) }
            }
        }
    }
    private var working: Bool { session.busy || phone.busy || (result != nil && result?.finished == false) }
    @ViewBuilder private func playButton(_ song: SongJob, title: String) -> some View {
        if SongLibrary().localURL(SongLibrary.trackID(song.id)) != nil {
            Button(title, systemImage: "play.fill") {
                MusicPlayer.shared.play(.init(id: SongLibrary.trackID(song.id), title: song.title, artist: "Skabt i FadedAI", duration: song.seconds))
            }.frame(minHeight: 44)
        }
    }
}

extension SongStudioSession {
    @discardableResult
    func chooseRevision(_ job: SongJob, prefersPhone: Bool = false, opensSheet: Bool = true) -> Bool {
        guard !busy, !PhoneSongStudio.shared.busy, job.state == "completed" else { return false }
        revisionSource = job; revisionInstruction = ""; revisionAttempt = nil; revisionOnPhone = nil
        autoRevision = false
        if prefersPhone { onPhone = true }
        notice = nil; showRevision = opensSheet
        return true
    }
    func reviseSong(api: LiveAPI?) {
        guard !busy, !PhoneSongStudio.shared.busy, let source = revisionSource else { return }
        let instruction = revisionInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...800).contains(instruction.count) else { return }
        let adjustment = SongBassEdit.parse(instruction)
        let local = adjustment != nil || onPhone
        if SongLibrary().localURL(SongLibrary.trackID(source.id)) == nil && api == nil {
            notice = "Originalens lyd er ikke hentet til telefonen. Forbind PC’en for at hente den først."; return
        }
        if adjustment == nil && local && PhoneSongStudio.shared.referenceBusy {
            notice = "Vent på klargøringen af lydreference. Din besked er bevaret."; return
        }
        if adjustment == nil && local && (!PhoneSongStudio.shared.installed || !PhoneSongStudio.shared.referenceReady) {
            notice = "Klargør sangmodellen og lydreference i Sangstudiet først. Din besked er bevaret."; return
        }
        if !local && api == nil { notice = "Forbind PC’en eller vælg iPhone. Din besked er bevaret."; return }
        if let prior = revisionAttempt,
           prior.parent != source.id || prior.instruction != instruction || revisionOnPhone != local ||
            PhoneSongStudio.shared.songs.contains(where: { $0.id == prior.id }) || catalog?.jobs.contains(where: { $0.id == prior.id && $0.finished }) == true {
            revisionAttempt = nil
        }
        let version = revisionAttempt ?? SongVersion(id: UUID(), parent: source.id, instruction: instruction, created: .now)
        let language = draft.language
        revisionAttempt = version; revisionOnPhone = local
        busy = true; notice = "Åbner originalens lyd…"; catalogRevision &+= 1
        task = Task { @MainActor in
            defer { busy = false; task = nil }
            do {
                var file = SongLibrary().localURL(SongLibrary.trackID(source.id))
                if file == nil {
                    guard let api else { throw PhoneModelError.unavailable }
                    let data = try await api.songAudio(source.id)
                    try Task.checkCancellation()
                    let track = try SongLibrary().save(data, job: source)
                    MusicLibrary.shared.addGenerated(track)
                    file = SongLibrary().localURL(track.id)
                }
                guard let file else { throw CocoaError(.fileNoSuchFile) }
                try SongVersion.Store().save(version)
                if let adjustment {
                    if let recovered = SongLibrary().recoverPhoneSongs().first(where: { $0.id == version.id }) {
                        try PhoneSongStudio.shared.registerLocalEdit(recovered)
                        MusicLibrary.shared.addGenerated(.init(id: SongLibrary.trackID(recovered.id), title: recovered.title,
                            artist: "Skabt i FadedAI", duration: recovered.seconds))
                        notice = "Den færdige version er gendannet i Musik."; return
                    }
                    notice = "Justerer bassen. Sang og omkvæd bevares…"
                    let rendered = try await SongRevisionAudio.adjust(file, edit: adjustment)
                    defer { try? FileManager.default.removeItem(at: rendered) }
                    try Task.checkCancellation()
                    try await AssistantMediaCheck.media(at: rendered, expectedDuration: source.seconds)
                    let job = SongJob(id: version.id, title: String(source.title.prefix(82)) + " · ny version", prompt: source.prompt,
                        lyrics: source.lyrics, favorite: source.favorite, mode: .remix, seconds: source.seconds,
                        instrumental: source.instrumental, state: "completed",
                        notice: "Lavet på denne iPhone · bassen er justeret. Sang, stemme og omkvæd er bevaret.", created: Date().timeIntervalSince1970)
                    let track = try SongLibrary().saveFile(rendered, job: job)
                    try PhoneSongStudio.shared.registerLocalEdit(job)
                    MusicLibrary.shared.addGenerated(track); notice = "Ny version klar. Du kan lytte til begge versioner."
                } else {
                    var input = try SongRevisionPlan.draft(source: source, instruction: instruction, id: version.id, language: language)
                    if local {
                        notice = "Starter remix på iPhone…"
                        PhoneSongStudio.shared.create(input, musicReference: file)
                    } else if let api {
                        notice = "Forbereder originalens lyd til PC…"
                        input.source = try await SongReferenceAudio.prepare(file, seconds: source.seconds)
                        try Task.checkCancellation()
                        notice = "Sender remix til PC…"
                        let result = try await api.createSong(input)
                        catalog = SongStudioCatalog(ready: true, voiceReference: catalog?.voiceReference ?? false,
                            jobs: [result] + (catalog?.jobs ?? []).filter { $0.id != result.id }, remixControls: catalog?.remixControls)
                        lastPCUpdate = .now; pcStatusUnavailable = false; notice = result.notice
                    }
                }
            } catch {
                notice = Task.isCancelled ? "Ventetiden er stoppet. Original og besked er bevaret."
                    : "Kunne ikke færdiggøre ændringen: \(error.localizedDescription). Original og besked er bevaret."
            }
        }
    }
    func downloadRevision(_ job: SongJob, api: LiveAPI?) {
        guard !busy, let api else { return }
        busy = true; notice = "Henter den nye version…"
        task = Task { @MainActor in
            defer { busy = false; task = nil }
            do {
                let data = try await api.songAudio(job.id)
                try Task.checkCancellation()
                let track = try await AssistantMediaCheck.saveSong(data, job: job)
                MusicLibrary.shared.addGenerated(track); notice = "Den nye version er gemt i Musik."
            } catch { notice = "Hentningen blev ikke færdig. Prøv igen." }
        }
    }
}
