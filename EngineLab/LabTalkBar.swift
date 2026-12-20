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
    @State private var owner: UUID
    @State private var thread: UUID

    init(chat: LabChat, speech: LabSpeech, capturing: Binding<Bool>, close: @escaping () -> Void) {
        self.chat = chat
        self.speech = speech
        self.close = close
        _capturing = capturing
        _owner = State(initialValue: chat.bot.id)
        _thread = State(initialValue: chat.bot.selected)
        _language = State(initialValue:chat.bot.speech.language == "en-US" ? "en-US" : "da-DK")
    }

    private var valid: Bool {
        phase == .active && chat.bot.id == owner && chat.bot.selected == thread
    }
    private var title: String {
        switch stage {
        case .idle: return "Tal med \(chat.bot.name)"
        case .capture: return mic.listening ? "Jeg lytter" : (mic.partial.isEmpty ? "Gør tale klar" : "Afslutter")
        case .review: return "Tjek din besked"
        case .waiting: return "Finder svar"
        case .playback: return speech.playing ? "Jeg taler" : "Gør svaret klar"
        }
    }

    private var mood: LabHumanMood {
        switch stage {
        case .idle: return mic.error == nil && speech.error == nil ? .idle : .failed
        case .capture: return mic.listening ? .listening : .waiting
        case .review: return .waiting
        case .waiting: return .working
        case .playback: return speech.playing ? .speaking : .answering
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var editing: Bool
    private var live: Bool { mic.listening || speech.playing }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 550 || typeSize.isAccessibilitySize
            let available = geo.size.height * (live ? 0.53 : 0.39)
            let size = min(geo.size.width, max(120, available))
            let buttonSize = min(96, max(62, geo.size.width * (compact ? 0.18 : 0.25)))
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: compact ? 8 : 14) {
                        if !editing {
                            LabTalkHero(meter: speech.meter, bot: chat.bot, mood: chat.bot.reaction(mood),
                                        size: size, animate: phase == .active && !reduced)
                                .padding(.bottom, -size * 0.1)
                        }
                        Text(title)
                            .font(.system(.title, design: .rounded, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                            .accessibilityAddTraits(.isHeader)
                        if live {
                            LabTalkWaveform(mic: mic, meter: speech.meter, listening: mic.listening,
                                            reduceMotion: reduced || chat.bot.motionLevel <= 0)
                                .id(mic.listening)
                                .frame(width: geo.size.width * 0.76, height: compact ? 36 : 58)
                        } else if mic.preparing || pending {
                            ProgressView().tint(.white)
                        }
                        details
                            .padding(.horizontal, 22)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 2)
                    }
                    .frame(width: geo.size.width)
                    .padding(.top, compact ? 0 : 6)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .frame(maxHeight: .infinity)
                actions(size: buttonSize)
                    .padding(.vertical, compact ? 10 : 24)
            }
        }
        .background { LabWallpaper().ignoresSafeArea() }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .accessibilityAction(.escape) { hangUp() }
        .onChange(of:mic.listening) { _,value in capturing = value }
        .onChange(of:mic.error) { _,error in
            if let error { captureFailed(error) }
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

    private var pending: Bool {
        switch stage {
        case .waiting, .playback: return true
        default: return false
        }
    }

    @ViewBuilder private var details: some View {
        switch stage {
        case .idle:
            VStack(spacing: 12) {
                HStack {
                    Text("Talesprog")
                    Spacer()
                    Picker("Talesprog", selection: $language) {
                        Text("Dansk").tag("da-DK")
                        Text("Engelsk (USA)").tag("en-US")
                    }.labelsHidden().tint(.white)
                }
                if chat.canTalkLocally {
                    Divider()
                    Toggle("Håndfri samtale", isOn: $handsFree).tint(.mint)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .labGlass(in: RoundedRectangle(cornerRadius: 22))
            if let error = mic.error ?? speech.error {
                Text(error).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
            } else {
                Text(!chat.canTalkLocally
                     ? "Diktér en kladde på iPhone. Vælg en lokal model og stemme uden bilag eller aktive adgange for at bruge håndfri samtale."
                     : handsFree ? "Efter en talepause sendes teksten til din lokale bot. Efter svaret åbner mikrofonen igen."
                     : "Tryk på mikrofonen for at tale. Du kan rette teksten, før du sender den.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center)
            }
        case .capture:
            if !mic.partial.isEmpty {
                Text(mic.partial).font(.subheadline).multilineTextAlignment(.center)
                    .lineLimit(3).truncationMode(.head)
            }
        case .review:
            TextField("Din besked", text: $chat.draft, axis: .vertical)
                .lineLimit(1...5).textFieldStyle(.plain)
                .focused($editing)
                .padding().labGlass(in: RoundedRectangle(cornerRadius: 18))
            Button("Brug som kladde") { end() }
                .frame(minHeight: 44).tint(.mint)
        case .waiting: EmptyView()
        case .playback: EmptyView()
        }
    }

    @ViewBuilder private func actions(size: CGFloat) -> some View {
        HStack(alignment: .top, spacing: size * 0.5) {
            switch stage {
            case .idle:
                LabTalkControl(icon: "mic.fill", title: handsFree && chat.canTalkLocally ? "Start samtale" : "Tal nu", size: size, showsTitle: true) {
                    listen()
                }.disabled(chat.busy || !chat.draft.isEmpty)
            case .capture:
                LabTalkControl(icon: "mic.fill", title: "Afslut optagelse", size: size) { mic.finish() }
                    .disabled(!mic.listening)
                    .accessibilityHint(handsFree ? "Sender den færdige tekst til den lokale bot." : "Viser teksten til gennemsyn.")
            case .review:
                if chat.canTalkLocally {
                    LabTalkControl(icon: "arrow.up", title: "Send og lyt", size: size, showsTitle: true) {
                        editing = false
                        submit()
                    }.disabled(chat.busy || chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            case .waiting:
                EmptyView()
            case .playback:
                LabTalkControl(icon: "mic.fill", title: "Afbryd og tal", size: size) { listen() }
            }
            LabTalkControl(icon: "phone.down.fill", title: "Afslut samtale", size: size, hangup: true,
                           showsTitle: stage == .idle || stage == .review) { hangUp() }
        }
        .frame(maxWidth: .infinity)
    }

    private func hangUp() {
        if case .waiting = stage, chat.busy { chat.stop() }
        end()
    }

    private func captureFailed(_ error: String) {
        guard stage == .capture else { return }
        let denied = [LabListeningPolicy.speechDenied,LabListeningPolicy.microphoneDenied].contains(error)
        let unavailable = [LabListeningPolicy.unsupported,LabListeningPolicy.offline].contains(error)
        LabMetrics.shared.mark(.speech,denied ? .denied : (unavailable ? .unavailable : .failed))
        captureID = nil
        capturing = false
        stage = .idle
        handsFree = false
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
            guard captureID == id else { return }
            guard valid, !chat.busy, chat.draft.isEmpty else { end(); return }
            captureID = nil
            capturing = false
            let trimmed = text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !trimmed.isEmpty else { stage = .idle; return }
            chat.draft = trimmed
            stage = .review
            if auto && chat.canTalkLocally { submit() }
        }
        // A missing local recognizer can reject synchronously, including
        // repeated attempts with the same error text and no SwiftUI change.
        if let error = mic.error { captureFailed(error) }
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
