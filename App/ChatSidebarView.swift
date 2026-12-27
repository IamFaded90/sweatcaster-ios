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
    let sessions: [SavedAgentSession]
    let selectedID: UUID
    let isBusy: Bool
    let owner: UUID
    let marks: [UUID: ChatShelfMark]
    let changeMark: (UUID, ChatShelfAction) -> Void
    @State private var showArchive = false
    @State private var deletionTarget: SavedAgentSession?
    @State private var renameID: UUID?
    @State private var renameText = ""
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
        .confirmationDialog("Slet samtalen?", isPresented: Binding(
            get: { deletionTarget != nil }, set: { if !$0 { deletionTarget = nil } }
        ), presenting: deletionTarget) { target in
            if hasLiveTask(target) {
                Button("OK", role: .cancel) { deletionTarget = nil }
            } else {
                Button("Slet samtale", role: .destructive) {
                    deletionTarget = nil
                    changeMark(target.id, .delete)
                }
                Button("Annuller", role: .cancel) { deletionTarget = nil }
            }
        } message: { target in
            Text(deletionMessage(target))
        }
        .alert("Omdøb samtale", isPresented: Binding(
            get: { renameID != nil }, set: { if !$0 { renameID = nil } }
        )) {
            TextField("Titel på samtalen", text: $renameText)
            Button("Gem titel") {
                if let renameID { changeMark(renameID, .rename(renameText)) }
                renameID = nil
            }
            Button("Brug automatisk titel") {
                if let renameID { changeMark(renameID, .rename(nil)) }
                renameID = nil
            }
            Button("Annuller", role: .cancel) { renameID = nil }
        } message: {
            Text("Titlen vises i historikken i stedet for første besked. Ryd feltet og gem, eller brug automatisk titel, for at gå tilbage til første besked som titel.")
        }
    }

    /// Sand, mens en telefonopgave i samtalen reelt er i gang. Samme
    /// tilstande som ChatShelfTaskStatus viser i listen (i kø, arbejder,
    /// på pause, afventer godkendelse). Selve sletningen i ChatView-laget
    /// tjekker igen, før noget fjernes.
    private func hasLiveTask(_ session: SavedAgentSession) -> Bool {
        let ownerID = session.activeOwnerID ?? owner
        return session.turns.contains { turn in
            guard let id = turn.phoneTaskID else { return false }
            return PhoneAgentCoordinator.shared.records.contains {
                $0.id == id && $0.owner == ownerID &&
                    ($0.state == .queued || $0.state == .running || $0.state == .paused || $0.state == .awaitingApproval)
            }
        }
    }

    /// Ærlig omfangstekst: kun det, en session reelt ejer, loves slettet.
    /// En session ejer sine beskeder (ChatArchive), sin kladde og sin
    /// shelf-metadata. Noter er globale, genererede billeder/medier er
    /// filer i appens biblioteker, og telefonopgaver er egne poster i
    /// PhoneAgentCoordinator — ingen af delene fjernes her.
    private func deletionMessage(_ session: SavedAgentSession) -> String {
        if hasLiveTask(session) {
            return "Der kører en opgave i denne samtale lige nu (se status i listen). Stop eller vent på opgaven, før samtalen kan slettes."
        }
        var text = "Alle beskeder i samtalen og dens kladde slettes for altid. Det kan ikke fortrydes."
        if session.id == selectedID {
            text += " Samtalen er åben lige nu; den lukkes, og en ny tom samtale åbnes."
        }
        text += " Noter, filer og billeder, som er gemt andre steder i appen, slettes ikke. Opgaver, der allerede er oprettet, slettes heller ikke her."
        return text
    }

    private var historyHeader: some View {
        HStack(spacing: FadedSpacing.m) {
            FadedArtwork(.mark).frame(width: 26, height: 29)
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
        let mark = marks[session.id] ?? ChatShelfMark()
        // Brugerens egen titel vinder over den automatiske (første besked).
        let title = mark.customTitle ?? session.turns.first?.prompt ?? "Kladde uden titel"
        let isBranch = session.turns.first?.branchSource != nil
        let bookmark = item.summary.bookmark
        // Slet/omdøb bor i sessionMenu ved hver række. Der er bevidst ingen
        // swipeActions her: rækkerne bor i en LazyVStack i en ScrollView,
        // og SwiftUI hædrer kun swipeActions i en List.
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
            Button("Omdøb samtale", systemImage: "pencil") {
                renameText = mark.customTitle ?? title
                renameID = session.id
            }
            Button("Slet samtale", systemImage: "trash", role: .destructive) {
                deletionTarget = session
            }
        } label: {
            Image(systemName: bookmark == nil ? "ellipsis" : "bookmark.fill")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Handlinger for \(String(title.prefix(50)))").disabled(isBusy)
    }

}

