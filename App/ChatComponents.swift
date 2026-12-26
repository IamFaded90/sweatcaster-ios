// Viser samtalen og håndterer chatarkiv og handlinger på beskeder.

import AVFoundation
import Foundation
import Observation
import Speech
import SwiftUI

struct ChatTurn: Identifiable, Codable, Sendable {
    var id = UUID()
    let prompt: String
    var reply = ""
    var notice: String?
    var source: String?
    var favorite: Bool?
    var createdAt: Date?
    var feedback: Int?
    var replyModelID: String?
    var imageName: String?
    var imageParentName: String?
    var imageRequest: Bool?
    var mediaJobID: UUID? = nil
    var phoneTaskID: UUID?
    var agentOwnerID: UUID?
    var attachedFileName: String?
    // Text copied into a conversation branch may be replayed locally or on
    // its original provider only. It never inherits a live task or approval.
    var branchSource: String?
    // Recorded only for attributed local Auto turns. Never inherited when
    // branching, copying a reply, or handing text to another provider.
    var specialistRole: String?
    var autoModelReason: String?
    var imageReader: String?

    func permitsReplay(to destination: String, local: String) -> Bool {
        guard let branchSource else { return true }
        return destination == local || destination == branchSource
    }

    /// Adapted from SwiftKilde/SelectedMemory.swift. Consolidate only repeated
    /// turn IDs inside one snapshot. Identical user text can be two real turns.
    static func deduplicatedHistory(_ input: [Self]) -> [Self] {
        var positions: [UUID: Int] = [:]
        var turns: [Self] = []
        for turn in input {
            guard let index = positions[turn.id] else {
                positions[turn.id] = turns.count
                turns.append(turn)
                continue
            }
            let previous = turns[index]
            guard previous.prompt == turn.prompt, previous.agentOwnerID == turn.agentOwnerID,
                  previous.mediaJobID == turn.mediaJobID, previous.phoneTaskID == turn.phoneTaskID else { continue }
            // A later placeholder must not erase a reply already in this snapshot.
            var result = turn.reply.isEmpty && !previous.reply.isEmpty ? previous : turn
            result.favorite = turn.favorite ?? previous.favorite
            result.feedback = turn.feedback ?? previous.feedback
            result.createdAt = previous.createdAt ?? turn.createdAt
            result.attachedFileName = turn.attachedFileName ?? previous.attachedFileName
            if result.replyModelID == previous.replyModelID {
                result.specialistRole = result.specialistRole ?? previous.specialistRole
                if result.source == "Telefon", previous.source == "Telefon", result.branchSource == nil {
                    result.autoModelReason = result.autoModelReason ?? previous.autoModelReason
                }
                result.imageReader = result.imageReader ?? previous.imageReader
            }
            if result.imageRequest == true && result.notice == nil {
                result.imageName = result.imageName ?? previous.imageName
                result.imageParentName = result.imageParentName ?? previous.imageParentName
            }
            turns[index] = result
        }
        return turns
    }

    @discardableResult
    static func upsertOutbox(_ turn: Self, in turns: inout [Self]) -> Bool {
        guard let index = turns.firstIndex(where: { $0.id == turn.id }) else {
            turns.append(turn)
            return true
        }
        guard turns[index].prompt == turn.prompt, turns[index].phoneTaskID == nil,
              turns[index].agentOwnerID == nil || turns[index].agentOwnerID == turn.agentOwnerID else { return false }
        turns[index].agentOwnerID = turn.agentOwnerID
        turns[index].reply = turn.reply
        turns[index].notice = turn.notice
        turns[index].source = turn.source
        turns[index].replyModelID = turn.replyModelID
        return true
    }
}

/// Session + turn rather than a message offset. As in LokalChat.samlFund
/// and Kilde/03 chat-search-worker, rank and excerpt each visible hit once.
struct ChatHistoryMatch: Identifiable, Sendable {
    struct ID: Hashable, Sendable { let session: UUID; let turn: UUID }
    let id: ID
    let preview: String
    let inReply: Bool
    let date: Date?
    let exact: Bool

