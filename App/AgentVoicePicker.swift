import Foundation
import AVFAudio
import SwiftUI

enum AgentPCVoice: String, Codable, CaseIterable, Identifiable {
    case danish = "piper-da"
    case roestMic = "roest-mic"
    case roestNic = "roest-nic"
    case roestLumi = "roest-lumi"
    case roestFreja = "roest-freja"
    case roestStorm = "roest-storm"
    case buddyDanish = "buddy-da"
    case buddyQwen = "buddy-qwen"
    case buddyTurbo = "buddy-turbo"
    case buddyNano = "buddy-nano"
    case heart = "kokoro-heart"
    case michael = "kokoro-michael"
    case bella = "kokoro-bella"
    case nicole = "kokoro-nicole"
    case fenrir = "kokoro-fenrir"
    case puck = "kokoro-puck"

    var id: String { rawValue }
    var name: String {
        switch self {
        case .danish: "Talesyntese"
        case .roestMic: "Mic"
        case .roestNic: "Nic"
        case .roestLumi: "Lumi"
        case .roestFreja: "Freja"
        case .roestStorm: "Storm"
        case .buddyDanish: "Spilmakker · Chatterbox"
        case .buddyQwen: "Spilmakker · Qwen3-TTS"
        case .buddyTurbo: "Spilmakker · Turbo"
        case .buddyNano: "Spilmakker · Nano"
        case .heart: "Heart"
        case .michael: "Michael"
        case .bella: "Bella"
        case .nicole: "Nicole"
        case .fenrir: "Fenrir"
        case .puck: "Puck"
        }
    }
    var language: String {
        switch self {
        case .danish, .roestMic, .roestNic, .roestLumi, .roestFreja, .roestStorm, .buddyDanish: "da-DK"
        case .heart, .michael, .bella, .nicole, .fenrir, .puck, .buddyQwen, .buddyTurbo, .buddyNano: "en-US"
        }
    }
    var label: String { name + " · " + (language == "da-DK" ? "Dansk PC-stemme" : "Engelsk (USA) · PC-stemme") }
}

extension LiveAPI {
    func agentPCVoices(for _: UUID? = nil) async throws -> [AgentPCVoice] {
        struct Catalog: Decodable { let voices: [String] }
        let catalog: Catalog = try await moduleJSON("agent-local-voices", timeout: 8)
        return catalog.voices.compactMap(AgentPCVoice.init(rawValue:))
    }

    func agentPCVoiceAudio(_ text: String, voice: AgentPCVoice) async throws -> Data {
        try await agentPCVoiceClip(text, voice: voice).audio
    }

    func agentPCVoiceClip(_ text: String, voice: AgentPCVoice) async throws -> AgentSpeechClip {
        struct Speech: Decodable { let audio: Data; let mouthCues: [SpeechLipCue]? }
        struct Request: Encodable { let text: String; let voice: String; let lip_sync = true }
        let body = try JSONEncoder().encode(Request(text: text, voice: voice.rawValue))
        let result: Speech = try await moduleJSON("agent-local-voices", upload: body, timeout: 190, maximumBytes: 6_000_000)
        guard !result.audio.isEmpty else { throw APIError.malformed }
        return AgentSpeechClip(audio: result.audio, cues: SpeechLipCue.validated(result.mouthCues ?? []))
    }
}

enum AgentVoiceSelection {
    enum SaveFailure: Error { case unknownBot }

    @MainActor static func save(_ identifier: String, for botID: UUID, store: MigratedAppData,
                                defaults: UserDefaults = .standard) throws {
        let data = store.villageBots
        var bots = data.isEmpty && botID == VillageBot.lumiID ? [] : try JSONDecoder().decode([VillageBot].self, from: data)
        if let index = bots.firstIndex(where: { $0.id == botID }) {
            bots[index].voice = identifier
            try store.saveVillageBots(JSONEncoder().encode(bots))
        } else if botID != VillageBot.lumiID {
            throw SaveFailure.unknownBot
        }
        // Lumi's private chat can also open without a saved village profile.
        defaults.set(identifier, forKey: PhoneModels.agentVoiceKey(botID))
    }

