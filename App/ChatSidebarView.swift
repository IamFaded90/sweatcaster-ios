// Chat history keeps search and navigation separate from the active conversation.

import Foundation
import PhoneAgentCore
import SwiftUI

struct ChatSidebarView: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @Binding var query: String
    let mascot: String
    let sessions: [SavedAgentSession]
    let selectedID: UUID
    let isBusy: Bool
    let owner: UUID
    let marks: [UUID: ChatShelfMark]
    let changeMark: (UUID, ChatShelfAction) -> Void
    @State private var showArchive = false
    private var visibleSessions: [SavedAgentSession] {
        sessions.filter { (marks[$0.id]?.archived == true) == showArchive }
    }
    private struct ShelfRow: Identifiable {
        let session: SavedAgentSession
        let summary: ChatShelfSummary
        var id: UUID { session.id }
    }
    private func grouped(_ sessions: [SavedAgentSession]) -> [ChatShelfSummary.Group: [ShelfRow]] {
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.dateInterval(of: .day, for: now)
        let weekStart = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now))
        let rows = sessions.map { session in
            ShelfRow(session: session, summary: .scan(session.turns, bookmark: marks[session.id]?.bookmark) {
                ($0.id, $0.createdAt, $0.favorite == true)
            })
        }
        return Dictionary(grouping: rows, by: {
            $0.summary.group(pinned: marks[$0.id]?.pinned == true, today: today, weekStart: weekStart)
        }).mapValues { group in
            group.sorted { ($0.summary.latest ?? .distantPast) > ($1.summary.latest ?? .distantPast) }
        }
    }
    @State private var found: [ChatHistoryMatch] = []
    @State private var foundFor: SearchScope? = nil
    private struct SearchScope: Equatable, Sendable {
        let text: String
        let owner, session: UUID
        let included: [UUID]
        let inArchive: Bool
        let last: UUID?
        let count: Int
        let busy: Bool
    }
    let activeTurns: [ChatTurn]
    let newChat: () -> Void
    let select: (SavedAgentSession, UUID?) -> Void
    let jumpToTurn: (UUID) -> Void

    var body: some View {
        let visible = visibleSessions
        let key = SearchScope(text: searchText, owner: owner, session: selectedID,
                              included: searchText.isEmpty ? [] : visible.map(\.id), inArchive: showArchive,
                              last: activeTurns.last?.id, count: activeTurns.count, busy: isBusy)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: FadedSpacing.m) {
                historyHeader
                Picker("Samtaleliste", selection: $showArchive) {
                    Text("Samtaler").tag(false)
                    Text("Arkiv").tag(true)
                }.pickerStyle(.segmented)
                searchField
                if !key.text.isEmpty {
                    searchResults(key)
                } else if showArchive && visible.isEmpty {
                    historyEmptyState(icon: "archivebox", title: "Arkivet er tomt",
                                      detail: "Brug menuen på en samtale for at arkivere den.")
                        .transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
                } else if visible.isEmpty {
                    historyEmptyState(icon: "bubble.left.and.bubble.right", title: "Ingen samtaler endnu",
                                      detail: "Dine samtaler og kladder kommer frem her.")
                        .transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
                } else {
                    let groups = grouped(visible)
                    if visible.contains(where: { $0.id == selectedID }) { messageIndex }
                    section("Fastgjort", rows: groups[.pinned] ?? [])
                    section("Favoritter", rows: groups[.favorite] ?? [])
                    section("I dag", rows: groups[.today] ?? [])
                    section("Seneste uge", rows: groups[.week] ?? [])
                    section("Ældre", rows: groups[.earlier] ?? [])
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: showArchive)
        }
        .task(id: key) {
            guard !key.text.isEmpty else { found = []; foundFor = nil; return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            let snapshot = visible.map { (id: $0.id, turns: $0.turns) }
            let owners = Dictionary(PhoneAgentCoordinator.shared.records.map { ($0.id, $0.owner) },
                                    uniquingKeysWith: { first, _ in first })
            let main = ChatView.mainPreferenceOwnerID
            let limit = FadedSearchIndex.limit
            let work = Task.detached(priority: .userInitiated) {
                ChatHistoryMatch.find(key.text, sessions: snapshot, owner: key.owner, legacyOwner: main,
                                      taskOwners: owners, limit: limit)
            }
            let hits = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            guard !Task.isCancelled else { return }
            found = hits
            foundFor = key
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(palette.text)
        // The entire enclosing drawer already has its own FadedBackground.
    }

    private var historyHeader: some View {
        HStack(spacing: FadedSpacing.m) {
            Image(mascot).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(Circle())
                .accessibilityHidden(true)
            Button(action: newChat) {
                Label("Ny samtale", systemImage: "square.and.pencil")
                    .font(FadedTypography.action)
                    .foregroundStyle(brandGradient)
                    .padding(.horizontal, FadedSpacing.m)
                    .frame(minHeight: 44)
                    .fadedGlassSurface(border: palette.cyan.opacity(0.5))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("history-new-chat")
            .disabled(isBusy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var searchField: some View {
        HStack(spacing: FadedSpacing.s) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(brandGradient)
                .accessibilityHidden(true)
            TextField("Søg hos den valgte AI", text: Binding(
                get: { query }, set: { query = FadedSearchIndex.boundedQuery($0) }
            ))
            .textFieldStyle(.plain)
            .accessibilityIdentifier("history-search")
            .autocorrectionDisabled()
            if !query.isEmpty {
                Button("Ryd søgning", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(palette.secondary)
                    .frame(width: 44, height: 44)
            }
        }
        .padding(.leading, FadedSpacing.m)
        .padding(.trailing, FadedSpacing.s)
        .frame(minHeight: 46)
        .fadedGlassSurface()
    }

    private var brandGradient: LinearGradient {
        LinearGradient(colors: palette.isDark ? [FadedBrand.mint, FadedBrand.blue] : [palette.cyan, palette.text],
                       startPoint: .leading, endPoint: .trailing)
    }

    private func historyEmptyState(icon: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            Image(systemName: icon)
                .font(.largeTitle)
                .foregroundStyle(brandGradient)
                .accessibilityHidden(true)
            Text(title).font(FadedTypography.section)
            FadedDetailText(detail)
        }
        .padding(FadedSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fadedGlassSurface(radius: FadedRadius.card, border: palette.cyan.opacity(0.25))
    }

    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ViewBuilder private var messageIndex: some View {
        if activeTurns.count > 1 {
            DisclosureGroup("Hop til en besked") {
                ForEach(Array(activeTurns.suffix(FadedSearchIndex.limit))) { turn in
                    Button { jumpToTurn(turn.id) } label: {
                        Label(turn.prompt, systemImage: "arrow.turn.down.right")
                            .lineLimit(2).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.buttonStyle(.plain).disabled(isBusy)
                }
            }
            .padding(.horizontal, FadedSpacing.s)
            .frame(minHeight: 44, alignment: .leading)
            .fadedGlassSurface()
        }
    }

    @ViewBuilder private func searchResults(_ scope: SearchScope) -> some View {
        if foundFor != scope {
            ProgressView("Søger i beskeder…")
        } else if found.isEmpty {
            historyEmptyState(icon: "magnifyingglass", title: "Ingen beskeder fundet",
                              detail: "Prøv et andet ord eller skift AI i chatten.")
        } else {
            FadedSectionLabel("Beskeder hos den valgte AI")
            ForEach(found) { hit in
                Button {
                    guard let session = visibleSessions.first(where: { $0.id == hit.id.session }),
                          let turn = session.turns.first(where: { $0.id == hit.id.turn }),
                          AgentWorkProjection.permitsHistory(owner: owner, recordedOwner: turn.agentOwnerID,
                              taskID: turn.phoneTaskID, tasks: PhoneAgentCoordinator.shared.records,
                              legacyOwner: ChatView.mainPreferenceOwnerID) else { return }
                    select(session, hit.id.turn)
                } label: {
                    VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                        HStack {
                            Text(hit.inReply ? "Svar" : "Dig").bold()
                            Spacer()
                            if let date = hit.date { Text(date, format: .dateTime.day().month().hour().minute()) }
                            Image(systemName: "arrow.turn.down.right").accessibilityHidden(true)
                        }
                        .font(.caption).foregroundStyle(palette.secondary)
                        Text(verbatim: hit.preview).lineLimit(4).multilineTextAlignment(.leading)
                    }
                    .padding(FadedSpacing.s)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .fadedGlassSurface(radius: FadedRadius.medium)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Gå til beskeden i samtalen")
                .disabled(isBusy)
            }
        }
    }

    @ViewBuilder private func section(_ title: String, rows: [ShelfRow]) -> some View {
        if !rows.isEmpty {
            FadedSectionLabel(title).padding(.top, FadedSpacing.xs)
            ForEach(rows) { item in row(item) }
        }
    }

    private func row(_ item: ShelfRow) -> some View {
        let session = item.session
        let selected = session.id == selectedID
        let title = session.turns.first?.prompt ?? "Kladde uden titel"
        let isBranch = session.turns.first?.branchSource != nil
        let mark = marks[session.id] ?? ChatShelfMark()
        let bookmark = item.summary.bookmark
        return HStack(spacing: 4) {
            openButton(session, summary: item.summary, title: title, selected: selected, isBranch: isBranch)
            sessionMenu(session, mark: mark, bookmark: bookmark, title: title)
        }
    }

    private func openButton(_ session: SavedAgentSession, summary: ChatShelfSummary, title: String, selected: Bool, isBranch: Bool) -> some View {
        Button { select(session, nil) } label: {
            HStack(alignment: .top, spacing: FadedSpacing.s) {
                Image(systemName: summary.favorite ? "star.fill" : "bubble.left")
                    .foregroundStyle(palette.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                    Text(verbatim: title).font(FadedTypography.action).lineLimit(2).foregroundStyle(palette.text)
                    if isBranch { Label("Samtalegren", systemImage: "arrow.triangle.branch").font(.caption) }
                    if let id = session.turns.last?.phoneTaskID {
                        ChatShelfTaskStatus(id: id, owner: session.activeOwnerID ?? owner)
                    }
                    if let date = summary.latest {
                        Text(date, format: .dateTime.day().month().hour().minute())
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(FadedSpacing.s)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .fadedGlassSurface(radius: FadedRadius.medium,
                               tint: selected ? palette.cyan.opacity(0.24) : nil,
                               border: selected ? palette.cyan.opacity(0.55) : nil)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(isBusy)
    }

    private func sessionMenu(_ session: SavedAgentSession, mark: ChatShelfMark, bookmark: UUID?, title: String) -> some View {
        Menu {
            if let bookmark {
                Button("Læs videre fra bogmærke", systemImage: "bookmark.fill") { select(session, bookmark) }
            }
            if let saved = mark.bookmark {
                Button("Fjern bogmærke", systemImage: "bookmark.slash") { changeMark(session.id, .bookmark(saved)) }
            }
            if !mark.archived {
                Button(mark.pinned ? "Frigør" : "Fastgør", systemImage: mark.pinned ? "pin.slash" : "pin") {
                    changeMark(session.id, .pin)
                }
            }
            Button(mark.archived ? "Gendan i samtaler" : "Arkivér", systemImage: mark.archived ? "arrow.uturn.backward" : "archivebox") {
                changeMark(session.id, .archive)
            }
        } label: {
            Image(systemName: bookmark == nil ? "ellipsis" : "bookmark.fill")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Handlinger for \(String(title.prefix(50)))").disabled(isBusy)
    }

}

enum ChatShelfAction { case pin, archive, bookmark(UUID) }

@MainActor private struct ChatShelfTaskStatus: View {
    let id: UUID
    let owner: UUID
    @ObservedObject private var coordinator = PhoneAgentCoordinator.shared

    var body: some View {
        if let record = coordinator.records.first(where: { $0.id == id && $0.owner == owner }) {
            let title: String = switch record.state {
            case .queued: "I kø"
            case .running: "Arbejder"
            case .paused: "På pause"
            case .awaitingApproval: "Afventer godkendelse"
            case .completed: "Opgave færdig"
            case .needsHelp: "Kræver hjælp"
            }
            Text(title).font(.caption.weight(.medium))
        }
    }
}

extension ChatView {
    private static let chatShelfKey = "faded.chat.shelf.v1"

    func changeShelfMark(_ session: UUID, _ action: ChatShelfAction) {
        var next = chatShelf
        ChatShelfMark.change(&next, session: session) { mark in
            switch action {
            case .pin: mark.togglePin()
            case .archive: mark.toggleArchive()
            case .bookmark(let turn): mark.toggleBookmark(turn)
            }
        }
        saveChatShelf(next)
    }

    func toggleReadingMarker(_ turn: UUID) {
        changeShelfMark(sessionID, .bookmark(turn))
    }

    private func saveChatShelf(_ next: [UUID: ChatShelfMark]) {
        do {
            if next.isEmpty { UserDefaults.standard.removeObject(forKey: Self.chatShelfKey) }
            else { UserDefaults.standard.set(try JSONEncoder().encode(next), forKey: Self.chatShelfKey) }
            chatShelf = next
        } catch { chatNotice = "Ændringen i samtalelisten kunne ikke gemmes." }
    }

    var historySessions: [SavedAgentSession] {
        let history = archivedSessions.filter { $0.id != sessionID }
        guard !turns.isEmpty || !draft.isEmpty else { return history }
        return [currentSession(pending: task != nil)] + history
    }

    func refreshHistorySessions() {
        archivedSessions = ChatArchive.sessions()
        if let data = UserDefaults.standard.data(forKey: Self.chatShelfKey),
           let marks = try? JSONDecoder().decode([UUID: ChatShelfMark].self, from: data) {
            var live = Set(archivedSessions.map(\.id))
            live.insert(sessionID)
            let kept = marks.filter { live.contains($0.key) }
            if archivedSessions.isEmpty { chatShelf = marks }
            else if kept.count == marks.count { chatShelf = kept }
            else { saveChatShelf(kept) }
        } else { chatShelf = [:] }
    }

    @discardableResult func openConversation(_ session: SavedAgentSession) -> Bool {
        guard task == nil else { return false }
        if session.id == sessionID { return true }
        return switchConversation(to: session)
    }

    func newConversation() {
        guard task == nil else { return }
        _ = switchConversation(to: SavedAgentSession(id: UUID(), turns: [], toolSteps: [], pending: false))
    }

    func clearCurrentChat() {
        guard task == nil, outboxEntries.isEmpty else { return }
        do {
            try MigratedAppData.shared.saveChatDraft("", sessionKey: AppStorageKeys.chatSession(sessionID.uuidString))
            try ChatArchive.remove(sessionID)
        } catch {
            AppDiagnostics.record(error)
            chatNotice = "Chatten kunne ikke ryddes. Prøv igen."
            return
        }

        let empty = SavedAgentSession(id: UUID(), turns: [], toolSteps: [], pending: false,
                                      routeChoice: routeChoice, activeOwnerID: preferenceOwnerID)
        let cleared = sessionID
        if switchConversation(to: empty, checkpoint: false) {
            if chatShelf[cleared] != nil { saveChatShelf(chatShelf.filter { $0.key != cleared }) }
            activePhoneTaskID = nil
            favoritesOnly = false
            composerFocused = false
        }
    }

    func switchConversation(to session: SavedAgentSession, checkpoint: Bool = true) -> Bool {
        guard !checkpoint || checkpointConversation() else { return false }
        let opened = recoverPending(session)
        let existingDraft = MigratedAppData.shared.chatDraft(AppStorageKeys.chatSession(session.id.uuidString))
        let nextDraft = existingDraft.isEmpty ? recoveredImageDraft(from: opened, wasPending: session.pending) ?? "" : existingDraft
        guard persistCurrentSlot(opened) else { return false }

        dictation.stop()
        stopChatSpeech()
        phonePromptCache = PhonePromptCache()
        compactLocalHistory = false
        activePhoneTaskID = nil
        favoritesOnly = false
        messageJump = nil
        sessionID = opened.id
        restoreOwner(opened)
        routeChoice = opened.routeChoice ?? initialRouteChoice
        turns = opened.turns
        searchSteps = opened.toolSteps
        draft = nextDraft
        savedDraft = nextDraft
        sourceExcerpt = nil
        attachedNote = nil
        attachedQuote = nil
        documentImportTask?.cancel(); documentImportTask = nil; removeChatDocument()
        removedTurns = []
        chatNotice = nil
        busyPCTurn = nil
        inFlightAutoRoute = nil
        refreshHistorySessions()
        activateOutboxOwner()
        scrollRequest += 1
        return true
    }

    private func checkpointConversation() -> Bool {
        guard !turns.isEmpty || !draft.isEmpty || archivedSessions.contains(where: { $0.id == sessionID }) else { return true }
        do {
            let key = AppStorageKeys.chatSession(sessionID.uuidString)
            if !draft.isEmpty || !MigratedAppData.shared.chatDraft(key).isEmpty {
                try MigratedAppData.shared.saveChatDraft(draft, sessionKey: key)
            }
            if turns.isEmpty && draft.isEmpty {
                try ChatArchive.remove(sessionID)
                return true
            }
            guard ChatArchive.append(currentSession(pending: false), includeEmpty: !draft.isEmpty) else {
                chatNotice = "Samtalen kunne ikke gemmes. Prøv at skifte igen."
                return false
            }
            return true
        } catch {
            AppDiagnostics.record(error)
            chatNotice = "Kladden kunne ikke gemmes. Prøv at skifte igen."
            return false
        }
    }

    @discardableResult func save(pending: Bool? = nil) -> Bool {
        let session = currentSession(pending: pending ?? (task != nil))
        guard persistCurrentSlot(session) else { return false }
        if !session.pending, archivedSessions.contains(where: { $0.id == session.id }) {
            if turns.isEmpty && draft.isEmpty {
                do { try ChatArchive.remove(session.id) }
                catch { AppDiagnostics.record(error); chatNotice = "Historikken kunne ikke opdateres. Prøv igen." }
            } else if !ChatArchive.append(session, includeEmpty: !draft.isEmpty) {
                chatNotice = "Historikken kunne ikke opdateres. Prøv igen."
            }
            refreshHistorySessions()
        }
        return true
    }

    private func currentSession(pending: Bool) -> SavedAgentSession {
        SavedAgentSession(id: sessionID, turns: turns, toolSteps: searchSteps, pending: pending, routeChoice: routeChoice,
                          activeOwnerID: needsOwnerChoice ? nil : preferenceOwnerID)
    }

    private func restoreOwner(_ session: SavedAgentSession) {
        let owner = AgentWorkProjection.sessionOwner(saved: session.activeOwnerID,
            turns: session.turns.map { ($0.agentOwnerID, $0.phoneTaskID) }, tasks: PhoneAgentCoordinator.shared.records,
            main: Self.mainPreferenceOwnerID)
        needsOwnerChoice = owner == nil
        selectedTaskAgent = owner == Self.mainPreferenceOwnerID ? nil : owner
    }

    private func persistCurrentSlot(_ session: SavedAgentSession) -> Bool {
        do {
            let data = try JSONEncoder().encode(session)
            // Keep the legacy active slot; streaming updates it without a synchronous file write.
            UserDefaults.standard.set(data, forKey: storageKey)
            return true
        } catch {
            AppDiagnostics.record(error)
            chatNotice = "Samtalen kunne ikke gemmes. Prøv igen."
            return false
        }
    }

    func loadHistory() {
        refreshHistorySessions()
        guard let data = MigratedAppData.shared.chatSession(storageKey),
              let session = ChatArchive.decodeSession(data) else { return }
        let recovered = recoverPending(session)
        phonePromptCache = PhonePromptCache()
        sessionID = recovered.id
        restoreOwner(recovered)
        routeChoice = recovered.routeChoice ?? initialRouteChoice
        turns = recovered.turns
        searchSteps = recovered.toolSteps
        if savedDraft.isEmpty, let prompt = recoveredImageDraft(from: recovered, wasPending: session.pending) {
            savedDraft = prompt
        }

        // A queued reply can finish in the archive while a different slot still holds its placeholder.
        var repaired = session.pending
        if let archived = archivedSessions.first(where: { $0.id == sessionID }) {
            for delivered in archived.turns where delivered.source == "PC" &&
                (!delivered.reply.isEmpty || delivered.notice == "PC’en afsluttede beskeden uden svartekst.") {
                guard let placeholder = turns.first(where: { $0.id == delivered.id && $0.source == "PC" && $0.reply.isEmpty }),
                      placeholder.reply != delivered.reply || placeholder.notice != delivered.notice else { continue }
                ChatTurn.upsertOutbox(delivered, in: &turns)
                repaired = true
            }
        }
        if repaired { save() }
    }

    private func recoverPending(_ session: SavedAgentSession) -> SavedAgentSession {
        guard session.pending, !session.turns.isEmpty else { return session }
        var interrupted = session.turns
        let index = interrupted.count - 1
        if interrupted[index].imageRequest == true {
            if let name = interrupted[index].imageName, StudioImageFiles.hasSavedPNG(name) {
                interrupted[index].reply = "Billede klar."
            } else {
                interrupted[index].imageName = nil
                interrupted[index].notice = "Billedgenereringen blev afbrudt. Din beskrivelse er klar til et nyt forsøg."
            }
        } else if interrupted[index].phoneTaskID == nil {
            interrupted[index].notice = "Forbindelsen blev afbrudt, før svaret var færdigt."
        }
        return SavedAgentSession(id: session.id, turns: interrupted, toolSteps: session.toolSteps,
                                 pending: false, routeChoice: session.routeChoice, activeOwnerID: session.activeOwnerID)
    }

    private func recoveredImageDraft(from session: SavedAgentSession, wasPending: Bool) -> String? {
        guard wasPending, let last = session.turns.last, last.imageRequest == true, last.notice != nil else { return nil }
        return last.prompt
    }
}