    static func find(_ query: String, sessions: [(id: UUID, turns: [ChatTurn])],
                     owner: UUID, legacyOwner: UUID, taskOwners: [UUID: UUID], limit: Int) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, limit > 0 else { return [] }
        var seen = Set<ID>()
        var hits = [Self]()
        func better(_ a: Self, _ b: Self) -> Bool {
            if a.exact != b.exact { return a.exact }
            let left = a.date ?? .distantPast, right = b.date ?? .distantPast
            if left != right { return left > right }
            return a.id.turn.uuidString < b.id.turn.uuidString
        }
        for session in sessions {
            for turn in session.turns.reversed() {
                if Task.isCancelled { return [] }
                if let task = turn.phoneTaskID {
                    guard taskOwners[task] == owner else { continue }
                }
                guard (turn.agentOwnerID ?? (turn.phoneTaskID == nil ? legacyOwner : owner)) == owner else { continue }
                let id = ID(session: session.id, turn: turn.id)
                guard seen.insert(id).inserted else { continue }
                for (inReply, text) in [(false, turn.prompt), (true, turn.reply)] {
                    guard let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
                    let before = text[..<range.lowerBound].suffix(37)
                    let after = text[range.upperBound...].prefix(71)
                    let preview = (before.count > 36 ? "…" : "") + String(before.suffix(36))
                        + String(text[range]) + String(after.prefix(70)) + (after.count > 70 ? "…" : "")
                    hits.append(Self(id: id, preview: preview.replacingOccurrences(of: "\n", with: " "),
                                     inReply: inReply, date: turn.createdAt,
                                     exact: range.lowerBound == text.startIndex && range.upperBound == text.endIndex))
                    if hits.count >= 2 * limit { hits.sort(by: better); hits.removeLast(limit) }
                    break
                }
            }
        }
        return Array(hits.sorted(by: better).prefix(limit))
    }
}

struct StatsBar: View {
    let turns: Int
    let streaming: Bool

    var body: some View {
        Text(streaming ? "\(turns) beskeder · Modtager svar" : "\(turns) beskeder")
            .font(.caption)
    }
}

@MainActor @Observable final class ChatDictation {
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var tapInstalled = false
    private var sessionActive = false
    private var runID = UUID()
    private var deadline: Task<Void, Never>?
    private let offline = ChatWhisperInput()
    private var appleActive = false
    var active: Bool { appleActive || offline.phase != .idle }
    private(set) var problem: String?
    private(set) var hasTranscript = false

    func clearReview() { hasTranscript = false }

    var offlineStatus: String? {
        switch offline.phase {
        case .idle: nil
        case .starting: "Starter mikrofonen…"
        case .recording: "Optager på iPhone. Tryk Stop for at få teksten."
        case .transcribing: "Skriver det, du sagde…"
        }
    }

    var microphoneLabel: String {
        if offline.phase == .transcribing { return "Annuller transskribering" }
        return active ? "Stop diktering" : "Diktér på iPhone"
    }

