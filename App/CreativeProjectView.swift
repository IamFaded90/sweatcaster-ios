import SwiftUI

private struct ProjectKindCards: View {
    @Binding var selection: CreativeProject.Kind
    @Environment(\.dynamicTypeSize) private var size

    private func art(_ kind: CreativeProject.Kind) -> MuseTool {
        switch kind {
        case .invitation: .feather
        case .poster: .watercolor
        case .room: .office
        case .story: .lofi
        }
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: size.isAccessibilitySize ? 1 : 2), spacing: 10) {
            ForEach(CreativeProject.Kind.allCases) { kind in
                Button { selection = kind } label: {
                    LumiStudioTile(title: kind.rawValue, symbol: "pencil", picture: art(kind).artwork,
                                   height: 110, selected: selection == kind)
                }.buttonStyle(MusePress()).accessibilityAddTraits(selection == kind ? .isSelected : [])
            }
        }
    }
}
import UIKit
import AVFAudio

@MainActor struct CreativeProjectView: View {
    let bot: VillageBot
    let model: String
    var initial: CreativeProject?
    @State private var project: CreativeProject
    @State private var projects: [CreativeProject] = []
    @State private var crew: [VillageBot] = []
    @State private var writerID: UUID
    @State private var designerID: UUID
    @State private var voiceID = ""
    @State private var busy = false
    @State private var contextVisible = false
    private var assistantContext: AssistantWorkingContext {
        .init(id: "project:" + project.id.uuidString, kind: .project,
              title: project.title.isEmpty ? project.kind.rawValue : project.title, fields: [
                .init(name: "owner", value: project.botID.uuidString), .init(name: "brief", value: project.brief),
                .init(name: "text", value: String(project.text.prefix(450)))],
              privateContent: bot.id == VillageBot.lumiID)
    }
    @State private var operation: Task<Void, Never>?
    @State private var notice: String?
    @State private var showImages = false
    @State private var showVoices = false
    @State private var showRooms = false
    @State private var showLibrary = false
    @State private var showVersions = false
    @State private var review: CreativeReview?
    @State private var restoring: CreativeProject.Revision?
    @State private var versions: [CreativeProject.Revision] = []
    @State private var confirmDelete = false
    @State private var pendingAsset: URL?
    @StateObject private var speech = ChristelPlayer()
    @State private var audio: AVAudioPlayer?
    @Environment(\.dismiss) private var dismiss
    let storage = CreativeProject.Store()
    init(bot: VillageBot, model: String, initial: CreativeProject? = nil) {
        self.bot = bot; self.model = model; self.initial = initial
        _project = State(initialValue: initial ?? .init(botID: bot.id))
        _writerID = State(initialValue: bot.id); _designerID = State(initialValue: bot.id)
    }
    private var writer: VillageBot { crew.first { $0.id == writerID } ?? bot }
    private var designer: VillageBot { crew.first { $0.id == designerID } ?? bot }
    private var missingText: Bool { project.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var missingTitle: Bool { project.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var briefHint: String? {
        if project.brief.count > 2_000 { return "Forkort idéen til højst 2.000 tegn for at få et forslag." }
        if project.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Beskriv din idé for at få et forslag, eller skriv selv teksten nedenfor."
        }
        return nil
    }
    private var storageHint: String? {
        if project.title.count > 160 { return "Forkort titlen til højst 160 tegn." }
        if project.text.count > 12_000 { return "Forkort teksten til højst 12.000 tegn." }
        if project.brief.count > 2_000 { return "Forkort idéen til højst 2.000 tegn." }
        if project.imagePrompt.count > 1_000 { return "Forkort billedbeskrivelsen til højst 1.000 tegn." }
        return nil
    }
    private var voiceHint: String? {
        if missingText { return "Skriv den tekst, stemmen skal læse op." }
        if project.text.count > 1_500 { return "En lydhilsen kan højst være 1.500 tegn. Du kan stadig bruge hele teksten i PDF’en." }
        if DownloadedAgentVoice.selected(voiceID) == nil { return "Vælg en hentet fortællerstemme." }
        return nil
    }
    private var pdfHint: String? {
        if let storageHint { return storageHint }
        if missingTitle && missingText { return "Skriv titel og tekst for at lave en PDF. Billedet er valgfrit." }
        if missingTitle { return "Tilføj en titel for at lave en PDF." }
        if missingText { return "Skriv en tekst for at lave en PDF." }
        return nil
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Fra idé til noget, du kan bruge").font(.title2.bold())
                    ProjectKindCards(selection: $project.kind).disabled(busy)
                    Text("Alt bliver på iPhone, indtil du deler det.").font(.subheadline).foregroundStyle(.secondary)
                    FadedCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Din idé").font(.headline)
                            TextField("Hvad skal det handle om, og hvem er det til?", text: $project.brief, axis: .vertical)
                                .lineLimit(3...8).textFieldStyle(.fadedTask).accessibilityLabel("Din idé").disabled(busy)
                            if let briefHint { FadedDetailText(briefHint) }
                            MusePanel("Vælg dit hold", icon: "person.3.fill") {
                                Picker("Tekstforfatter", selection: $writerID) { ForEach(crew) { Text($0.name).tag($0.id) } }.disabled(busy)
                                Picker("Billedskaber", selection: $designerID) { ForEach(crew) { Text($0.name).tag($0.id) } }.disabled(busy)
                            }
                            FadedPrimaryButton(project.text.isEmpty ? "Lav det første forslag" : "Lav et nyt forslag", icon: "sparkles") { draft() }
                                .disabled(busy || briefHint != nil || storageHint != nil)
                        }
                    }
                    FadedCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Tekst og motiv").font(.headline)
                            TextField("Titel", text: $project.title).textFieldStyle(.fadedTask).disabled(busy)
                            TextEditor(text: $project.text).scrollContentBackground(.hidden).padding(10)
                                .frame(minHeight: 160).fadedGlassSurface(radius: 16).disabled(busy)
                                .accessibilityLabel("Projekttekst")
                                .overlay(alignment: .topLeading) {
                                    if project.text.isEmpty {
                                        Text("Skriv selv, eller ret holdets forslag her.").foregroundStyle(.secondary)
                                            .padding(.horizontal, 15).padding(.top, 18).allowsHitTesting(false).accessibilityHidden(true)
                                    }
                                }
                            Text("Billedbeskrivelse").font(.subheadline.bold())
                            TextField("Beskriv motivet, farverne og stilen", text: $project.imagePrompt, axis: .vertical)
                                .lineLimit(2...6).textFieldStyle(.fadedTask).accessibilityLabel("Billedbeskrivelse").disabled(busy)
                            FadedDetailText("\(project.imagePrompt.count) af 1.000 tegn")
                            if let storageHint { FadedDetailText(storageHint) }
                            Button { reviewText() } label: { MuseControlLabel(title: "Gennemgå tekst og idé", icon: "pencil") }.buttonStyle(MusePress())
                                .disabled(busy || storageHint != nil)
                            Button("Tidligere versioner", systemImage: "clock.arrow.circlepath") {
                                guard save() else { return }
                                do { versions = try storage.revisions(project.id); showVersions = true }
                                catch { notice = "Versionerne kunne ikke åbnes." }
                            }.frame(minHeight: 44).disabled(busy)
                            let missingPrompt = project.imagePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            if missingPrompt { FadedDetailText("Beskriv motivet for at arbejde med billedet.") }
                            FadedSecondaryButton(project.imageName == nil ? "Lav billedet" : "Arbejd videre med billedet", icon: "photo.badge.plus") { if save() { showImages = true } }
                                .disabled(busy || missingPrompt || storageHint != nil)
                        }
                    }
                    if let name = project.imageName, let url = StudioImageFiles.savedImage(name), let image = UIImage(contentsOfFile: url.path) {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 18))
                                HStack {
                                    ShareLink(item: url) { Label("Del billede", systemImage: "square.and.arrow.up") }
                                    Button("Slet billede", systemImage: "trash", role: .destructive) { pendingAsset = url }.disabled(busy)
                                }.buttonStyle(.bordered)
                                if project.kind == .room {
                                    FadedPrimaryButton("Se rummet før udgivelse", icon: "house.lodge") { reviewRoom() }
                                        .disabled(busy || storageHint != nil)
                                    if project.publishedRoomID != nil { Button("Åbn mine agentrum") { showRooms = true }.frame(minHeight: 44) }
                                }
                            }
                        }
                    }
                    FadedCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Lydhilsen og færdig fil").font(.headline)
                            if !DownloadedAgentVoice.playable.isEmpty {
                                Picker("Fortællerstemme", selection: $voiceID) { ForEach(DownloadedAgentVoice.playable) { Text($0.name).tag($0.id) } }
                                if let hint = voiceHint ?? storageHint { FadedDetailText(hint) }
                                Button("Lav lydprøve", systemImage: "waveform") { makeVoice() }.frame(minHeight: 44).disabled(busy || voiceHint != nil || storageHint != nil)
                            } else { Button("Hent eller vælg stemmer") { showVoices = true }.frame(minHeight: 44) }
                            if project.hasVoice, let url = storage.asset(project.id, name: "narration.wav") {
                                HStack {
                                    ShareLink(item: url) { Label("Del lyd", systemImage: "square.and.arrow.up") }
                                    Button("Hør", systemImage: "play.circle") { read() }
                                    Button("Slet lyd", systemImage: "trash", role: .destructive) { pendingAsset = url }.disabled(busy)
                                }.buttonStyle(.bordered)
                            }
                            if let pdfHint { FadedDetailText(pdfHint) }
                            FadedPrimaryButton("Se PDF før du gemmer", icon: "doc.richtext") { reviewPDF() }.disabled(busy || pdfHint != nil)
                            if project.hasPDF, let url = storage.asset(project.id, name: "project.pdf") {
                                HStack {
                                    ShareLink(item: url) { Label("Del PDF", systemImage: "square.and.arrow.up") }
                                    Button("Slet PDF", systemImage: "trash", role: .destructive) { pendingAsset = url }.disabled(busy)
                                }.buttonStyle(.bordered)
                            }
                        }
                    }
                    if busy { ProgressView("Dit hold arbejder…"); Button("Stop") { operation?.cancel(); speech.stop() } }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                }.padding()
            }.background { FadedBackground() }.navigationTitle("Dit kreative hold")
                .sheet(item: $review) { item in
                    CreativeReviewSheet(review: item) { try confirm(item) }
                }
                .sheet(isPresented: $showVersions) {
                    NavigationStack {
                        List {
                            Text("Tekst, idé og billedvalg bevares, når du gemmer en ændring. En gendannelse bliver en ny version.")
                                .font(.footnote).foregroundStyle(.secondary)
                            if versions.isEmpty { Text("Der er endnu ingen tidligere versioner.") }
                            ForEach(versions) { version in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(version.project.title.isEmpty ? "Uden titel" : version.project.title).font(.headline)
                                    Text(version.savedAt.formatted()).font(.caption)
                                    Text(version.project.text).lineLimit(5)
                                    Button("Se hele versionen", systemImage: "doc.text.magnifyingglass") { restoring = version }
                                }.padding(.vertical, 4)
                            }
                        }.musePageSurface().navigationTitle("Tidligere versioner")
                            .toolbar { Button("Luk") { showVersions = false } }
                            .sheet(item: $restoring) { version in
                                let item = CreativeReview(original: project, action: .proposal(version.project, restoring: true))
                                CreativeReviewSheet(review: item) { try confirm(item) }
                            }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Luk") { if save() { dismiss() } } }
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Forløb", systemImage: "ellipsis") {
                            Button("Mine kreative forløb") { projects = (try? storage.list(botID: bot.id)) ?? []; showLibrary = true }
                            Button("Nyt forløb") { if save() { project = .init(botID: bot.id) } }
                            Button("Slet forløbets tekst, lyd og PDF", role: .destructive) { confirmDelete = true }
                        }.disabled(busy)
                    }
                }
                .onAppear {
                    crew = ((try? MigratedAppData.shared.loadBots().get()) ?? []).filter { $0.id != VillageBot.lumiID }
                    if !crew.contains(where: { $0.id == bot.id }) { crew.insert(bot, at: 0) }
                    if voiceID.isEmpty {
                        voiceID = project.voiceID ?? UserDefaults.standard.string(forKey: PhoneModels.agentVoiceKey(bot.id)) ?? bot.voice
                        if DownloadedAgentVoice.selected(voiceID) == nil { voiceID = DownloadedAgentVoice.playable.first?.id ?? DownloadedAgentVoice.presets[0].id }
                    }
                }
                .onChange(of: assistantContext) { _, value in
                    if contextVisible { AssistantContextStore.shared.publish(value, refreshing: true) }
                }
                .onAppear { contextVisible = true; AssistantContextStore.shared.publish(assistantContext) }
                .onDisappear { contextVisible = false; operation?.cancel(); speech.stop(); audio?.stop() }
                .sheet(isPresented: $showImages) {
                    AgentImageWorkbench(bot: designer, api: nil, prompt: project.imagePrompt,
                        reference: project.imageName.flatMap(StudioImageFiles.savedImage).flatMap { try? Data(contentsOf: $0) }) { turn in
                        project.imageName = turn.imageName; captureMusic(); save()
                    }
                }
                .sheet(isPresented: $showVoices) { NavigationStack { SettingsDownloadedVoices() } }
                .sheet(isPresented: $showRooms) { NavigationStack { AgentRoomPublishedView(api: nil) } }
                .sheet(isPresented: $showLibrary) {
                    NavigationStack {
                        List(projects) { item in Button(item.title.isEmpty ? item.kind.rawValue : item.title) {
                            guard save() else { return }; project = item; showLibrary = false
                        } }.musePageSurface()
                            .navigationTitle("Mine kreative forløb").toolbar { Button("Luk") { showLibrary = false } }
                    }
                }
                .confirmationDialog("Slet filen?", isPresented: Binding(
                    get: { pendingAsset != nil }, set: { if !$0 { pendingAsset = nil } }
                ), titleVisibility: .visible, presenting: pendingAsset) { url in
                    Button("Slet fil", role: .destructive) {
                        guard !busy else { return }
                        if let name = project.imageName, StudioImageFiles.savedImage(name) == url {
                            deleteImage(url)
                        } else if ["narration.wav", "project.pdf"].contains(url.lastPathComponent),
                                  storage.asset(project.id, name: url.lastPathComponent) == url {
                            deleteAsset(url.lastPathComponent)
                        }
                    }
                    Button("Annuller", role: .cancel) {}
                } message: { url in
                    if let name = project.imageName, StudioImageFiles.savedImage(name) == url {
                        Text("Billedet fjernes også fra galleriet og tilknyttede billedposter. Andre projekter, der bruger samme fil, mister adgangen. Kopier i Fotos bevares.")
                    } else {
                        Text(url.lastPathComponent == "narration.wav"
                             ? "Kun lydhilsenen fjernes fra dette forløb. Eksporterede kopier bevares."
                             : "Kun PDF’en fjernes fra dette forløb. Eksporterede kopier bevares.")
                    }
                }
                .confirmationDialog("Slet dette kreative forløb?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Slet tekst, lyd og PDF", role: .destructive) {
                        do { speech.stop(); audio?.stop(); try storage.remove(project.id); project = .init(botID: bot.id) } catch { notice = "Forløbet kunne ikke slettes." }
                    }
                    Button("Behold", role: .cancel) {}
                } message: { Text("Billeder, en tekstkopi i Mine projekter og et gemt agentrum har deres egne sletknapper.") }
        }
    }
    @discardableResult private func save() -> Bool {
        if !voiceID.isEmpty { project.voiceID = voiceID }
        project.updated = .now
        do { try storage.save(project); return true } catch { notice = error.localizedDescription; return false }
    }
    private func captureMusic() {
        if MusicPlayer.shared.playing, let track = MusicPlayer.shared.current {
            project.musicID = track.id; project.musicTitle = track.title; project.musicArtist = track.artist
        }
    }
    private func draft() {
        guard !busy, PhoneModels.isReady(model), project.brief.count <= 2_000 else { notice = "Vælg en klar telefonmodel, og hold beskrivelsen under 2.000 tegn."; return }
        busy = true; notice = nil; let brief = project.brief; let kind = project.kind
        operation = Task {
            defer { busy = false }
            do {
                let identity = AgentPersonality.instructions(name: writer.name, personality: writer.personality, traits: writer.traits, settings: AgentPersonality.load(writer.id))
                let driver = AgentReplyDriver(provider: .phone, model: model)
                let response = try await driver.respond(to: brief, original: brief,
                    instructions: identity + "\nLav et forslag til \(kind.rawValue). Svar kun med JSON {\"title\":\"kort titel\",\"text\":\"færdig dansk tekst\",\"imagePrompt\":\"engelsk motivbeskrivelse højst 800 tegn\"}. Brug de oplyste detaljer. Opfind ikke dato, adresse eller fakta om brugeren. Manglende detaljer skrives [udfyld]. Ved agentrum: beskriv et illustreret isometrisk rum uden personer og med gulvplads til figurer foran.",
                    history: [], usesTools: false, showsPartialText: false) { _ in }
                try Task.checkCancellation(); let draft = try CreativeProject.draft(response)
                var proposal = project
                proposal.title = draft.title; proposal.text = draft.text; proposal.imagePrompt = draft.imagePrompt
                if designer.id != writer.id {
                    do {
                        let visualIdentity = AgentPersonality.instructions(name: designer.name, personality: designer.personality, traits: designer.traits, settings: AgentPersonality.load(designer.id))
                        let refinement = try await driver.respond(to: "Brugerens idé: " + brief + "\nFørste billedidé: " + draft.imagePrompt, original: brief,
                            instructions: visualIdentity + "\nDu har billedopgaven i holdet. Lever kun en engelsk billedbeskrivelse på højst 800 tegn. Bevar brugerens detaljer. Ved agentrum: isometrisk illustreret rum uden personer, med ledig gulvplads foran. Ingen JSON eller indledning.", history: [], usesTools: false, showsPartialText: false) { _ in }
                        try Task.checkCancellation()
                        if !refinement.isEmpty, refinement.count <= 1_000 { proposal.imagePrompt = refinement }
                    } catch { if Task.isCancelled { return }; notice = "Billedskaberens ekstra forslag blev ikke klart. Den første billedidé er med i forhåndsvisningen." }
                }
                try Task.checkCancellation()
                review = CreativeReview(original: project, action: .proposal(proposal, restoring: false))
            } catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
    }
    private func reviewText() {
        do {
            let previous = try FadedProjectStore.load().first { $0.id == project.id }
            review = CreativeReview(original: project, action: .text(previous))
        } catch { notice = "Mine projekter kunne ikke åbnes. Teksten er uændret." }
    }
    private func makeVoice() {
        guard !busy, let voice = DownloadedAgentVoice.selected(voiceID) else { return }
        guard project.text.count <= 1_500 else { notice = "Forkort lydhilsenen til 1.500 tegn. Den fulde tekst kan stadig komme i PDF’en."; return }
        busy = true; notice = nil; speech.stop(); audio?.stop(); MusicPlayer.shared.pause()
        let original = project
        operation = Task {
            defer { busy = false }
            do {
                let bytes = try await AgentVoiceDownload.audio(original.text, voice: voice, language: "da-DK", rate: 1)
                try Task.checkCancellation()
                guard original == project else { throw CreativeProject.ReviewError.changed }
                let file = try storage.review(original.id, kind: .audio, data: bytes)
                review = CreativeReview(original: original, action: .file(file))
            } catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
    }
    private func read() {
        guard let file = storage.asset(project.id, name: "narration.wav") else { return }
        do {
            audio?.stop(); MusicPlayer.shared.pause()
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            audio = try AVAudioPlayer(contentsOf: file); audio?.play()
        } catch { notice = "Lydhilsenen kunne ikke afspilles." }
    }
    private func reviewPDF() {
        do {
            let bytes = try CreativeProjectExport.pdfData(project)
            let file = try storage.review(project.id, kind: .pdf, data: bytes)
            review = CreativeReview(original: project, action: .file(file))
        }
        catch { notice = "PDF’en kunne ikke laves. " + error.localizedDescription }
    }
    private func deleteAsset(_ name: String) {
        guard let url = storage.asset(project.id, name: name) else { return }
        if name == "narration.wav" { audio?.stop() }
        do { speech.stop(); if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }; if name == "project.pdf" { project.hasPDF = false } else { project.hasVoice = false }; save() }
        catch { notice = "Filen kunne ikke slettes." }
    }
    private func deleteImage(_ url: URL) {
        do {
            let removed = MigratedAppData.shared.regularStudioTurns().filter { $0.imageName == project.imageName }
            try StudioImageFiles.deleteSavedImage(url)
            try MigratedAppData.shared.saveRegularStudioTurns(MigratedAppData.shared.regularStudioTurns().filter { $0.imageName != project.imageName })
            for turn in removed { try PersonalMediaLink.Store().remove(turn.id) }
            project.imageName = nil; save()
        } catch { notice = "Billedet kunne ikke slettes helt." }
    }
    private func reviewRoom() {
        do {
            let prepared = try CreativeProjectExport.prepareRoom(project, bot: designer)
            review = CreativeReview(original: project, action: .room(prepared))
        } catch { notice = "Rummet kunne ikke vises. " + error.localizedDescription }
    }

    private func confirm(_ item: CreativeReview) throws {
        guard !busy, item.original == project else { throw CreativeProject.ReviewError.changed }
        var updated = project
        if !voiceID.isEmpty { updated.voiceID = voiceID }
        updated.updated = .now
        switch item.action {
        case .text(let previous):
            var values = try FadedProjectStore.load()
            guard values.first(where: { $0.id == project.id }) == previous else { throw CreativeProject.ReviewError.changed }
            values.removeAll { $0.id == project.id }
            values.append(.init(id: project.id, title: project.title, content: project.text, updatedAt: updated.updated))
            try storage.save(updated)
            try FadedProjectStore.save(values)
            project = updated
            notice = "Teksten er også gemt i Mine projekter."
        case .file(let file):
            audio?.stop()
            project = try storage.commit(file, to: updated)
            notice = file.kind == .pdf ? "PDF’en er klar til deling." : "Lydhilsenen er klar til deling."
        case .proposal(let candidate, let restoring):
            var proposal = candidate
            guard proposal.id == project.id, proposal.botID == project.botID else { throw CreativeProject.Failure.invalid }
            if restoring {
                proposal.hasPDF = false; proposal.hasVoice = false
            } else {
                proposal.voiceID = updated.voiceID
                if MusicPlayer.shared.playing, let track = MusicPlayer.shared.current {
                    proposal.musicID = track.id; proposal.musicTitle = track.title; proposal.musicArtist = track.artist
                }
                // Preserve manual edits as a version before accepting a new proposal.
                try storage.save(updated)
            }
            proposal.updated = .now
            try storage.save(proposal)
            project = proposal
            if restoring { showVersions = false }
            notice = "Versionen er gemt. Lav lyd og PDF igen, hvis de skal passe til den nye tekst."
        case .room(let prepared):
            try prepared.publish()
            updated.publishedRoomID = prepared.room.id
            project = updated
            do { try storage.save(updated); notice = "Rummet er gemt i Mine agentrum på telefonen." }
            catch { notice = "Rummet er gemt i Mine agentrum, men forløbet kunne ikke opdateres." }
        }
    }
}