enum ChatShelfAction { case pin, archive, bookmark(UUID), rename(String?), delete }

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
        // Slet og omdøb er ikke rene mærker: sletning rammer arkivets ejer
        // (ChatArchive), og omdøbning skriver kun titlen i shelf-metadata.
        // Begge går gennem samme changeMark-kanal som pin/arkiv/bogmærke,
        // så ChatSidebarView ikke behøver nye callbacks.
        switch action {
        case .delete:
            deleteConversation(session)
            return
        case .rename(let title):
            var next = chatShelf
            ChatShelfMark.change(&next, session: session) { $0.setCustomTitle(title) }
            saveChatShelf(next)
            return
        case .pin, .archive, .bookmark:
            break
        }
        var next = chatShelf
        ChatShelfMark.change(&next, session: session) { mark in
            switch action {
            case .pin: mark.togglePin()
            case .archive: mark.toggleArchive()
            case .bookmark(let turn): mark.toggleBookmark(turn)
            case .rename, .delete: break
            }
        }
        saveChatShelf(next)
    }

    /// Reel sletning af én samtale. Ejeren af beskederne er ChatArchive;
    /// dertil ryddes samtalens kladde (samme vej som clearCurrentChat) og
    /// dens shelf-metadata. Noter, filer/billeder i appens biblioteker og
    /// allerede oprettede opgaver røres ikke — dialogteksten i
    /// ChatSidebarView siger præcis det samme.
    func deleteConversation(_ targetID: UUID) {
        guard task == nil else {
            chatNotice = "Vent, til det igangværende svar er færdigt, før du sletter en samtale."
            return
        }
        let target = historySessions.first { $0.id == targetID } ?? archivedSessions.first { $0.id == targetID }
        if let target, conversationHasLiveTask(target) {
            chatNotice = "Samtalen har en igangværende opgave. Stop eller vent på opgaven, før samtalen kan slettes."
            return
        }
        // Samme spærre som clearCurrentChat: en PC-besked i udbakken til
        // netop denne samtale kunne ellers genskabe den ved levering.
        guard !outboxEntries.contains(where: { $0.sessionID == targetID }) else {
            chatNotice = "Samtalen har en besked i udbakken til PC. Fjern den fra udbakken, før samtalen kan slettes."
            return
        }
        do {
            try MigratedAppData.shared.saveChatDraft("", sessionKey: AppStorageKeys.chatSession(targetID.uuidString))
            try ChatArchive.remove(targetID)
        } catch {
            AppDiagnostics.record(error)
            chatNotice = "Samtalen kunne ikke slettes. Prøv igen."
            return
        }
        // Sessionslisten fletter gemte slots ind (ChatArchive.sessions()),
        // så sletningen skal også ramme slots med samme session-id —
        // ellers genopstår samtalen fra et gammelt adressebaseret slot.
        ChatArchive.removeFromSlots(targetID)
        // Scoped kladder kan ligge under ældre storageKey-/ejer-varianter
        // af draftKey-mønstret; ryd alle nøgler med samtalens id som
        // sidste led, ikke kun denne instans' egne to kombinationer.
        let draftSuffix = "." + targetID.uuidString.lowercased()
        for key in UserDefaults.standard.dictionaryRepresentation().keys
        where key.lowercased().hasSuffix(draftSuffix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        var switched = true
        if targetID == sessionID {
            // Den åbne samtale: skift til en ny tom samtale uden checkpoint,
            // så den slettede ikke gemmes igen — samme vej som clearCurrentChat.
            let empty = SavedAgentSession(id: UUID(), turns: [], toolSteps: [], pending: false,
                                          routeChoice: routeChoice, activeOwnerID: preferenceOwnerID)
            switched = switchConversation(to: empty, checkpoint: false)
            if switched {
                activePhoneTaskID = nil
                favoritesOnly = false
                composerFocused = false
            }
        } else {
            refreshHistorySessions()
        }
        // Succes meldes kun, når samtalen verificeret er væk fra den
        // flettede sessionsliste — aldrig på trods af et mislykket skift
        // eller en slot-kopi, der stadig findes.
        let stillPresent = ChatArchive.sessions().contains { $0.id == targetID }
        if switched && !stillPresent {
            if chatShelf[targetID] != nil { saveChatShelf(chatShelf.filter { $0.key != targetID }) }
            chatNotice = "Samtalen er slettet."
        } else {
            chatNotice = "Samtalen kunne ikke slettes helt — den ligger i en gemt kopi på denne iPhone. Prøv igen."
        }
    }

    private func conversationHasLiveTask(_ session: SavedAgentSession) -> Bool {
        let ownerID = session.activeOwnerID ?? preferenceOwnerID
        return session.turns.contains { turn in
            guard let id = turn.phoneTaskID else { return false }
            return PhoneAgentCoordinator.shared.records.contains {
                $0.id == id && $0.owner == ownerID &&
                    ($0.state == .queued || $0.state == .running || $0.state == .paused || $0.state == .awaitingApproval)
            }
        }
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
