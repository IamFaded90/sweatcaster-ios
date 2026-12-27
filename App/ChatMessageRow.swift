// Filnavn: App/ChatMessageRow.swift
// Renders each prompt and reply together with message-level actions and source attribution.

import Foundation
import ImageIO
import PhoneAgentCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChatMessageRow<ReplyActions: View, NoticeActions: View>: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    let turn: ChatTurn
    var waitingPCNotice: String? = nil
    var replyBot: VillageBot? = nil
    var mainAssistant = false
    var mediaSession: UUID? = nil
    var mediaAPI: LiveAPI? = nil
    var photo: Data? = nil
    var taskOwner: UUID? = nil
    var liveTaskAnswer = true
    var showsToolActivity = false
    var streaming = false
    let userBubbleWidth: CGFloat
    let accent: Color
    let attribution: String
    let icon: String
    let showsTime: Bool
    let showsWordCount: Bool
    let readAlong: SpeechBox.WordProgress?
    let isSpeaking: Bool
    let copyPrompt: () -> Void
    let reviseImage: (String) -> Void
    let replyActions: () -> ReplyActions
    let noticeActions: () -> NoticeActions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: FadedSpacing.xs) {
                    if !palette.isDark, showsTime, let date = turn.createdAt {
                        Text(date, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(palette.secondary)
                    }
                    if let photo { ChatPhotoPreview(data: photo) }
                    if let file = turn.attachedFileName { Label(file, systemImage: "doc.text").font(.caption).lineLimit(2) }
                    Text(turn.prompt)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 13).padding(.vertical, 9)
                        .background { ChatUserSurface() }
                        .accessibilityLabel("Dig. " + turn.prompt)
                        .accessibilityAction(named: Text("Kopiér prompt")) { copyPrompt() }
                    if palette.isDark, showsTime, let date = turn.createdAt {
                        Text(date, format: .dateTime.hour().minute())
                            .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                            .padding(.trailing, 6)
                    }
                }
                .frame(maxWidth: userBubbleWidth, alignment: .trailing)
            }
            if !turn.reply.isEmpty || turn.phoneTaskID != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if !palette.isDark || needsFullWidth {
                        HStack(spacing: 7) {
                            if palette.isDark {
                                replyPortrait
                            } else {
                                FadedArtwork(.mark).frame(width: 19, height: 21)
                            }
                            Text(palette.isDark ? (replyBot?.name ?? "FadedAI") : "FadedAI")
                                .font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
                        }
                    }
                    if turn.source == "Telefon", turn.branchSource == nil, turn.specialistRole != nil,
                       let reason = turn.autoModelReason, turn.notice == nil {
                        DisclosureGroup("Hvorfor valgte Auto denne model?") {
                            Text(verbatim: reason).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.footnote).foregroundStyle(palette.secondary)
                    }
                    if palette.isDark && !needsFullWidth {
                        HStack(alignment: .top, spacing: 8) {
                            replyPortrait
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(replyBot?.name ?? "FadedAI")
                                .accessibilityAddTraits(.isHeader)
                            answerBubble
                        }
                    } else {
                        answerBubble
                    }
                    if turn.mediaJobID == nil && turn.imageName == nil {
                        let stack = typeSize.isAccessibilitySize || userBubbleWidth < 252
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                            : AnyLayout(HStackLayout(spacing: 8))
                        stack { answerControls }.tint(palette.iris)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(palette.text)
            }
            if let notice = turn.notice {
                FadedCard(accent: turn.source == "PC" && notice == "Venter på PC" ? accent : palette.coral) {
                    VStack(alignment: .leading, spacing: FadedSpacing.s) {
                        Text(waitingPCNotice ?? notice)
                        noticeActions()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Keep the entire width for media, task cards, narrow displays and Dynamic Type.
    private var needsFullWidth: Bool {
        typeSize.isAccessibilitySize || userBubbleWidth < 252 || turn.mediaJobID != nil ||
        turn.imageName != nil || turn.phoneTaskID != nil
    }

    private var replyPortrait: some View {
        ChatReplyPortrait(bot: replyBot, main: mainAssistant)
    }

    @ViewBuilder private var answerBubble: some View {
        if palette.theme == .faded && (turn.mediaJobID != nil || turn.imageName != nil) {
            answerContent
        } else {
        answerContent
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background { ChatAssistantSurface() }
            .overlay(alignment: .leading) {
                if isSpeaking { ChatReplyStripe(speaking: true).padding(.vertical, 10) }
            }
        }
    }

    private var answerContent: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if let id = turn.mediaJobID, let taskOwner, taskOwner == turn.agentOwnerID, let mediaSession {
                ChatMediaResult(id: id, owner: taskOwner, thread: mediaSession, api: mediaAPI).id(id)
            } else if let name = turn.imageName {
                ChatGeneratedImage(name: name, revise: { reviseImage(name) })
                if turn.imageParentName != nil {
                    Text("Ny version · originalen ligger tidligere i chatten").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                if let id = turn.phoneTaskID, let taskOwner {
                    PhoneAgentTurnStatus(id: id, owner: taskOwner, fallback: turn.reply,
                                         liveAnswer: liveTaskAnswer, separateTaskButton: liveTaskAnswer,
                                         showsToolActivity: showsToolActivity)
                    if liveTaskAnswer {
                        ChatAgentTaskCards(id: id, owner: taskOwner)
                    }
                } else {
                    ChatTranscriptView(reply: turn.reply, streaming: streaming)
                    if palette.isDark && streaming && !turn.reply.isEmpty {
                        HStack(spacing: 6) {
                            if reducedMotion || calmMotion {
                                Image(systemName: "ellipsis")
                            } else {
                                ProgressView().controlSize(.mini).tint(palette.cyan)
                            }
                            Text("Skriver…")
                        }
                        .font(.caption.weight(.medium)).foregroundStyle(palette.cyan)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(palette.cyan.opacity(0.10), in: Capsule())
                        .accessibilityElement(children: .ignore).accessibilityLabel("Skriver svar")
                    }
                }
                if let readAlong { ChatReadAlong(progress: readAlong) }
            }
            replyDetails
        }
    }

    @ViewBuilder private var replyDetails: some View {
        let showWords = showsWordCount && !streaming && !turn.reply.isEmpty && turn.imageName == nil
        let showSource = !attribution.isEmpty && attribution != "AI"
        if showWords || showSource {
            let words = showWords ? "\(turn.reply.split(whereSeparator: \.isWhitespace).count) ord" : ""
            let text = showSource ? attribution + (showWords ? " · " + words : "") : words
            Label(text, systemImage: showSource ? icon : "text.alignleft")
                .font(.caption).foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var answerControls: some View {
        if liveTaskAnswer, let id = turn.phoneTaskID, let taskOwner {
            ChatInlineTaskButton(id: id, owner: taskOwner)
        }
        if !turn.reply.isEmpty || isSpeaking { replyActions() }
    }
}

/// Neutralt mærke ved svar. Maskotfiguren bor kun i Dynamic Island — aldrig ved svar i tråden.
private struct ChatReplyPortrait: View {
    let bot: VillageBot?
    let main: Bool
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        ZStack {
            Circle().fill(palette.raised)
            if main {
                FadedArtwork(.mark).frame(width: 22, height: 24)
            } else if let bot {
                VillageBotAvatar(bot: bot, size: 36, radius: 18)
            } else {
                FadedArtwork(.mark).frame(width: 22, height: 24)
            }
        }
        .frame(width: 36, height: 36).clipShape(Circle())
        .overlay { Circle().strokeBorder(palette.cyan.opacity(0.54), lineWidth: 1) }
        .shadow(color: palette.cyan.opacity(0.15), radius: 6)
    }
}

struct ChatUserSurface: View {
    var privateMode = false
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16,
                                           bottomTrailingRadius: palette.isDark ? 5 : 16, topTrailingRadius: 16)
        Group {
            if palette.isNormal {
                shape.fill(palette.text)
            } else if palette.theme == .day {
                shape.fill(palette.iris)
            } else if !privateMode && contrast != .increased {
                // Keep the bright cyan on the rim, under white type use deeper ink.
                shape.fill(LinearGradient(colors: [
                    Color(red: 0.01, green: 0.415, blue: 0.58),
                    Color(red: 0.10, green: 0.32, blue: 0.78),
                    Color(red: 0.29, green: 0.22, blue: 0.75)
                ], startPoint: .leading, endPoint: .trailing))
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [palette.cyan, palette.purple.opacity(0.6)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .shadow(color: palette.purple.opacity(0.18), radius: 8, y: 3)
            } else {
                let blue = Color(red: 0.025, green: 0.38, blue: 0.65)
                let indigo = Color(red: 0.22, green: 0.23, blue: 0.68)
                shape.fill(LinearGradient(colors: contrast == .increased ? [indigo, indigo] : [blue, indigo],
                                          startPoint: .leading, endPoint: .trailing))
            }
        }
        .overlay {
            shape.strokeBorder(privateMode ? palette.iris : palette.border,
                               lineWidth: contrast == .increased ? 2 : 1)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct ChatAssistantSurface: View {
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        if palette.isDark {
            let shape = UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 5,
                                               bottomTrailingRadius: 16, topTrailingRadius: 16)
            FadedContentMaterial(radius: 5, tint: palette.card)
                .clipShape(shape)
                .overlay {
                    shape
                        .fill(LinearGradient(colors: [.white.opacity(0.09), palette.purple.opacity(0.10)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .allowsHitTesting(false)
                }
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [palette.cyan.opacity(0.35), palette.purple.opacity(0.25)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .allowsHitTesting(false).accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.raised)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct ChatReplyStripe: View {
    var speaking = false
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        Capsule().fill(palette.iris).frame(width: speaking ? 4 : 2)
            .shadow(color: palette.iris.opacity(0.55), radius: 3)
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct ChatGlassSurface: View {
    @Environment(\.fadedPalette) private var palette
    let radius: CGFloat
    let colors: [Color]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        let gradient = LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        ZStack {
            FadedContentMaterial(radius: radius, tint: palette.card)
            shape.fill(gradient).opacity(palette.isDark ? 0.06 : 0.04)
            shape.strokeBorder(gradient).opacity(palette.isDark ? 0.20 : 0.16)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ChatGeneratedImage: View {
    @Environment(\.dynamicTypeSize) private var labelSize
    @Environment(\.fadedPalette) private var palette
    let name: String
    let revise: () -> Void
    @State private var photo: UIImage?
    @State private var file: URL?
    @State private var loaded = false
    @State private var confirmDeletion = false
    @State private var deletionFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let photo, let file {
                ChatZoomPhoto(image: photo, title: "AI-genereret billede")
                    .clipShape(.rect(cornerRadius: 12))
                    .accessibilityLabel("AI-genereret billede")
                let layout = labelSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Button(action: revise) {
                        Label("Ret i chat", systemImage: "pencil")
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(MusePress()).foregroundStyle(palette.cyan)
                    ShareLink(item: file) {
                        Label("Del", systemImage: "square.and.arrow.up")
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(MusePress()).accessibilityLabel("Del billede")
                    if labelSize < .xxLarge { Spacer(minLength: 0) }
                    Button(role: .destructive) { confirmDeletion = true } label: {
                        Label("Slet billede", systemImage: "trash").labelStyle(.iconOnly)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                }
                .font(.subheadline.weight(.semibold))
            } else if loaded {
                Text("Billedet er ikke længere i galleriet.").foregroundStyle(.secondary)
            } else {
                ProgressView("Åbner billede…")
            }
        }
        .confirmationDialog("Slet billedet fra FadedAI?", isPresented: $confirmDeletion) {
            Button("Slet billede", role: .destructive, action: deleteImage)
        }
        .alert("Billedet kunne ikke slettes", isPresented: $deletionFailed) {
            Button("OK", role: .cancel) { }
        }
        .task(id: name) {
            loaded = false
            photo = nil
            file = nil
            guard let url = StudioImageFiles.savedImage(name) else { loaded = true; return }
            let thumbnail = await Task.detached(priority: .utility) { Self.thumbnail(url) }.value
            guard !Task.isCancelled else { return }
            photo = thumbnail.map { UIImage(cgImage: $0) }
            file = url
            loaded = true
        }
    }

    private func deleteImage() {
        guard let file else { return }
        do {
            try StudioImageFiles.deleteSavedImage(file)
            photo = nil
            self.file = nil
            loaded = true
        } catch {
            AppDiagnostics.record(error)
            deletionFailed = true
        }
    }

    private nonisolated static func thumbnail(_ file: URL) -> CGImage? {
        guard let data = try? LocalFileStore.readBytes(from: file, maximumBytes: 15_000_000),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1_024
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

private struct ChatReadAlong: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var progress: SpeechBox.WordProgress

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            Label("Følg oplæsningen", systemImage: "speaker.wave.2")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.secondary)
            Text(highlightedExcerpt)
                .font(.subheadline)
                .lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(FadedSpacing.s)
        .background(palette.raised, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
    }

    private var highlightedExcerpt: AttributedString {
        guard let position = progress.position, let range = Range(position.range, in: position.text),
              !range.isEmpty else { return AttributedString("…") }
        let text = position.text
        let context = typeSize.isAccessibilitySize ? 8 : 24
        let before = text[..<range.lowerBound].suffix(context + 1)
        let after = text[range.upperBound...].prefix(context + 1)
        var excerpt = AttributedString((before.count > context ? "…" : "") + String(before.suffix(context)))
        var word = AttributedString(String(text[range]))
        word.backgroundColor = palette.iris
        word.foregroundColor = palette.onIris
        excerpt.append(word)
        excerpt.append(AttributedString(String(after.prefix(context)) + (after.count > context ? "…" : "")))
        return excerpt
    }
}

/// Delt anmodning om ægte redigering af en tur. Handlingen bor i menuen på
/// turen (ChatView-udvidelsen nedenfor), mens editoren præsenteres af
/// ChatTurnEditPresenter ved samme række — sådan undgås ny @State i
/// ChatView for denne runde. Kun turn-id'et deles; teksten bor i editoren.
@MainActor final class ChatTurnEditCenter: ObservableObject {
    static let shared = ChatTurnEditCenter()
    @Published private(set) var requestedTurnID: UUID?

    func request(_ id: UUID) { requestedTurnID = id }
    func clear(_ id: UUID) { if requestedTurnID == id { requestedTurnID = nil } }
}

/// Editor til ægte redigering: brugeren retter teksten her, og først ved
/// "Send rettet besked" afkortes historikken og den rettede prompt sendes
/// via den almindelige sendevej (se performTurnEdit i ChatView-udvidelsen).
/// Advarselsteksten er ærlig om omfanget, før noget fjernes.
private struct ChatTurnEditPresenter: View {
    let turn: ChatTurn
    let laterTurns: Int
    let attachmentWarning: Bool
    let failure: String?
    let perform: (String) -> Bool
    @ObservedObject private var center = ChatTurnEditCenter.shared
    @State private var text = ""

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .sheet(isPresented: Binding(
                get: { center.requestedTurnID == turn.id },
                set: { if !$0 { center.clear(turn.id) } }
            )) {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Din besked", text: $text, axis: .vertical)
                            .lineLimit(3...10)
                            .textFieldStyle(.roundedBorder)
                        Text("\(text.unicodeScalars.count) / 2.000 tegn")
                            .font(.caption)
                            .foregroundStyle(text.unicodeScalars.count > 2_000 ? .red : .secondary)
                        if let failure { Text(failure).foregroundStyle(.red).font(.footnote) }
                        Text(warningText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(20)
                    .navigationTitle("Redigér besked")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Annuller") { center.clear(turn.id) }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Send rettet besked") {
                                // Arket lukkes først, når redigeringen er
                                // gennemført — ved afvisning bliver arket
                                // åbent, så den rettede tekst ikke tabes.
                                if perform(text) { center.clear(turn.id) }
                            }
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.unicodeScalars.count > 2_000)
                        }
                    }
                    .onAppear { text = turn.prompt }
                }
            }
    }

    private var warningText: String {
        var text = laterTurns == 0
            ? "Når du sender, fjernes denne besked og dens svar fra samtalen, og den rettede besked sendes i stedet."
            : "Når du sender, fjernes denne besked, dens svar og \(laterTurns) senere \(laterTurns == 1 ? "tur" : "ture") fra samtalen for altid. Det kan ikke fortrydes."
        text += " Svaret laves med den model og kilde, der er valgt i chatten nu."
        if attachmentWarning {
            text += " Beskeden havde et bilag, et billede eller en opgave, som ikke kan gendannes — kun teksten sendes igen."
        }
        return text
    }
}

/// Read-only, owner-checked projection. Copy, speech and draft actions use the
/// same finished text as the current bubble, even after resuming from the journal.
@MainActor struct ChatJournalRows<Content: View>: View {
    let latest: [UUID: UUID]
    let render: ([UUID: AgentRecord]) -> Content
    @ObservedObject private var coordinator = PhoneAgentCoordinator.shared

    var body: some View {
        let records = latest.isEmpty ? [:] : coordinator.records.reduce(into: [UUID: AgentRecord]()) { result, task in
            if latest[task.id] != nil { result[task.id] = task }
        }
        render(records)
    }
}

extension ChatView {
    private func presentedTurn(_ original: ChatTurn, task: AgentRecord?) -> ChatTurn {
        guard let task, original.phoneTaskID == task.id,
              original.agentOwnerID == nil || original.agentOwnerID == task.owner else { return original }
        var turn = original
        turn.reply = task.state == .completed ? task.answer : ""
        if task.model != original.replyModelID || task.cloudProvider != nil || task.answer != original.reply {
            turn.autoModelReason = nil
        }
        if turn.notice == "Modtagelsen er stoppet." { turn.notice = nil }
        return turn
    }

    func transcriptRows(userBubbleWidth: CGFloat) -> some View {
        // Resolve once across all turns. An older favorite must not adopt a newer task answer.
        let latest = turns.reduce(into: [UUID: UUID]()) { result, turn in
            if let id = turn.phoneTaskID { result[id] = turn.id }
        }
        return ChatJournalRows(latest: latest) { records in
            ForEach(filteredTurns) { original in
                let live = original.phoneTaskID.flatMap { latest[$0] } == original.id
                let record = original.phoneTaskID.flatMap { records[$0] }
                let turn = presentedTurn(original, task: live ? record : nil)
                transcriptRow(turn, owner: turn.agentOwnerID ?? record?.owner ?? preferenceOwnerID,
                              live: live, record: live ? record : nil, userBubbleWidth: userBubbleWidth)
                    .id(turn.id)
                if turn.source == PhoneServiceAccess.statusSource, turn.agentOwnerID == preferenceOwnerID,
                   turn.id == turns.last?.id {
                    GmailStatusActions(owner: preferenceOwnerID)
                }
                if live, let record, record.owner == preferenceOwnerID,
                   original.agentOwnerID == nil || original.agentOwnerID == record.owner {
                    if record.state == .completed, record.isSharedExcerpt != true,
                       let page = verifiedPage(record), let host = page.host {
                        Link(destination: page) {
                            Label("Læst kilde · " + host, systemImage: "link")
                                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                        }.accessibilityHint("Åbn den side, som opgaven har læst")
                    }
                    PhoneServiceRepairLink(task: record, activeTurn: original.id == turns.last?.id)
                    AgentConnectPrompt(task: record)
                }
            }
        }
    }

    // Display only the exact, user-supplied page. A search snippet, model link
    // or failed read never earns a source badge.
    private func verifiedPage(_ task: AgentRecord) -> URL? {
        guard let target = AgentSharedLink.target(task), AgentSharedLink.receipt(task, for: target) != nil
        else { return nil }
        return AssistantWatchRequest.url(target)
    }

    // A resumed task can have a different model. Use its owner-bound selection
    // for the live label only. History and all actions keep the original turn.
    private func answerSource(_ turn: ChatTurn, owner: UUID, record: AgentRecord?) -> (label: String, icon: String) {
        guard let record, record.owner == owner, turn.phoneTaskID == record.id,
              turn.branchSource == nil, !record.model.isEmpty else {
            return (replyAttribution(for: turn), sourceIcon(turn.source))
        }
        var selection = turn
        selection.source = record.cloudProvider ?? "Telefon"
        selection.replyModelID = record.model
        return ("Valgt · " + replyAttribution(for: selection), record.cloudProvider == nil ? "iphone" : "cloud")
    }

    @ViewBuilder private func transcriptRow(_ turn: ChatTurn, owner: UUID, live: Bool, record: AgentRecord?, userBubbleWidth: CGFloat) -> some View {
            let reading = activeChatPlayback == .reply(turn.id)
            let source = answerSource(turn, owner: owner, record: record)
            ChatMessageRow(
                turn: turn, waitingPCNotice: waitingPCNotice(for: turn), replyBot: chatOwners.first(where: { $0.id == owner }),
                mainAssistant: owner == Self.mainPreferenceOwnerID,
                mediaSession: sessionID, mediaAPI: api as? LiveAPI, photo: sentPhotos[turn.id], taskOwner: owner,
                liveTaskAnswer: live, showsToolActivity: aiShowTools,
                streaming: task != nil && turns.last?.id == turn.id,
                userBubbleWidth: userBubbleWidth, accent: replyColor(turn.source),
                attribution: source.label, icon: source.icon,
                showsTime: aiTimestamps, showsWordCount: aiWordCount,
                readAlong: speechBox.playback == .reply(turn.id) ? speechBox.wordProgress : nil,
                isSpeaking: reading && (speechBox.isSpeaking || chatPCSpeech.playing),
                copyPrompt: { copyText(turn.prompt) },
                reviseImage: { name in
                    guard task == nil, !demo else { return }
                    do {
                        imageRevision = try .saved(name)
                        stagedPhoto = nil; attachedNote = nil; attachedQuote = nil; composerFocused = true
                        chatNotice = "Beskriv ændringen, og tryk Send."
                    } catch { chatNotice = "Billedet kunne ikke åbnes." }
                },
                replyActions: { replyActions(turn) }, noticeActions: { noticeActions(turn) }
            )
            .background {
                // Ægte redigering præsenteres ved rækken selv (se
                // ChatTurnEditPresenter). Antal senere ture og bilagsflag
                // beregnes her, hvor ChatView-tilstanden er tilgængelig,
                // så dialogteksten siger det rigtige omfang.
                let editIndex = turns.firstIndex(where: { $0.id == turn.id })
                ChatTurnEditPresenter(
                    turn: turn,
                    laterTurns: editIndex.map { turns.count - $0 - 1 } ?? 0,
                    attachmentWarning: turn.attachedFileName != nil || sentPhotos[turn.id] != nil ||
                        turn.phoneTaskID != nil || turn.mediaJobID != nil || turn.imageName != nil ||
                        turn.imageRequest == true,
                    failure: chatNotice
                ) { newPrompt in
                    performTurnEdit(turn, newPrompt: newPrompt)
                }
            }
            .contextMenu {
                quickTurnActions(turn)
                Button("Slet besked", systemImage: "trash", role: .destructive) { deleteTurn(turn.id) }
                    .disabled(task != nil || isQueued(turn))
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button("Kopiér") { copyText(turn.reply.isEmpty ? turn.prompt : turn.reply) }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Brug som kladde") { restoreDraft(turn) }.disabled(task != nil || isQueued(turn))
                Button("Ny gren") { branch(from: turn) }.disabled(task != nil || isQueued(turn))
            }
            styleSuggestion(for: turn)
    }

    // Keep connection-dependent instructions out of the saved transcript.
    private func waitingPCNotice(for turn: ChatTurn) -> String? {
        guard turn.source == "PC", turn.notice == "Venter på PC",
              let entry = outboxEntries.first(where: { $0.id == turn.id }) else { return nil }
        if activeOutboxIDs.contains(entry.id) { return "PC-beskeden behandles…" }
        guard let target = pcQueueTargetID, entry.targetID == target else {
            return "PC-forbindelsen er ændret. Beskeden sendes ikke."
        }
        guard entry.state == .waiting, entry.taskOrigin == nil,
              (entry.agentOwnerID ?? Self.mainPreferenceOwnerID) == outboxOwnerID,
              (api as? LiveAPI)?.queueTargetID == target else { return nil }
        if task != nil || !activeOutboxIDs.isEmpty { return "Afventer, at den aktuelle besked bliver færdig." }
        return "Vælg Send ventende i Udbakke til PC."
    }

    @ViewBuilder private func noticeActions(_ turn: ChatTurn) -> some View {
        if !isQueued(turn) {
            if turn.imageRequest == true {
                retryImageControls(turn)
            } else if busyPCTurn == turn.id {
                FadedSecondaryButton("Brug Telefon imens", icon: "iphone") {
                    if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { restoreDraft(turn) }
                    chooseChatModel(.phone)
                }.disabled(task != nil)
            } else if canRetryOnPhone(turn) {
                FadedSecondaryButton("Prøv igen på telefonen", icon: "arrow.clockwise") { retryOnPhone(turn) }
                    .disabled(task != nil)
            } else {
                FadedSecondaryButton("Brug som kladde", icon: "square.and.pencil") { restoreDraft(turn) }
                    .disabled(task != nil)
            }
        }
    }

    @ViewBuilder private func retryImageControls(_ turn: ChatTurn) -> some View {
        let currentDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canRetry = task == nil && stagedPhoto == nil && attachedNote == nil && attachedQuote == nil &&
            (currentDraft.isEmpty || currentDraft == turn.prompt) && (imageRevision == nil || imageRevision?.name == turn.imageParentName)
        if turn.source == "PC" && api is LiveAPI {
            FadedSecondaryButton("Prøv billedet igen på PC", icon: "arrow.clockwise") {
                retryChatImage(turn, onPC: true)
            }.disabled(!canRetry)
        }
        FadedSecondaryButton("Prøv billedet på iPhone", icon: "iphone") {
            retryChatImage(turn, onPC: false)
        }.disabled(!canRetry)
    }

    private func retryChatImage(_ turn: ChatTurn, onPC: Bool) {
        do {
            imageRevision = try turn.imageParentName.map { try ChatImageSelection.saved($0) }
            draft = turn.prompt
            generateChatImage(onPC: onPC)
        } catch { chatNotice = "Originalbilledet kan ikke åbnes. Vælg et andet billede at arbejde videre med." }
    }

    private func isQueued(_ turn: ChatTurn) -> Bool {
        outboxEntries.contains { $0.id == turn.id }
    }

    private func branch(from turn: ChatTurn) {
        guard task == nil, !ownerNeedsSelection, !isQueued(turn) else { return }
        let owner = preferenceOwnerID
        let sources = Dictionary(uniqueKeysWithValues: PhoneAgentCoordinator.shared.records
            .filter { $0.owner == owner && $0.state == .completed }
            .map { ($0.id, $0.cloudProvider ?? ReplySource.phone.rawValue) })
        let snapshot = agentScopedTurns.map { $0.id == turn.id ? turn : $0 }
        guard let text = ChatHandoff.branch(snapshot, through: turn.id, owner: owner,
                                            taskSources: sources, local: ReplySource.phone.rawValue) else {
            chatNotice = "Vælg et færdigt tekstsvar fra den aktive AI. Du kan også bruge beskeden som kladde."
            return
        }
        let session = SavedAgentSession(id: UUID(), turns: text, toolSteps: [], pending: false,
                                        routeChoice: routeChoice, activeOwnerID: owner)
        guard switchConversation(to: session) else { return }
        chatNotice = "Ny gren med \(text.count) tekstsvar. Filer og opgaver bliver i den oprindelige samtale."
        composerFocused = true
    }

    private func replyColor(_ source: String?) -> Color {
        if source?.contains("Composio") == true || source?.contains("NVIDIA") == true || source == "OpenRouter" { return palette.purple }
        return switch source ?? "" {
        case "Telefon": palette.green
        case "PC": palette.cyan
        case GrokAPI.sourceLabel, DirectCloudProvider.openAI.title, DirectCloudProvider.anthropic.title: palette.purple
        default: palette.lime
        }
    }

    @ViewBuilder private func styleSuggestion(for turn: ChatTurn) -> some View {
        if !demo, task == nil, turns.last?.id == turn.id, turn.agentOwnerID == preferenceOwnerID,
           turn.notice == nil, !turn.reply.isEmpty, turn.imageName == nil, turn.imageRequest != true,
           turn.attachedFileName == nil, sentPhotos[turn.id] == nil, turn.branchSource == nil,
           AssistantPreferenceSemantics.suggestedStyle(turn.prompt) != nil, !ownerNeedsSelection {
            ChatStyleSuggestion(prompt: turn.prompt, owner: preferenceOwnerID, ownerLabel: preferenceOwnerLabel) {
                !demo && !ownerNeedsSelection && task == nil && turns.last?.id == turn.id &&
                    turn.agentOwnerID == preferenceOwnerID
            }.id(turn.id)
        }
    }

    private var preferenceOwnerLabel: String {
        guard let selectedTaskAgent else { return "FadedAI" }
        return VillageBot.list(from: MigratedAppData.shared.villageBots)
            .first { $0.id == selectedTaskAgent }?.name ?? "denne AI"
    }

    private func replyActions(_ turn: ChatTurn) -> some View {
        let reading = activeChatPlayback == .reply(turn.id)
        return HStack(spacing: 4) {
            Button(reading ? "Stop oplæsning" : "Læs svaret op", systemImage: reading ? "stop.circle" : "speaker.wave.2") {
                if reading { stopChatSpeech() }
                else { speak(turn.reply, turnID: turn.id) }
            }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).disabled(dictation.active)
            Button("Kopiér svar", systemImage: "doc.on.doc") { copyText(turn.reply) }
                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                .disabled(turn.reply.isEmpty)
            Menu {
                quickTurnActions(turn)
                Button(turn.favorite == true ? "Fjern favorit" : "Favorit",
                       systemImage: turn.favorite == true ? "star.fill" : "star") { toggleFavorite(turn.id) }
                Button("Godt svar", systemImage: turn.feedback == 1 ? "hand.thumbsup.fill" : "hand.thumbsup") {
                    setFeedback(turn.id, value: 1)
                }
                Button("Dårligt svar", systemImage: turn.feedback == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown") {
                    setFeedback(turn.id, value: -1)
                }
                Button("Slet besked", systemImage: "trash", role: .destructive) { deleteTurn(turn.id) }
                    .disabled(task != nil || isQueued(turn))
            } label: {
                Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("Flere handlinger for svar")
        }
    }

    @ViewBuilder private func quickTurnActions(_ turn: ChatTurn) -> some View {
        let marked = chatShelf[sessionID]?.bookmark == turn.id
        Button(marked ? "Fjern bogmærke" : "Læs videre herfra",
               systemImage: marked ? "bookmark.slash" : "bookmark") {
            toggleReadingMarker(turn.id)
        }.disabled(task != nil)
        if turn.notice != nil && canRetryOnPhone(turn) {
            Button("Prøv igen på telefonen", systemImage: "arrow.clockwise") { retryOnPhone(turn) }
                .disabled(task != nil)
        }
        if turn.notice == nil, turn.imageRequest != true, !turn.reply.isEmpty {
            Button("Ny gren herfra", systemImage: "arrow.triangle.branch") { branch(from: turn) }
                .disabled(task != nil || isQueued(turn) || ownerNeedsSelection)
            Button("Regenerér svar", systemImage: "arrow.clockwise") { regenerateReply(turn) }
                .disabled(task != nil || isQueued(turn) || ownerNeedsSelection || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasComposerMaterial)
        }
        // Ægte redigering: åbner editoren ved rækken; historikken afkortes
        // først, når brugeren sender den rettede besked derfra.
        Button("Redigér besked", systemImage: "pencil.line") { ChatTurnEditCenter.shared.request(turn.id) }
            .disabled(task != nil || isQueued(turn) || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasComposerMaterial || ownerNeedsSelection)
        // Den gamle, ikke-destruktive vej beholder sit ærlige navn alle steder.
        Button("Brug som kladde", systemImage: "square.and.pencil") { restoreDraft(turn) }
            .disabled(task != nil || isQueued(turn) || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        if !demo, turn.imageRequest != true {
            Menu("Prøv med en anden model", systemImage: "arrow.clockwise") {
                ForEach(phoneRoutingCandidates, id: \.id) { option in
                    Button("iPhone · \(option.name)") {
                        retryWithModel(turn, route: .init(source: .phone, modelID: option.id, automatic: nil))
                    }
                }
                ForEach(models.filter(PCModelSelection.usable), id: \.id) { option in
                    Button("PC · \(option.label)") {
                        retryWithModel(turn, route: .init(source: .pc, modelID: option.id, automatic: nil))
                    }
                }
            }
            .disabled(task != nil || isQueued(turn) || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        Button("Kopiér besked", systemImage: "doc.on.doc") { copyText(turn.prompt) }
        if !turn.reply.isEmpty {
            if !demo {
                Button("Lav agentopgave af svar", systemImage: "person.crop.circle.badge.plus") {
                    guard !ownerNeedsSelection, agentScopedTurns.contains(where: { $0.id == turn.id }) else {
                        chatNotice = "Vælg først den AI, som svaret tilhører."
                        return
                    }
                    composerFocused = false
                    agentTaskDraft = AgentTaskDraft(session: sessionID, owner: preferenceOwnerID,
                                                    turn: turn.id, text: turn.reply)
                }.disabled(task != nil || turn.imageRequest == true)
            }
            Button("Svar med citat", systemImage: "quote.opening") { quoteReply(turn) }.disabled(task != nil || attachedQuote != nil)
            Button("Kopiér svar", systemImage: "doc.on.doc") { copyText(turn.reply) }
            ShareLink(item: turn.reply) { Label("Del svar", systemImage: "square.and.arrow.up") }
            Button("Gem uddrag som note", systemImage: "note.text") { saveReplyNote(turn.reply) }
        }
    }

    private func canRetryOnPhone(_ turn: ChatTurn) -> Bool {
        !demo && turn.imageRequest != true && turn.phoneTaskID == nil && turn.source == "Telefon" &&
            draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func retryOnPhone(_ turn: ChatTurn) {
        guard canRetryOnPhone(turn) else { return }
        let model = turn.replyModelID ?? PhoneModels.effectiveModelID(phoneModel)
        retryWithModel(turn, route: .init(source: .phone, modelID: model, automatic: nil))
    }

    private func retryWithModel(_ turn: ChatTurn, route: ResolvedRoute) {
        guard task == nil, !isQueued(turn), draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              canSend(to: route, explicit: true) else { return }
        guard !hasComposerMaterial, turn.phoneTaskID == nil, turn.attachedFileName == nil,
              sentPhotos[turn.id] == nil, turn.permitsReplay(to: route.source.rawValue, local: ReplySource.phone.rawValue),
              agentScopedTurns.contains(where: { $0.id == turn.id }) else {
            chatNotice = "Kontrollér besked, AI og vedhæftninger. Brug som kladde for at sende på ny."
            return
        }
        restoreDraft(turn)
        composerFocused = false
        send(via: route)
    }

    /// Ægte regenerér: samme prompt sendes igen med den model/kilde, der er
    /// valgt i chatten lige nu (resolvedRoute — inkl. Auto-valg beregnet på
    /// selve prompten, fordi kladden sættes først). Mekanismen er den samme
    /// som retryWithModel (restoreDraft + send(via:)), blot uden modelskift:
    /// brugeren vælger ikke en anden model her. Semantikken er som ved
    /// retryWithModel: det nye svar tilføjes som en NY tur til sidst i
    /// samtalen; det gamle svar bliver stående og erstattes ikke.
    private func regenerateReply(_ turn: ChatTurn) {
        guard task == nil, !ownerNeedsSelection, !isQueued(turn), draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard !hasComposerMaterial, turn.phoneTaskID == nil, turn.attachedFileName == nil,
              sentPhotos[turn.id] == nil, agentScopedTurns.contains(where: { $0.id == turn.id }) else {
            chatNotice = "Svaret kan ikke regenereres for denne besked. Brug som kladde for at sende teksten igen."
            return
        }
        restoreDraft(turn)
        let route = resolvedRoute
        guard turn.permitsReplay(to: route.source.rawValue, local: ReplySource.phone.rawValue) else {
            chatNotice = "Denne besked kan kun sendes igen til dens oprindelige kilde. Prompten ligger som kladde i skrivefeltet."
            return
        }
        guard canSend(to: route, explicit: true) else {
            chatNotice = "Den valgte model er ikke klar. Prompten ligger som kladde i skrivefeltet."
            return
        }
        composerFocused = false
        send(via: route)
    }

    /// Ægte redigering, udført fra ChatTurnEditPresenter: historikken
    /// afkortes fra den valgte tur (den og alt efter den fjernes reelt fra
    /// `turns` og gemmes), og den rettede prompt sendes via den almindelige
    /// sendevej med den aktuelt valgte model/kilde. Afviser send() (fx
    /// modellen er ikke klar), bliver den rettede prompt stående som
    /// kladde, mens afkortningen allerede er sket — præcis som dialogen
    /// lovede. Der er ingen fortryd-bjælke her, fordi hele tur-rækker
    /// fjernes; dialogen siger det på forhånd.
    /// Returnerer true, når redigeringen er gennemført. Ved false har
    /// editoren (ChatTurnEditPresenter) beholdt arket åbent, så den
    /// rettede tekst ikke går tabt.
    private func performTurnEdit(_ turn: ChatTurn, newPrompt: String) -> Bool {
        let cleaned = newPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard task == nil, !isQueued(turn) else {
            chatNotice = "Beskeden kan ikke redigeres, mens et svar kører eller en besked ligger i udbakken."
            return false
        }
        guard !cleaned.isEmpty, cleaned.unicodeScalars.count <= 2_000 else {
            chatNotice = "Den rettede besked skal have tekst og højst 2.000 tegn."
            return false
        }
        guard !hasComposerMaterial, draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            chatNotice = "Fjern først din nuværende kladde og eventuelle bilag, før du redigerer en besked."
            return false
        }
        guard let index = turns.firstIndex(where: { $0.id == turn.id }),
              agentScopedTurns.contains(where: { $0.id == turn.id }) else {
            chatNotice = "Beskeden findes ikke længere i denne samtale."
            return false
        }
        let affectedTasks = Set(turns[index...].compactMap(\.phoneTaskID))
        if PhoneAgentCoordinator.shared.records.contains(where: {
            affectedTasks.contains($0.id) && $0.state != .completed
        }) {
            chatNotice = "En opgave i denne eller en senere besked er stadig åben. Afslut den først, eller start en ny gren."
            return false
        }
        let visible = Set(agentScopedTurns.map(\.id))
        guard turns[index...].allSatisfy({ visible.contains($0.id) && !isQueued($0) }) else {
            chatNotice = "Der er senere beskeder i kø eller hos en anden AI. Samtalen er bevaret."
            return false
        }
        let priorDraft = draft, priorSaved = savedDraft
        draft = cleaned
        chatNotice = nil
        send(via: resolvedRoute, replacing: turn.id)
        // Rejected submissions keep the editor and its text. A separate
        // handoff (e.g. opening a studio) never truncates the thread.
        if turns.contains(where: { $0.id == turn.id }) && draft == cleaned {
            draft = priorDraft
            savedDraft = priorSaved
            if chatNotice == nil { chatNotice = "Beskeden blev ikke sendt. Prøv igen." }
            return false
        }
        return true
    }

    func acceptEdit(_ id: UUID?) {
        guard let id, let index = turns.firstIndex(where: { $0.id == id }) else { return }
        let removedIDs = Set(turns[index...].map(\.id))
        // Samme oprydning som deleteTurn: et bogmærke på en fjernet tur
        // skal ikke blive hængende i shelf-metadata.
        if let bookmark = chatShelf[sessionID]?.bookmark, removedIDs.contains(bookmark) {
            toggleReadingMarker(bookmark)
        }
        for id in removedIDs { sentPhotos.removeValue(forKey: id) }
        // Hele fortrydsstakken ryddes: afkortningen ændrer alle indekser,
        // så ingen gammel fortrydspost er gyldig bagefter — en enkeltslettet
        // tur må ikke kunne fortrydes ind i den afkortede samtale.
        removedTurns.removeAll()
        turns.removeSubrange(index...)
    }

    private func restoreDraft(_ turn: ChatTurn) {
        guard task == nil else { return }
        guard !hasComposerMaterial, draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft == turn.prompt else {
            chatNotice = "Din nuværende kladde er bevaret. Fjern den og eventuelle bilag, før du henter en anden besked."
            return
        }
        attachedNote = nil
        attachedQuote = nil
        draft = turn.prompt
        if let data = sentPhotos[turn.id], let preview = UIImage(data: data) {
            stagedPhoto = DroppedPhoto(data: data, preview: preview)
        }
        composerFocused = true
    }

    private func quoteReply(_ turn: ChatTurn) {
        guard task == nil, attachedQuote == nil, !turn.reply.isEmpty else { return }
        guard agentScopedTurns.contains(where: { $0.id == turn.id }),
              turn.permitsReplay(to: effectiveReplySource.rawValue, local: ReplySource.phone.rawValue),
              AgentWorkProjection.permitsTaskContext(turn.phoneTaskID, owner: preferenceOwnerID,
                    destination: effectiveReplySource == .phone ? nil : effectiveReplySource.rawValue,
                    tasks: PhoneAgentCoordinator.shared.records) else {
            chatNotice = "Vælg den oprindelige AI og forbindelse for at citere dette svar."
            return
        }
        attachedQuote = String(turn.reply.unicodeScalars.prefix(650))
        quoteDestination = effectiveReplySource
        composerFocused = true
    }

    func copyText(_ text: String) {
        guard !text.isEmpty else { return }
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true])
        chatNotice = "Kopieret."
    }

    private func saveReplyNote(_ reply: String) {
        let oneLine = reply.split(whereSeparator: \.isNewline).joined(separator: " ")
        let excerpt = String(oneLine.prefix(600)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !excerpt.isEmpty else { return }
        do {
            try MigratedAppData.shared.saveNotes(notes.isEmpty ? excerpt : excerpt + "\n" + notes)
            chatNotice = "Uddraget er gemt som note på telefonen."
        } catch { AppDiagnostics.record(error); chatNotice = "Noten kunne ikke gemmes." }
    }

    var filteredTurns: [ChatTurn] {
        favoritesOnly ? turns.filter { $0.favorite == true } : turns
    }

    private func toggleFavorite(_ id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].favorite = turns[index].favorite != true
        save()
    }

    private func deleteTurn(_ id: UUID) {
        guard task == nil, let index = turns.firstIndex(where: { $0.id == id }), !isQueued(turns[index]) else { return }
        if chatShelf[sessionID]?.bookmark == id { toggleReadingMarker(id) }
        removedTurns.removeAll { $0.expiresAt <= ContinuousClock.now }
        removedTurns.append(RemovedTurn(turn: turns.remove(at: index), index: index,
                                        expiresAt: ContinuousClock.now.advanced(by: .seconds(5))))
        save()
    }

    private func setFeedback(_ id: UUID, value: Int) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].feedback = turns[index].feedback == value ? nil : value
        let turn = turns[index]
        if !demo, let model = ChatHandoff.feedbackModel(turn, owner: preferenceOwnerID),
           let raw = turn.specialistRole, let role = PhoneSpecialistRole(rawValue: raw) {
            let eventID = "feedback-" + id.uuidString
            if let rating = turn.feedback, PhoneSpecialistRouter.learningEnabled, PhoneModels.isReady(model) {
                PhoneSpecialistRouter.record(role: role, modelID: model,
                                             outcome: rating == 1 ? .helpful : .corrected, eventID: eventID)
            } else {
                PhoneSpecialistRouter.retract(eventID: eventID)
            }
        }
        save()
    }

}