/// Saving is explicit. Cancelling, including interactive dismissal, never invokes approve.
@MainActor struct LocalSavePreview<Content: View>: View {
    let title: String
    let scope: String
    let action: String
    var showingPrevious = false
    let approve: () throws -> Void
    @ViewBuilder let content: () -> Content
    @State private var failure: String?
    @State private var submitted = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                content().frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    FadedDetailText(showingPrevious ? "Vælg Ny version for at fortsætte." : scope)
                    if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                    FadedPrimaryButton(action, icon: "checkmark") {
                        guard !submitted && !showingPrevious else { return }
                        submitted = true
                        do { try approve(); dismiss() }
                        catch {
                            submitted = false
                            failure = (error as? CreativeProject.ReviewError)?.errorDescription
                                ?? "Kunne ikke gemme. Gå tilbage, og kontrollér indholdet og den ledige plads."
                        }
                    }
                    .disabled(submitted || showingPrevious)
                    .accessibilityIdentifier("preview.approve")
                }.padding(.horizontal).padding(.bottom, 8)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Tilbage") { dismiss() } } }
            .background { FadedBackground() }
        }
        .privacySensitive()
    }
}

private struct CreativeReview: Identifiable {
    enum Action {
        case proposal(CreativeProject, restoring: Bool)
        case text(FadedProject?)
        case file(CreativeProject.FileReview)
        case room(CreativeProjectExport.RoomReview)
    }
    let id = UUID()
    let original: CreativeProject
    let action: Action