    func startInChat(language: String = "da-DK", draft: @escaping () -> String, update: @escaping (String) -> Void) async {
        guard !active, !Task.isCancelled else { return }
        guard !AgentWhisper.availableModels(for: language).isEmpty else {
            let initial = draft()
            await start(language: language) { update(ChatWhisperInput.appending($0, to: initial)) }
            return
        }
        problem = nil
        clearReview()
        await offline.start(AgentWhisperCapture(), language: language) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let text) where !text.isEmpty:
                self.hasTranscript = true
                update(ChatWhisperInput.appending(text, to: draft()))
            case .success: self.problem = "Jeg kunne ikke høre nogen tale. Prøv igen."
            case .failure(let error):
                switch error {
                case LocalComputeError.lowMemory: self.problem = "Diktering mangler ledig hukommelse på telefonen."
                case LocalComputeError.busy: self.problem = "En anden lokal opgave kører. Prøv igen om lidt."
                case APIError.input: self.problem = "Tjek, at FadedAI har adgang til mikrofonen i Indstillinger."
                case is CancellationError: break
                default: self.problem = "Offline-dikteringen kunne ikke gennemføres. Prøv igen."
                }
            }
        }
    }

    func finishInput() {
        if offline.phase == .recording { offline.finish() }
        else { stop() }
    }

    func start(language: String = "da-DK", contextualStrings: [String] = [], conversation: Bool = false,
               update: @escaping (String) -> Void) async {
        guard !active else { return }
        let id = UUID()
        runID = id
        appleActive = true
        problem = nil
        hasTranscript = false
        let speechAllowed = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard runID == id else { return }
        guard !Task.isCancelled else { stop(); return }
        guard speechAllowed else {
            fail("Tillad talegenkendelse i Indstillinger, eller hent en offline-model under Stemme i en agentchat.")
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            fail("Apples diktering er ikke klar på det valgte sprog. Du kan hente en offline-model under Stemme i en agentchat.")
            return
        }
        let micAllowed = await AVAudioApplication.requestRecordPermission()
        guard runID == id else { return }
        guard !Task.isCancelled else { stop(); return }
        guard micAllowed else {
            fail("Giv FadedAI adgang til mikrofonen i Indstillinger.")
            return
        }
        do {
            MusicPlayer.shared.pause()
            let audio = AVAudioSession.sharedInstance()
            if conversation {
                try audio.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
            } else { try audio.setCategory(.record, mode: .measurement) }
            try audio.setActive(true)
            sessionActive = true
            // ReplayKit, Bluetooth and TTS may change the input format between
            // turns. A stopped engine can retain its previous hardware graph.
            let engine = AVAudioEngine()
            self.engine = engine
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.contextualStrings = Array(contextualStrings.prefix(30)).map { String($0.prefix(80)) }
            self.request = request
            self.recognizer = recognizer
            let node = engine.inputNode
            let format = node.inputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate.isFinite, format.sampleRate > 0 else {
                fail("Mikrofonen er ikke klar.")
                return
            }
            // Let AVAudioEngine use the current hardware format instead of
            // asserting a stale output format during a screen-broadcast route change.
            node.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in request.append(buffer) }
            tapInstalled = true
            recognition = recognizer.recognitionTask(with: request) { result, error in
                let text = result?.bestTranscription.formattedString
                let done = result?.isFinal == true
                let failed = error != nil
                Task { @MainActor [weak self] in
                    guard let self, self.runID == id else { return }
                    if let text {
                        self.hasTranscript = !text.isEmpty
                        update(text)
                    }
                    if done { self.stop() }
                    else if failed { self.fail("Dikteringen stoppede. Du kan prøve igen.") }
                }
            }
            try engine.start()
            deadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(55))
                guard !Task.isCancelled, let self, self.runID == id else { return }
                self.stop()
            }
        } catch { AppDiagnostics.record(error); fail("Mikrofonen kunne ikke startes.") }
    }

    func stop() {
        deadline?.cancel()
        deadline = nil
        runID = UUID()
        offline.cancel()
        appleActive = false
        engine?.stop()
        if tapInstalled {
            engine?.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine = nil
        request?.endAudio()
        recognition?.cancel()
        recognition = nil
        request = nil
        recognizer = nil
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
    }

    private func fail(_ message: String) {
        stop()
        problem = message
    }
}

struct SavedAgentSession: Codable, Sendable {
    let id: UUID
    let turns: [ChatTurn]
    let toolSteps: [String]
    let pending: Bool
    var routeChoice: ChatRouteChoice? = nil
    var activeOwnerID: UUID? = nil

    func normalizingHistory() -> Self {
        Self(id: id, turns: ChatTurn.deduplicatedHistory(turns), toolSteps: toolSteps,
             pending: pending, routeChoice: routeChoice, activeOwnerID: activeOwnerID)
    }
}

enum ChatArchive {
    static let key = AppStorageKeys.spacesChatArchiveV1

    @MainActor static func sessions() -> [SavedAgentSession] {
        let archive = MigratedAppData.shared.chatArchive()
        var seen = Set<UUID>()
        // Archive snapshots include outbox replies delivered after the conversation was closed.
        return (archive + storedSlots().filter { !$0.turns.isEmpty }).filter { seen.insert($0.id).inserted }
            .map { $0.normalizingHistory() }
    }

