#if canImport(UIKit)
import SwiftUI
import AVFoundation

@MainActor private final class LabElevenPreview: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var current: String?
    private var player: AVAudioPlayer?

    func play(_ data: Data, id: String) throws {
        stop()
        guard let next = try? AVAudioPlayer(data: data) else { throw LabElevenFailure.audio }
        next.delegate = self
        guard next.play() else { throw LabElevenFailure.audio }
        player = next
        current = id
    }

    func stop() {
        player?.stop()
        player = nil
        current = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let token = ObjectIdentifier(player)
        Task { @MainActor in
            if let active = self.player, token == ObjectIdentifier(active) { self.stop() }
        }
    }
}

@MainActor struct LabElevenView: View {
    let owner: UUID
    let choose: (LabVoiceChoice) -> Void
    let useSample: (URL) -> Void
    let saveAudio: (Data, String) throws -> Void
    var onlineAllowed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var player = LabElevenPreview()
    @State private var key = ""
    @State private var connected = false
    @State private var removeKey = false
    @State private var voices: [LabEleven.Voice] = []
    @State private var moreVoices: LabEleven.Cursor?
    @State private var samples: [String: [LabEleven.Sample]] = [:]
    @State private var pendingSample: LabEleven.Sample?
    @State private var history: [LabEleven.History] = []
    @State private var moreHistory: LabEleven.Cursor?
    @State private var operation: Task<Void, Never>?
    @State private var notice = ""
    @State private var saved = Set<String>()

