#if canImport(UIKit)
import SwiftUI

/// The mic belongs to the foreground composer only. A spoken turn goes through
/// the same chat, approval prompts and task store as a typed message.
@MainActor struct LabTalkBar: View {
    private enum Stage: Equatable { case idle, capture, review, waiting(UUID), playback(UUID) }
    @ObservedObject var chat: LabChat
    @ObservedObject var speech: LabSpeech
    @StateObject private var mic = LabListening()
    @Binding var capturing: Bool
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var stage = Stage.idle
    @State private var handsFree = false
    @State private var captureID: UUID?
    @State private var language: String
    @State private var resume: Task<Void,Never>?
    private let owner: UUID
    private let thread: UUID

    init(chat: LabChat, speech: LabSpeech, capturing: Binding<Bool>, close: @escaping () -> Void) {
        self.chat = chat
        self.speech = speech
        self.close = close
        _capturing = capturing
        owner = chat.bot.id
        thread = chat.bot.selected
        _language = State(initialValue:chat.bot.speech.language == "en-US" ? "en-US" : "da-DK")
    }

    private var valid: Bool {
        phase == .active && chat.bot.id == owner && chat.bot.selected == thread
    }
    private var title: String {
        switch stage {
        case .idle: return "Stemmesamtale"
        case .capture: return mic.listening ? "Lytter på iPhone" : "Gør tale klar"
        case .review: return "Tjek din besked"
        case .waiting: return "Venter på svar"
        case .playback: return speech.playing ? "Læser op" : "Gør svaret klar"
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Label(title,systemImage:mic.listening ? "mic.fill" : "waveform").font(.headline)
                Spacer()
                if stage == .idle {
                    Picker("Talesprog",selection:$language) {
                        Text("Dansk").tag("da-DK")
                        Text("Engelsk (USA)").tag("en-US")
                    }.labelsHidden()
                }
                Button("Luk samtale",systemImage:"xmark.circle.fill") { end() }
                    .labelStyle(.iconOnly).font(.title2).frame(minWidth:40,minHeight:40)
            }
            if let error = mic.error {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
            controls
        }
        .padding(.horizontal).padding(.bottom,12).background(.ultraThinMaterial)
        .onChange(of:mic.listening) { _,value in capturing = value }
        .onChange(of:mic.error) { _,error in
            if let error {
                let denied = [LabListeningPolicy.speechDenied,LabListeningPolicy.microphoneDenied].contains(error)
                let unavailable = [LabListeningPolicy.unsupported,LabListeningPolicy.offline].contains(error)
                LabMetrics.shared.mark(.speech,denied ? .denied : (unavailable ? .unavailable : .failed))
                captureID = nil
                stage = .idle
                handsFree = false
            }
        }
        .onChange(of:chat.voiceResponse?.turn) { _,_ in receive() }
        .onChange(of:speech.active) { _,value in
            guard value == nil, case .playback(let id) = stage else { return }
            stage = .idle
            guard speech.finishedPlayback == id, speech.error == nil, valid,
                  handsFree, chat.canTalkLocally else { return }
            // Let the speaker and the previous audio session settle before rearming.
            resume = Task {
                do { try await Task.sleep(for:.milliseconds(450)) } catch { return }
                if !Task.isCancelled, handsFree, stage == .idle { listen() }
            }
        }
        .onChange(of:phase) { _,state in
            if state == .background || (state == .inactive && mic.listening) { end() }
        }
        .onDisappear { shutdown() }
    }

    @ViewBuilder private var controls: some View {
        switch stage {
        case .idle:
            if chat.canTalkLocally {
                Toggle("Håndfri samtale",isOn:$handsFree).font(.subheadline)
                Text(handsFree ? "Efter en talepause sendes teksten til din lokale bot. Efter svaret åbner mikrofonen igen."
                               : "Talen bliver til tekst på iPhone. Du kan rette den inden afsendelse.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Diktér en kladde lokalt. Vælg en lokal chatmodel og stemme uden bilag eller aktive adgange for håndfri samtale.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button(handsFree && chat.canTalkLocally ? "Start samtale" : "Tal nu",systemImage:"mic.fill") { listen() }
                .buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(chat.busy)
        case .capture:
            if !mic.partial.isEmpty { Text(mic.partial).lineLimit(4) }
            HStack {
                Button("Færdig",systemImage:"checkmark") { mic.finish() }.disabled(!mic.listening)
                Button("Annuller",role:.cancel) { shutdown() }
                if mic.preparing { ProgressView() }
            }.buttonStyle(.bordered)
        case .review:
            TextField("Din besked",text:$chat.draft,axis:.vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
            HStack {
                if chat.canTalkLocally {
                    Button("Send og lyt",systemImage:"arrow.up") { submit() }
                        .disabled(chat.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                Button("Brug som kladde") { end() }
            }.buttonStyle(.bordered)
        case .waiting:
            Button("Stop",systemImage:"stop.circle") { chat.stop(); end() }.buttonStyle(.bordered)
        case .playback:
            HStack {
                Button("Afbryd og tal",systemImage:"mic.fill") { listen() }
                Button("Stop",systemImage:"stop.circle") { end() }
            }.buttonStyle(.bordered)
        }
    }

    private func listen() {
        guard valid, !chat.busy, chat.draft.isEmpty else { return }
        resume?.cancel()
        speech.stop()
        let id = UUID()
        captureID = id
        stage = .capture
        let auto = handsFree && chat.canTalkLocally
        mic.start(language:language) { text in
            guard captureID == id, valid, !chat.busy, chat.draft.isEmpty else { return }
            captureID = nil
            capturing = false
            let trimmed = text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !trimmed.isEmpty else { stage = .idle; return }
            chat.draft = trimmed
            stage = .review
            if auto && chat.canTalkLocally { submit() }
        }
    }
    private func submit() {
        guard valid, !chat.busy, chat.canTalkLocally else { return }
        let id = UUID()
        stage = .waiting(id)
        chat.sendFromComposer(voiceTurn:id)
        if !chat.busy { end() }
    }
    private func receive() {
        guard let response = chat.voiceResponse, stage == .waiting(response.turn) else { return }
        guard valid, chat.canTalkLocally, let id = response.answer,
              let item = chat.rows.first(where:{ $0.id == id && $0.owner == owner && $0.state == .completed }) else {
            end(); return
        }
        stage = .playback(id)
        speech.toggle(item,bot:chat.bot)
        if speech.active != id { end() }
    }
    private func shutdown() {
        captureID = nil
        handsFree = false
        resume?.cancel()
        mic.cancel()
        capturing = false
        if case .playback = stage { speech.stop() }
        stage = .idle
    }
    private func end() { shutdown(); close() }
}
#endif