    @MainActor @discardableResult
    static func append(_ session: SavedAgentSession, includeEmpty: Bool = false) -> Bool {
        guard includeEmpty || !session.turns.isEmpty else { return false }
        do {
            let archive = MigratedAppData.shared.chatArchive()
            try MigratedAppData.shared.saveChatArchive([session.normalizingHistory()] + archive.filter { $0.id != session.id })
            return true
        } catch {
            AppDiagnostics.record(error)
            return false
        }
    }

    @MainActor static func remove(_ sessionID: UUID) throws {
        let archive = MigratedAppData.shared.chatArchive()
        guard archive.contains(where: { $0.id == sessionID }) else { return }
        try MigratedAppData.shared.saveChatArchive(archive.filter { $0.id != sessionID })
    }

    @MainActor static func appendOutboxTurn(_ turn: ChatTurn, to sessionID: UUID) -> Bool {
        let session = sessions().first { $0.id == sessionID }
        var turns = session?.turns ?? []
        guard ChatTurn.upsertOutbox(turn, in: &turns) else { return false }
        return append(SavedAgentSession(id: sessionID, turns: turns, toolSteps: session?.toolSteps ?? [],
                                        pending: false, routeChoice: session?.routeChoice, activeOwnerID: session?.activeOwnerID))
    }

    static func decodeSession(_ data: Data) -> SavedAgentSession? {
        let decoder = JSONDecoder()
        if let session = try? decoder.decode(SavedAgentSession.self, from: data) { return session.normalizingHistory() }
        guard let turns = try? decoder.decode([ChatTurn].self, from: data), let first = turns.first else { return nil }
        return SavedAgentSession(id: first.id, turns: ChatTurn.deduplicatedHistory(turns), toolSteps: [], pending: false)
    }

    static func turns(archived: [SavedAgentSession]? = nil) -> [ChatTurn] {
        let archive = archived ?? UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([SavedAgentSession].self, from: $0) } ?? []
        var seenSessions = Set<UUID>()
        let sessions = (archive + storedSlots()).filter { seenSessions.insert($0.id).inserted }
        var byID: [UUID: ChatTurn] = [:]
        for turn in sessions.flatMap(\.turns) {
            if let saved = byID[turn.id], !saved.reply.isEmpty || turn.reply.isEmpty { continue }
            byID[turn.id] = turn
        }
        return byID.values.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    private static func storedSlots() -> [SavedAgentSession] {
        UserDefaults.standard.dictionaryRepresentation().compactMap { name, value in
            guard name.hasPrefix(AppStorageKeys.chatSessionPrefix), name != key, let data = value as? Data else { return nil }
            return decodeSession(data)
        }
    }
}

struct AgentToolWave: View {
    let status: String
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false

    var body: some View {
        let paused = reduceMotion || calmMotion || scenePhase != .active
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: paused)) { context in
            let time = paused ? 0 : context.date.timeIntervalSinceReferenceDate * 6
            HStack(spacing: 3) {
                ForEach(0..<7, id: \.self) { index in
                    Capsule().fill(palette.lime).frame(width: 3, height: 6 + CGFloat(abs(sin(time + Double(index) * 0.8))) * 12)
                }
            }.frame(height: 20)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status)
    }
}