    var replaces: Bool {
        switch action {
        case .proposal(_, let restoring):
            return restoring || !original.title.isEmpty || !original.text.isEmpty || !original.imagePrompt.isEmpty
        case .text(let old): return old != nil
        case .file(let file): return file.previous != nil
        case .room(let prepared): return prepared.previous != nil
        }
    }

    var labels: (title: String, scope: String, action: String) {
        switch action {
        case .proposal(_, let restoring):
            if restoring {
                return ("Tidligere version", "Erstatter det aktuelle forløb. Din nuværende version bevares i historikken. Lyd og PDF skal laves igen.", "Gendan denne version")
            }
            return ("Tekst og billedidé", replaces ? "Titel, tekst og billedidé erstattes. Den nuværende version gemmes i historikken." : "Forslaget gemmes i dette forløb på iPhone. Du kan redigere det bagefter.", "Brug forslaget")
        case .text:
            return ("Mine projekter", replaces ? "Denne titel og tekst erstatter kopien i Mine projekter. Idéen gemmes i dit kreative forløb." : "Titel og tekst kopieres til Mine projekter. Idéen gemmes i dit kreative forløb.", replaces ? "Erstat projektteksten" : "Gem tekst og idé")
        case .file(let file):
            let name = file.kind == .pdf ? "PDF" : "lydhilsen"
            return (file.kind == .pdf ? "PDF" : "Lydhilsen", replaces ? "Den tidligere \(name) i forløbet erstattes. Eksporterede kopier bevares." : "Gemmer en \(name) i dette forløb på iPhone.", (replaces ? "Erstat " : "Gem ") + name)
        case .room:
            return ("Illustreret rum", replaces ? "Opdaterer det eksisterende rum i Mine agentrum på denne iPhone." : "Rummet bliver synligt under Mine agentrum på denne iPhone.", replaces ? "Opdater rum" : "Udgiv på iPhone")
        }
    }
}

