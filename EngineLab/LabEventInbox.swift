import SwiftUI

struct LabEventInbox: View {
    @ObservedObject var chat: LabChat
    let openChat: () -> Void
    @State private var expanded = false
    var body: some View {
        DisclosureGroup("Mail og kalender", isExpanded: $expanded) {
            if let accounts = try? LabServices.accounts(chat.bot.id) {
                let watches = accounts.filter { $0.service == .gmail || $0.service == .googlecalendar }
                if watches.isEmpty { Text("Tilføj Gmail eller Google Kalender under Forbindelser.").font(.footnote) }
                ForEach(watches) { account in
                    LabEventWatch(owner: chat.bot.id, account: account) { prompt in
                        if !chat.draft.isEmpty { chat.draft += "\n\n" }
                        chat.draft += prompt
                        openChat()
                    }.id(account.id)
                }
            }
        }
    }
}

private struct LabEventWatch: View {
    let owner: UUID
    let account: LabServiceAccount
    let draft: (String) -> Void
    @AppStorage private var saved: Data
    @State private var notice = ""
    @Environment(\.scenePhase) private var phase
    init(owner: UUID, account: LabServiceAccount, draft: @escaping (String) -> Void) {
        self.owner = owner; self.account = account; self.draft = draft
        _saved = AppStorage(wrappedValue: Data(), "lab.watch.\(owner).\(account.id)")
    }
    private var cursor: LabEventCursor? { try? JSONDecoder().decode(LabEventCursor.self, from: saved) }
    private func persist(_ value: LabEventCursor) { if let data = try? JSONEncoder().encode(value) { saved = data } }
    private var mail: Bool { account.service == .gmail }
    var body: some View {
        VStack(alignment: .leading) {
            Toggle(mail ? "Tjek ny mail" : "Tjek kalenderaktivitet", isOn: Binding(get: { cursor != nil }, set: {
                if $0 { persist(LabEventCursor(now: Date())) } else { saved = Data() }
                notice = ""
            }))
            Text(account.label).font(.caption)
            if let current = cursor, current.pending > 0 {
                Button("Åbn kladde · \(current.pending) nye") {
                    var updated = current; updated.pending = 0; persist(updated)
                    draft(mail ? "Gennemgå nye mails i min indbakke." : "Gennemgå mine seneste kalenderaftaler.")
                }
            }
            if !notice.isEmpty { Text(notice).font(.caption) }
        }
        .task(id: phase == .active ? cursor?.consent : nil) {
            guard phase == .active, let consent = cursor?.consent else { return }
            while !Task.isCancelled, var current = cursor, current.consent == consent {
                let until = Date()
                if until.timeIntervalSince(current.checked) >= 1 {
                    do {
                        let ids = try await LabServices.eventIDs(owner: owner, account: account.id, since: current.checked, until: until)
                        guard !Task.isCancelled, let latest = cursor, latest.consent == consent else { return }
                        current = latest
                        current.complete(ids: ids, nextBoundary: ids, until: until)
                        persist(current)
                        notice = "Tjekket \(until.formatted(date: .omitted, time: .shortened))"
                    } catch { if !Task.isCancelled { notice = "Forbindelsen kunne ikke tjekkes. Prøver igen om et minut." } }
                }
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            }
        }
    }
}