private struct ChatAgentActivity: View {
    let title: String
    let running: Bool
    let liveStatus: String?
    let steps: [String]
    @State private var expanded = false
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        Group {
            if steps.isEmpty {
                heading
            } else {
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: FadedSpacing.s) {
                        ForEach(steps.indices, id: \.self) { index in
                            Label {
                                Text(verbatim: steps[index])
                            } icon: {
                                Image(systemName: "circle").font(.system(size: 6)).accessibilityHidden(true)
                            }
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, FadedSpacing.edge)
                    .padding(.bottom, FadedSpacing.s)
                } label: {
                    heading.frame(minHeight: 44)
                        .accessibilityHint("Viser \(steps.count) statusopdateringer")
                }
                .tint(palette.secondary)
            }
        }
        .padding(.horizontal, FadedSpacing.s)
    }

    private var heading: some View {
        HStack(spacing: FadedSpacing.s) {
            if running { AgentToolWave(status: title).accessibilityHidden(true) }
            else { Image(systemName: "clock").accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                Text(title)
                if let liveStatus, liveStatus != title { Text(liveStatus).font(.caption) }
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(palette.secondary)
    }
}

@MainActor struct CloudModelSettings: View {
    var body: some View {
        FadedCard(accent: FadedBrand.pc) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedDetailText("Brug en xAI-nøgle til Grok. Chatforbrug kan koste penge.")
                PhoneAPIKeyForm(fixed: .grok)
            }
        }
    }
}

extension ChatView {
    var chatBrand: some View {
        HStack(spacing: FadedSpacing.s) {
            chatBrandMark
            VStack(alignment: .leading, spacing: 0) {
                Text("Chat").font(FadedTypography.section)
                    .accessibilityAddTraits(.isHeader)
                Text("FadedAI").font(.caption).foregroundStyle(palette.secondary)
            }
            .lineLimit(1)
        }
        .layoutPriority(1)
        .accessibilityElement(children: .combine)
    }

    var chatWelcome: some View {
        VStack(spacing: FadedSpacing.m) {
            if palette.isNormal {
                MusePose.phone.image.resizable().scaledToFit()
                    .frame(height: chatTypeSize.isAccessibilitySize ? 94 : 150)
                    .accessibilityHidden(true)
            }
            Text("Hvad skal vi finde på?")
                .font(palette.theme == .day ? .system(.title2, design: .serif, weight: .bold) : FadedTypography.title)
                .foregroundStyle(palette.text)
                .frame(maxWidth: .infinity, alignment: palette.theme == .faded ? .leading : .center)
                .accessibilityAddTraits(.isHeader)
            if let openDestination {
                let layout = chatTypeSize.isAccessibilitySize || palette.theme == .faded
                    ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    welcomeShortcut("Lav en sang", symbol: "music.note", artwork: MuseTool.mic.artwork) {
                        showSongStudio = true
                    }
                    welcomeShortcut("Find en film", symbol: "play.rectangle",
                                    artwork: palette.isDark ? MusePlace.cinema.darkArtwork : MusePlace.cinema.artwork) {
                        openDestination(.film)
                    }
                }
            }
            if draft.isEmpty && stagedPhoto == nil && attachedNote == nil && attachedQuote == nil {
                chatSuggestions
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, FadedSpacing.m)
    }