    static func identifier(for bot: VillageBot, defaults: UserDefaults = .standard) -> String {
        let override = defaults.string(forKey: PhoneModels.agentVoiceKey(bot.id)) ?? ""
        return override.isEmpty ? bot.voice : override
    }

    static func lumiIdentifier(profile: String, override: String, pcVoiceAvailable: Bool) -> String {
        if !override.isEmpty { return override }
        if pcVoiceAvailable && profile == "da-DK" { return AgentPCVoice.roestLumi.rawValue }
        return profile
    }

    /// Explicit voices keep their identity; a missing voice never silently becomes another one.
    static func resolve(identifier: String, language: String) -> AVSpeechSynthesisVoice? {
        if identifier.isEmpty || ["auto", "da-DK", "en-US", "en-GB"].contains(identifier) {
            return LocalSpeechVoice.preferred(language: language == "auto" ? "da-DK" : language)
        }
        guard let voice = AVSpeechSynthesisVoice(identifier: identifier),
              !voice.voiceTraits.contains(.isPersonalVoice) ||
                AVSpeechSynthesizer.personalVoiceAuthorizationStatus == .authorized else { return nil }
        return voice
    }

    static let unavailable = "Den valgte stemme er ikke tilgængelig på denne iPhone. Vælg en anden stemme eller hent den igen."
}

enum StudioVoiceChoice: Equatable {
    case phone(String)
    case pc(AgentPCVoice)

    init(studio: String, profile: String) {
        let id = studio.isEmpty ? profile : studio
        if let voice = AgentPCVoice(rawValue: id) { self = .pc(voice) }
        else { self = .phone(id) }
    }
}

extension OfflineStudio {
    var studioSpeechLanguage: String { privateSession ? sessionPreferences.voiceLanguage : previewLanguage }

    func studioSpeaker(for turn: PrivateChatTurn? = nil) -> VillageBot? {
        if let id = turn?.botID {
            return privateBots.first { $0.id == id } ?? (privateSession && id == VillageBot.lumiID ? .lumi() : nil)
        }
        if privateSession { return privateBots.first { $0.id == VillageBot.lumiID } ?? .lumi() }
        return selectedPrivateBot
    }

    func studioVoiceChoice(for bot: VillageBot?) -> StudioVoiceChoice {
        let danish = studioSpeechLanguage == "da-DK"
        let saved = privateSession ? (danish ? sessionPreferences.danishVoice : sessionPreferences.englishVoice)
                                   : (danish ? danishVoiceID : englishVoiceID)
        return StudioVoiceChoice(studio: saved, profile: bot.map { AgentVoiceSelection.identifier(for: $0) } ?? "")
    }

    func isStudioReading(_ slot: SpeechBox.Playback) -> Bool {
        speech.playback == slot || (studioPCSlot == slot && (studioPCSpeech.loading || studioPCSpeech.playing))
    }

    func stopStudioSpeech() {
        speechTurnGeneration = UUID()
        speech.stop()
        studioPCSlot = nil
        studioPCSpeech.stop()
    }

    func studioReadTitle(_ turn: PrivateChatTurn) -> String {
        if isStudioReading(.reply(turn.id)) { return "Stop oplæsning" }
        if case .pc(let voice) = studioVoiceChoice(for: studioSpeaker(for: turn)) { return "Læs med " + voice.name + " på PC" }
        return "Læs svar op"
    }