@MainActor private struct CreativeReviewSheet: View {
    let review: CreativeReview
    let approve: () throws -> Void
    @State private var previous = false
    @State private var playbackFailed = false
    @StateObject private var playback = RecordingPreview()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let labels = review.labels
        LocalSavePreview(title: labels.title, scope: labels.scope, action: labels.action,
                         showingPrevious: previous, approve: { playback.stop(); try approve() }) {
            VStack(spacing: 10) {
                if review.replaces {
                    Picker("Sammenlign", selection: $previous) {
                        Text("Nuværende").tag(true)
                        Text("Ny version").tag(false)
                    }
                    .pickerStyle(.segmented).padding(.horizontal)
                }
                preview
            }
        }
        .onChange(of: previous) { _, _ in playback.stop(); playbackFailed = false }
        .onChange(of: phase) { _, next in if next != .active { playback.stop() } }
        .onDisappear { playback.stop() }
    }

    @ViewBuilder private var preview: some View {
        switch review.action {
        case .file(let file):
            let data = previous ? (file.previous ?? file.data) : file.data
            if file.kind == .pdf {
                AssistantPDFPreview(data: data).id(previous)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(previous ? "Gemt lydhilsen" : "Ny lydhilsen", systemImage: "waveform").font(.headline)
                        FadedSecondaryButton(playback.playing ? "Stop afspilning" : "Hør lydhilsenen",
                                             icon: playback.playing ? "stop.circle" : "play.circle") {
                            if playback.playing { playback.stop(); return }
                            MusicPlayer.shared.pause()
                            do { try playback.play(data: data); playbackFailed = false }
                            catch { playbackFailed = true }
                        }
                        if playbackFailed { FadedDetailText("Lydhilsenen kunne ikke afspilles. Prøv igen.") }
                        if !previous { Text(verbatim: review.original.text).textSelection(.enabled) }
                    }.padding()
                }
            }
        case .room(let prepared):
            let room = previous ? prepared.previous ?? prepared.room : prepared.room
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: room.title).font(.title2.bold())
                    if let version = room.published {
                        let data = previous ? AgentRoomCache.artwork(version.artwork) : prepared.artwork
                        if let data, let image = UIImage(data: data) {
                            AgentRoomCanvas(version: version, artwork: image).id(previous)
                        } else { FadedDetailText("Det tidligere rumbillede er ikke længere tilgængeligt.") }
                        if let owner = version.figures.first { FadedDetailText("Figur i rummet · " + owner.name) }
                    }
                    Text(verbatim: room.brief)
                }.padding()
            }
        case .proposal(let proposal, _):
            let project = previous ? review.original : proposal
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: project.title).font(.title2.bold())
                    if let name = project.imageName, let url = StudioImageFiles.savedImage(name), let image = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Projektets billede")
                    }
                    Text(verbatim: project.text)
                    if !project.brief.isEmpty { Text("Idé").font(.headline); Text(verbatim: project.brief) }
                    if !project.imagePrompt.isEmpty { Text("Billedbeskrivelse").font(.headline); Text(verbatim: project.imagePrompt) }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding()
            }
        case .text(let old):
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: previous ? old?.title ?? "" : review.original.title).font(.title2.bold())
                    Text(verbatim: previous ? old?.content ?? "" : review.original.text)
                    if !previous && !review.original.brief.isEmpty {
                        Text("Idé i forløbet").font(.headline)
                        Text(verbatim: review.original.brief)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding()
            }
        }
    }
}