    private func welcomeShortcut(_ title: String, symbol: String, artwork: Image?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if palette.theme == .faded, let artwork {
                HStack(spacing: 5) {
                    Label(title, systemImage: symbol)
                        .font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                }
                .foregroundStyle(.white).padding(14)
                .frame(maxWidth: .infinity, minHeight: chatTypeSize.isAccessibilitySize ? 112 : 154, alignment: .bottomLeading)
                .background {
                    artwork.resizable().scaledToFill().accessibilityHidden(true)
                    LinearGradient(colors: [.clear, .black.opacity(0.20), .black.opacity(0.92)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .clipShape(.rect(cornerRadius: 16)).contentShape(Rectangle())
                .accessibilityHint("Åbner \(title)")
            } else {
            VStack(spacing: 0) {
                if let artwork {
                    MuseThumbnail(image: artwork, height: palette.isNormal ? 74 : 108, radius: 0)
                }
                Label(title, systemImage: symbol)
                    .font(.subheadline.bold()).foregroundStyle(palette.text)
                    .padding(.horizontal, 6).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .background(palette.card)
            .clipShape(.rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(palette.border) }
            }
        }
        .buttonStyle(MusePress())
    }

    var chatBrandFooter: some View {
        Button(action: openHome) {
            VStack(spacing: FadedSpacing.xs) {
                chatBrandMark
                Text("FadedAI est 2026")
                    .font(.caption2)
                    .foregroundStyle(palette.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hjem")
        .accessibilityIdentifier("chat-home-logo")
        .frame(maxWidth: .infinity)
        .padding(.horizontal, FadedSpacing.edge)
        .padding(.bottom, FadedSpacing.s)
    }

    private var chatBrandMark: some View {
        FadedArtwork(.mark).frame(width: 24, height: 26).accessibilityHidden(true)
    }

    @ViewBuilder var chatAgentActivity: some View {
        let steps = aiShowTools ? searchSteps : []
        if task != nil {
            let waiting = turns.last?.reply.isEmpty != false
            let model = chatRouteModelTitle ?? "AI’en"
            ChatAgentActivity(title: waiting ? "\(model) gør svaret klar…" : "\(model) skriver…", running: true,
                              liveStatus: waiting && aiShowTools ? status : nil, steps: steps)
        } else if let responseDuration, responseDuration.turnID == turns.last?.id, responseDuration.seconds > 0 {
            ChatAgentActivity(title: "Svar klar · \(responseDuration.seconds) sek.", running: false,
                              liveStatus: nil, steps: steps)
        } else if !steps.isEmpty {
            ChatAgentActivity(title: "Agentaktivitet · \(steps.count) trin", running: false,
                              liveStatus: nil, steps: steps)
        }
    }

    private var chatSuggestions: some View {
        VStack(spacing: FadedSpacing.xs) {
            chatSuggestion("Find det bedste i et FPS-klip", icon: "gamecontroller",
                           prompt: "Hjælp mig med at vurdere, hvad der gør et FPS-klip til et godt highlight.")
            Menu("Flere forslag", systemImage: "ellipsis") {
                Button("Opsummér", systemImage: "text.alignleft") {
                    useChatSuggestion("Opsummér denne tekst i tre korte punkter:\n")
                }
                Button("Brainstorm", systemImage: "lightbulb") {
                    useChatSuggestion("Giv mig fem idéer til ")
                }
            }
            .font(.caption)
            .foregroundStyle(palette.secondary)
            .frame(minHeight: 44)
        }
    }

    private func chatSuggestion(_ title: String, icon: String, prompt: String) -> some View {
        FadedChip(title, accent: palette.lime, selected: false, icon: icon) {
            useChatSuggestion(prompt)
        }
        .accessibilityHint("Sætter et forslag ind i beskedfeltet")
    }

    private func useChatSuggestion(_ prompt: String) {
        guard draft.isEmpty, task == nil else { return }
        draft = prompt
        composerFocused = true
    }

    var conversationText: String {
        turns.map { "Dig: \($0.prompt)\n\($0.source ?? "AI"): \($0.reply)" }.joined(separator: "\n\n")
    }

    var undoBar: some View {
        HStack {
            Text("Besked slettet").font(.subheadline)
            Spacer()
            Button("Fortryd", action: undoDelete).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }
        .padding(.horizontal, 12).background(palette.raised, in: RoundedRectangle(cornerRadius: 12))
    }

    private func undoDelete() {
        guard let deletion = removedTurns.popLast(), deletion.expiresAt > ContinuousClock.now,
              !turns.contains(where: { $0.id == deletion.turn.id }) else { return }
        turns.insert(deletion.turn, at: min(deletion.index, turns.count))
        save()
    }

    func expireUndo() async {
        while let expiry = removedTurns.map(\.expiresAt).min() {
            do { try await Task.sleep(until: expiry, clock: .continuous) }
            catch { AppDiagnostics.record(error); return }
            removedTurns.removeAll { $0.expiresAt <= ContinuousClock.now }
        }
    }

    func stop() { task?.cancel() }

    func localReference(for message: String) -> String? {
        let words = Set(message.lowercased().components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count >= 5 })
        guard !words.isEmpty else { return nil }
        return notes.split(whereSeparator: \.isNewline).first { line in
            let candidates = line.lowercased().components(separatedBy: CharacterSet.letters.inverted)
            return !words.isDisjoint(with: candidates)
        }.map { String($0.prefix(240)) }
    }

}