    func playStudioSpeech(text: String?, bot: VillageBot?, slot: SpeechBox.Playback, quickStart: Bool = false) {
        let wasReading = isStudioReading(slot)
        stopStudioSpeech()
        guard !wasReading else { status = "Oplæsning stoppet."; return }
        guard canShowStudio, !sessionExpired else { return }
        dictation.stop()
        resetIdleTimer()
        switch studioVoiceChoice(for: bot) {
        case .phone(let id):
            if let local = DownloadedAgentVoice.selected(id) {
                studioPCSlot = slot
                let spoken = text.map(LocalSpeechVoice.replyText) ?? LocalSpeechVoice.previewSentence(language: studioSpeechLanguage)
                studioPCSpeech.playDownloaded(text: spoken, voice: local, agentID: bot?.id,
                                              language: studioSpeechLanguage, rate: bot?.voiceRate ?? 1, quickStart: quickStart)
                status = studioPCSpeech.notice ?? "Læser med " + local.name + "."
                return
            }
            guard let voice = AgentVoiceSelection.resolve(identifier: id, language: studioSpeechLanguage) else {
                status = AgentVoiceSelection.unavailable
                return
            }
            let spoken = text.map(LocalSpeechVoice.replyText) ?? LocalSpeechVoice.previewSentence(language: voice.language)
            speech.play(LocalSpeechVoice.utterance(spoken, voice: voice, rate: bot?.voiceRate ?? 1), as: slot, agentID: bot?.id)
            status = "Læser med " + voice.name + "."
        case .pc(let voice):
            guard let pc = privateSession ? privateImagePC : api, let id = bot?.id else {
                status = voice.name + " kræver din parrede PC. Du kan vælge en iPhone-stemme under oplæsning."
                return
            }
            studioPCSlot = slot
            let spoken = text.map(LocalSpeechVoice.replyText) ?? LocalSpeechVoice.previewSentence(language: voice.language)
            studioPCSpeech.playAgentVoice(text: spoken, voice: voice, agentID: id, pc: pc)
            status = studioPCSpeech.notice ?? ("Læser med " + voice.name + " på PC’en.")
        }
    }
}

struct AgentVoicePicker: View {
    let botID: UUID
    let name: String
    let inheritedVoice: String
    let rate: Double
    let api: LiveAPI?
    @Binding var selection: String
    @Binding var language: String
    var offlineOnly = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var speech = SpeechBox()
    @StateObject private var pcSpeech = ChristelPlayer()
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var pcVoices: [AgentPCVoice] = []
    @State private var pcVoiceConnectionFailed = false
    @State private var refreshPC = 0
    @State private var englishPage = 0
    @ObservedObject private var offline = AgentVoiceDownload.shared
    @State private var previewID: String?
    @State private var saveNotice: String?
    @State private var showVoiceCreation = false