    var body: some View {
        Form {
            account.disabled(operation != nil)
            if onlineAllowed && (!voices.isEmpty || moreVoices != nil) {
                catalog.disabled(operation != nil)
            }
            if connected && onlineAllowed {
                previousAudio.disabled(operation != nil)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if operation != nil {
                HStack {
                    ProgressView("Henter fra ElevenLabs")
                    Spacer()
                    Button("Annuller", role: .cancel) { operation?.cancel() }
                }.padding().background(.regularMaterial)
            }
        }
        .navigationTitle("ElevenLabs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
        }
        .onAppear { connected = LabEleven.connected(owner: owner) }
        .onDisappear { operation?.cancel(); player.stop(); key = "" }
        .onChange(of: onlineAllowed) { _, enabled in
            if !enabled {
                operation?.cancel()
                key = ""
                clearLists()
            }
        }
        .onChange(of: phase) { _, value in
            if value != .active { operation?.cancel(); player.stop(); key = "" }
        }
        .alert("ElevenLabs", isPresented: Binding(get: { !notice.isEmpty }, set: { if !$0 { notice = "" } })) {
            Button("OK") { notice = "" }
        } message: { Text(notice) }
        .confirmationDialog("Brug originalen på iPhone?", isPresented: Binding(
            get: { pendingSample != nil }, set: { if !$0 { pendingSample = nil } }),
            titleVisibility: .visible, presenting: pendingSample) { sample in
            Button("Jeg har tilladelse. Hent originalen") { loadOriginal(sample) }
            Button("Annuller", role: .cancel) {}
        } message: { sample in
            Text("Bekræft, at \(sample.name) er en originaloptagelse af din egen stemme eller en stemme, du har tilladelse til at bruge til lokal syntese. Et nyt lokalt resultat kan lyde anderledes.")
        }
    }

    private var account: some View {
        Section {
            if onlineAllowed {
                Label("Direkte fra iPhone over internet", systemImage: "network")
                Text("Din bot kan bruge en stemme fra ElevenLabs, når du godkender teksten og et eventuelt forbrug af kreditter. Lyd, du gemmer her, kan afspilles offline.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Label("Onlineadgang er slået fra", systemImage: "network.slash")
                Text("Du kan stadig afspille gemte lydklip og fjerne nøglen lokalt.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if connected {
                Label("Nøgle gemt til denne bot", systemImage: "lock.shield")
            }
            if onlineAllowed {
                SecureField(connected ? "Erstat API-nøgle" : "ElevenLabs API-nøgle", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button {
                    let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    key = ""
                    loadVoices(newKey: secret.isEmpty ? nil : secret)
                } label: {
                    Text(key.isEmpty ? "Hent mine stemmer" : "Kontrollér, gem og hent stemmer")
                }
                .disabled(!connected && key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if connected {
                Button("Fjern nøgle", role: .destructive) { removeKey = true }
                    .confirmationDialog("Fjern ElevenLabs-nøglen for denne bot?", isPresented: $removeKey,
                                        titleVisibility: .visible) {
                        Button("Fjern nøgle", role: .destructive) {
                            do {
                                try LabEleven.purge(owner: owner)
                                key = ""
                                connected = false
                                clearLists()
                            } catch { notice = error.localizedDescription }
                        }
                    } message: {
                        Text("Onlineoplæsning stoppes for denne nøgle. Dine gemte lydklip, lokale stemmer og ElevenLabs-konto bevares.")
                    }
            }
        } header: {
            Text("Konto")
        } footer: {
            if onlineAllowed {
                Text("Giv nøglen adgang til at læse stemmer. Tale og historik kræver hver sin tilladelse. Nøglen gemmes i iPhones nøglering efter kontrol. Ved nøgleskift skal du vælge stemmen igen.")
            }
        }
    }

    private var catalog: some View {
        Section {
            ForEach(voices) { voice in
                DisclosureGroup {
                    if voice.hasPreview {
                        playButton(id: voice.id, title: "Hør stemmeprøve") {
                            try await LabEleven.preview(owner: owner, voice: voice)
                        }
                    } else {
                        Text("Ingen offentlig stemmeprøve tilgængelig.").font(.footnote)
                    }
                    Button("Vælg til onlineoplæsning") {
                        player.stop()
                        choose(LabVoiceChoice(kind: .eleven, id: voice.id, name: voice.name))
                    }
                    if voice.mayHaveOriginals {
                        Button("Vis mine originaloptagelser") {
                            run {
                                samples[voice.id] = try await LabEleven.samples(owner: owner, voice: voice)
                            }
                        }
                        if let originals = samples[voice.id] {
                            if originals.isEmpty {
                                Text("Ingen originaler på op til 20 MB tilgængelige.").font(.footnote)
                            }
                            ForEach(originals) { sample in
                                Button {
                                    pendingSample = sample
                                } label: {
                                    Label("Opret lokal stemme fra \(sample.name)", systemImage: "iphone")
                                }
                            }
                        }
                    }
                } label: {
                    Label(voice.name, systemImage: "waveform")
                }
            }
            if moreVoices != nil {
                Button("Hent flere stemmer") { loadVoices(after: moreVoices) }
            }
        } header: {
            Text("Mine stemmer")
        } footer: {
            Text("Prøver hentes fra ElevenLabs’ offentlige lager hos Google uden din nøgle. Selve stemmemodellen bliver hos ElevenLabs. Lokale profiler oprettes fra egne originale optagelser.")
        }
    }

    private var previousAudio: some View {
        Section {
            Button(history.isEmpty ? "Hent liste over oplæsninger" : "Opdatér oplæsninger") { loadHistory() }
            ForEach(history) { item in
                DisclosureGroup {
                    playButton(id: item.id, title: "Lyt til klippet") {
                        try await LabEleven.download(owner: owner, item: item)
                    }
                    Button(saved.contains(item.id) ? "Gemt på iPhone" : "Gem MP3 på iPhone") {
                        run {
                            let data = try await LabEleven.download(owner: owner, item: item)
                            try saveAudio(data, item.name)
                            saved.insert(item.id)
                        }
                    }.disabled(saved.contains(item.id))
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.name)
                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if moreHistory != nil {
                Button("Hent ældre oplæsninger") { loadHistory(after: moreHistory) }
            }
        } header: {
            Text("Tidligere oplæsninger")
        } footer: {
            Text("Den valgte MP3 gemmes i bottens lydbibliotek. Her kan du også slette den lokale kopi.")
        }
    }

    private func playButton(id: String, title: String, data: @escaping @MainActor () async throws -> Data) -> some View {
        Button {
            if player.current == id { player.stop() }
            else {
                run {
                    let result = try await data()
                    guard phase == .active else { return }
                    try player.play(result, id: id)
                }
            }
        } label: {
            Label(player.current == id ? "Stop" : title, systemImage: player.current == id ? "stop.fill" : "play.fill")
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard onlineAllowed, operation == nil, phase == .active else { return }
        player.stop()
        operation = Task {
            defer { operation = nil }
            do {
                try Task.checkCancellation()
                try await action()
            } catch let problem as LabElevenFailure {
                if !Task.isCancelled { notice = problem.localizedDescription }
            } catch {
                if !Task.isCancelled { notice = "Handlingen mislykkedes. Kontrollér filen og den ledige plads." }
            }
        }
    }

    private func clearLists() {
        player.stop()
        voices = []
        samples = [:]
        history = []
        saved = []
        pendingSample = nil
        moreHistory = nil
        moreVoices = nil
    }

    private func loadVoices(newKey: String? = nil, after: LabEleven.Cursor? = nil) {
        run {
            let page = try await LabEleven.voices(owner: owner, newKey: newKey, after: after)
            if newKey != nil { clearLists() }
            connected = true
            if after == nil { voices = []; samples = [:] }
            let ids = Set(voices.map(\.id))
            voices.append(contentsOf: page.items.filter { !ids.contains($0.id) })
            moreVoices = page.next
            if voices.isEmpty && moreVoices == nil { notice = "ElevenLabs fandt ingen personlige stemmer på kontoen." }
        }
    }

    private func loadHistory(after: LabEleven.Cursor? = nil) {
        run {
            let page = try await LabEleven.history(owner: owner, after: after)
            if after == nil { history = [] }
            let ids = Set(history.map(\.id))
            history.append(contentsOf: page.items.filter { !ids.contains($0.id) })
            moreHistory = page.next
            if history.isEmpty && moreHistory == nil { notice = "Ingen tidligere oplæsninger fundet." }
        }
    }

    private func loadOriginal(_ sample: LabEleven.Sample) {
        run {
            let clip = try await LabEleven.original(owner: owner, sample: sample, authorized: true)
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("FadedAI-reference-" + UUID().uuidString)
                .appendingPathExtension(clip.ext)
            try Task.checkCancellation()
            try clip.data.write(to: file, options: [.atomic, .completeFileProtection])
            // Studio takes ownership and removes this temporary reference after use.
            useSample(file)
        }
    }
}
#endif