    private var selectedID: String {
        if botID == VillageBot.lumiID {
            return AgentVoiceSelection.lumiIdentifier(profile: inheritedVoice, override: selection,
                                                      pcVoiceAvailable: pcVoices.contains(.roestLumi))
        }
        return selection.isEmpty ? inheritedVoice : selection
    }
    private var selectedPCVoice: AgentPCVoice? { AgentPCVoice(rawValue: selectedID) }
    private var selectedVoice: AVSpeechSynthesisVoice? {
        AgentVoiceSelection.resolve(identifier: selectedID, language: language)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("\(name)s stemme") {
                    if let local = DownloadedAgentVoice.selected(selectedID) {
                        Label(local.label, systemImage: "iphone")
                        if !AgentVoiceDownload.available(local) { Text("Hent stemmepakken for at bruge dit valg.").font(.footnote) }
                    } else if let selectedPCVoice {
                        Label(selectedPCVoice.label, systemImage: "desktopcomputer")
                        if !pcVoices.contains(selectedPCVoice) {
                            Text("Den valgte PC-stemme er ikke tilgængelig lige nu.").font(.footnote)
                        }
                    } else if let voice = selectedVoice {
                        Label(LocalSpeechVoice.label(voice), systemImage: "person.wave.2")
                    } else {
                        Text(AgentVoiceSelection.unavailable)
                    }
                    Button("Brug sprogets standardstemme") { choose(language) }
                    if let saveNotice { Text(saveNotice).foregroundStyle(.red) }
                    Picker("Vis stemmer på", selection: $language) {
                        Text("Dansk").tag("da-DK")
                        Text("Engelsk (USA)").tag("en-US")
                    }.pickerStyle(.segmented)
                }.museRowSurface()
                AgentVoicePackSection(selected: selectedID, previewing: pcSpeech.playing || pcSpeech.loading ? previewID : nil,
                                      choose: choose, preview: previewLocal, stop: stopPreview,
                                      createVoice: { showVoiceCreation = true }, language: language)
                if language == "en-US" {
                    englishVoiceSection
                } else {
                    if !offlineOnly { pcVoiceSection }
                    Section("Apple-stemmer på din iPhone · \(voices.count)") {
                        ForEach(voices, id: \.identifier) { voice in
                            appleVoiceRow(voice)
                        }
                        if voices.isEmpty { Text("Der er ingen tilgængelige stemmer på dette sprog endnu.") }
                    }
                }
                Section("Flere stemmer") {
                    Text(LocalSpeechVoice.downloadHint)
                    Text("Apple styrer hentningen af telefonstemmer. Når du vender tilbage hertil, opdateres listen automatisk. Standard og Premium med samme navn er kvaliteter af samme stemme.")
                        .font(.footnote).foregroundStyle(.secondary)
                    MuseRoute("Din personlige Apple-stemme", icon: "iphone") {
                        Form { PersonalVoiceSettings() }.musePageSurface().navigationTitle("Personlig stemme")
                    }
                    Button("Opdatér stemmelisten", systemImage: "arrow.clockwise") { refresh(); refreshPC += 1 }
                }.museRowSurface()
            }.musePageSurface()
            .navigationTitle("Stemmer").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Færdig") { dismiss() } } }
            .onAppear { refresh() }
            .task(id: "\(api?.queueTargetID ?? ""):\(phase == .active):\(refreshPC)") {
                guard phase == .active else { return }
                guard !offlineOnly, let api else {
                    pcVoices = []
                    pcVoiceConnectionFailed = false
                    return
                }
                do {
                    let result = try await api.agentPCVoices(for: botID)
                    if !Task.isCancelled {
                        pcVoices = result
                        pcVoiceConnectionFailed = false
                    }
                } catch {
                    if !Task.isCancelled {
                        pcVoices = []
                        pcVoiceConnectionFailed = true
                    }
                }
            }
            .onChange(of: language) { _, _ in englishPage = 0; stopPreview(); refresh() }
            .onChange(of: phase) { _, value in
                if value == .active { refresh() } else { stopPreview() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in refresh() }
            .onDisappear { stopPreview() }
        }
        // Present from the stable screen, not a Section recycled by List.
        .sheet(isPresented: $showVoiceCreation, onDismiss: { ClonedVoiceManager.shared.refresh() }) {
            VoiceCloneCreationView(language: language, useVoice: { identifier in
                choose(identifier)
                return saveNotice
            }, destinationName: name, rate: rate)
        }
    }

    private enum EnglishVoice: Identifiable {
        case phone(AVSpeechSynthesisVoice), pc(AgentPCVoice)
        var id: String {
            switch self {
            case .phone(let voice): voice.identifier
            case .pc(let voice): voice.id
            }
        }
    }

    private var englishChoices: [EnglishVoice] {
        // Show people, not separate entries for each quality of the same Apple voice.
        var names = Set<String>()
        let distinct = voices.filter { names.insert($0.name.lowercased()).inserted }
        var choices = pcVoices.filter { !offlineOnly && $0.language == "en-US" }.map(EnglishVoice.pc) + distinct.map(EnglishVoice.phone)
        if let selected = voices.first(where: { $0.identifier == selectedID }),
           !choices.prefix(14).contains(where: { $0.id == selectedID }) {
            choices.removeAll { $0.id == selectedID }
            choices.insert(.phone(selected), at: 0)
        }
        return Array(choices.prefix(14))
    }

    private var englishVoiceSection: some View {
        let choices = englishChoices
        let pageCount = choices.count > 7 ? 2 : 1
        let page = min(englishPage, pageCount - 1)
        return Section("Amerikansk engelsk · \(choices.count)") {
            VStack(spacing: 4) {
                ForEach(Array(choices.dropFirst(page * 7).prefix(7))) { choice in
                    switch choice {
                    case .phone(let voice): appleVoiceRow(voice)
                    case .pc(let voice): pcVoiceRow(voice)
                    }
                }
                if choices.isEmpty { Text("Ingen engelske stemmer er tilgængelige lige nu.") }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 36).onEnded { drag in
                guard abs(drag.translation.width) > abs(drag.translation.height), pageCount > 1 else { return }
                setEnglishPage(drag.translation.width < 0 ? 1 : 0)
            })
            if pageCount > 1 {
                HStack {
                    Button("Forrige", systemImage: "chevron.left") { setEnglishPage(0) }.disabled(page == 0)
                    Spacer()
                    Text("Side \(page + 1) af \(pageCount)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Næste", systemImage: "chevron.right") { setEnglishPage(1) }.disabled(page == 1)
                }.buttonStyle(.borderless).frame(minHeight: 44)
            }
            if pcVoices.contains(where: { $0.language == "en-US" }) {
                Text("En PC-stemme læser svar op lokalt på din parrede PC.").font(.footnote).foregroundStyle(.secondary)
            }
            if let notice = pcSpeech.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func setEnglishPage(_ page: Int) {
        guard englishPage != page else { return }
        stopPreview()
        englishPage = page
    }

    private func appleVoiceRow(_ voice: AVSpeechSynthesisVoice) -> some View {
        HStack(spacing: 8) {
            Button { choose(voice.identifier) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(voice.name).font(.headline)
                        Text(LocalSpeechVoice.qualityLabel(voice) + " · " + voice.language)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selectedVoice?.identifier == voice.identifier { Image(systemName: "checkmark.circle.fill") }
                }
                .frame(minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Vælg " + LocalSpeechVoice.label(voice))
            .accessibilityAddTraits(selectedVoice?.identifier == voice.identifier ? .isSelected : [])
            Button { preview(voice) } label: {
                Image(systemName: previewID == voice.identifier && speech.playback != nil ? "stop.circle" : "play.circle")
                    .font(.title2).frame(width: 48, height: 48)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Hør " + LocalSpeechVoice.label(voice))
        }
    }

    private var pcVoiceSection: some View {
        Section("Stemmer på din PC") {
            let choices = pcVoices.filter { $0.language == language }
            if choices.isEmpty {
                Text(api == nil ? "Forbind din PC for at vælge dens stemmer."
                     : pcVoiceConnectionFailed ? "Kunne ikke hente stemmer fra PC’en. Tjek forbindelsen og tryk Opdatér stemmelisten."
                     : "PC’en har ingen klar stemme på dette sprog. Den danske stemme kræver en installeret stemmeafspiller og stemmepakke på PC’en.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(choices) { voice in
                pcVoiceRow(voice)
            }
            if let notice = pcSpeech.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            if !choices.isEmpty {
                Text("Ved oplæsning sendes svaret til din parrede PC. Stemmerne kører lokalt dér.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func pcVoiceRow(_ voice: AgentPCVoice) -> some View {
        HStack(spacing: 8) {
            Button { choose(voice.id) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(voice.name).font(.headline)
                        Text("PC-stemme").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selectedID == voice.id { Image(systemName: "checkmark.circle.fill") }
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("Vælg " + voice.label)
                .accessibilityAddTraits(selectedID == voice.id ? .isSelected : [])
            Button { previewPC(voice) } label: {
                Image(systemName: previewID == voice.id && (pcSpeech.loading || pcSpeech.playing) ? "stop.circle" : "play.circle")
                    .font(.title2).frame(width: 48, height: 48)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Hør " + voice.label)
        }
    }

    private func choose(_ identifier: String) {
        stopPreview()
        do {
            try AgentVoiceSelection.save(identifier, for: botID, store: .shared)
            selection = identifier
            saveNotice = nil
        } catch AgentVoiceSelection.SaveFailure.unknownBot {
            saveNotice = "Agenten findes ikke længere. Åbn profilen igen."
        } catch {
            saveNotice = "Stemmen kunne ikke gemmes. Dit tidligere valg er bevaret."
        }
    }

    private func refresh() {
        voices = LocalSpeechVoice.options(language: language, includePersonalVoices: true)
    }

    private func preview(_ voice: AVSpeechSynthesisVoice) {
        if previewID == voice.identifier, speech.playback != nil { speech.stop(); return }
        stopPreview()
        previewID = voice.identifier
        speech.play(LocalSpeechVoice.utterance(LocalSpeechVoice.previewSentence(language: voice.language),
                                               voice: voice, rate: rate), as: .preview)
    }

    private func previewLocal(_ voice: DownloadedAgentVoice) {
        if previewID == voice.id, pcSpeech.loading || pcSpeech.playing { stopPreview(); return }
        stopPreview()
        previewID = voice.id
        pcSpeech.playDownloaded(text: LocalSpeechVoice.previewSentence(language: language), voice: voice, agentID: botID, language: language, rate: rate)
    }

    private func previewPC(_ voice: AgentPCVoice) {
        guard let api else { return }
        if previewID == voice.id, pcSpeech.playing || pcSpeech.loading { stopPreview(); return }
        stopPreview()
        previewID = voice.id
        pcSpeech.playAgentVoice(text: LocalSpeechVoice.previewSentence(language: voice.language),
                               voice: voice, agentID: botID, pc: api)
    }

    private func stopPreview() {
        speech.stop()
        pcSpeech.stop()
    }
}

struct AgentVoiceProfileCard: View {
    let bot: VillageBot
    let api: LiveAPI?
    @AppStorage private var voice: String
    @Environment(\.scenePhase) private var phase
    @State private var language = "da-DK"
    @State private var showPicker = false
    @State private var showTasteTest = false
    @State private var lumiPCVoiceAvailable = false

    init(bot: VillageBot, api: LiveAPI?) {
        self.bot = bot
        self.api = api
        _voice = AppStorage(wrappedValue: "", PhoneModels.agentVoiceKey(bot.id))
    }

    var body: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Stemme")
                let identifier = bot.id == VillageBot.lumiID
                    ? AgentVoiceSelection.lumiIdentifier(profile: bot.voice, override: voice, pcVoiceAvailable: lumiPCVoiceAvailable)
                    : voice.isEmpty ? bot.voice : voice
                let selected = AgentVoiceSelection.resolve(identifier: identifier, language: bot.language ?? "da-DK")
                Text(DownloadedAgentVoice.selected(identifier)?.label ?? AgentPCVoice(rawValue: identifier)?.label
                     ?? selected.map(LocalSpeechVoice.label) ?? AgentVoiceSelection.unavailable).font(.subheadline)
                MusicPictureButton(title: "Lav eller vælg en stemme", art: .mic, symbol: "person.wave.2", height: 110) {
                    showPicker = true
                }.accessibilityHint("Optag din stemme på iPhone, eller lyt til andre stemmer.")
                Button { showTasteTest = true } label: {
                    MuseControlLabel(title: "Sammenlign to danske stemmer", icon: "headphones")
                }.buttonStyle(MusePress())
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: "\(api?.queueTargetID ?? ""):\(phase == .active)") {
            guard bot.id == VillageBot.lumiID, phase == .active else { return }
            let voices = try? await api?.agentPCVoices(for: bot.id)
            if !Task.isCancelled {
                lumiPCVoiceAvailable = voices?.contains(.roestLumi) == true
            }
        }
        .sheet(isPresented: $showPicker) {
            AgentVoicePicker(botID: bot.id, name: bot.name, inheritedVoice: bot.voice, rate: bot.voiceRate ?? 1,
                             api: api, selection: $voice, language: $language)
        }
        .sheet(isPresented: $showTasteTest) { AgentTasteTest(bot: bot, api: api, kind: .voice) }
    }
}
