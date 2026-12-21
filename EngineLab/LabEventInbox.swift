import SwiftUI

struct LabEventInbox: View {
    @ObservedObject var chat: LabChat
    let openChat: () -> Void
    @State private var expanded = false
    var body: some View {
        DisclosureGroup("Beskedkanaler · mail og kalender", isExpanded: $expanded) {
            Text("Chatpåmindelse · /mind 15:30 Ring hjem")
            Text("Efter 20 automatiske planer pr. kanal skal du slette gamle planer for at fortsætte.").font(.caption)
            if let accounts = try? LabServices.accounts(chat.bot.id) {
                let watches = accounts.filter { $0.service == .gmail || $0.service == .googlecalendar }
                if watches.isEmpty { Text("Tilføj Gmail eller Google Kalender under Forbindelser.").font(.footnote) }
                ForEach(watches) { account in
                    LabEventWatch(owner: chat.bot.id, account: account, model: chat.current?.id) { prompt in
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
    let model: String?
    init(owner: UUID, account: LabServiceAccount, model: String?, draft: @escaping (String) -> Void) {
        self.model = model
        self.owner = owner; self.account = account; self.draft = draft
        _saved = AppStorage(wrappedValue: Data(), "lab.watch.\(owner).\(account.id)")
    }
    private var cursor: LabEventCursor? { try? JSONDecoder().decode(LabEventCursor.self, from: saved) }
    private func persist(_ value: LabEventCursor) { if let data = try? JSONEncoder().encode(value) { saved = data } }
    private var mail: Bool { account.service == .gmail }
    var body: some View {
        VStack(alignment: .leading) {
            Text(account.label).font(.headline)
            Text(mail ? "Gmail · nye beskeder" : "Google Kalender · aktivitet")
            if let current = cursor {
                Toggle("Tjek hvert minut, mens app og bot er aktive", isOn: Binding(get: { current.paused == false }, set: { enabled in
                    var next = current
                    next.configure(paused: !enabled, model: current.model, now: Date())
                    persist(next)
                }))
                Toggle("Planlæg lokal tjekliste automatisk", isOn: Binding(get: { current.model != nil }, set: { enabled in
                    var next = current
                    next.configure(paused: false, model: enabled ? model : nil, now: Date())
                    persist(next)
                })).disabled(current.paused != false || (model == nil && current.model == nil))
                Text("Ved ændring nulstilles tælleren. Automatik bruger kun antal og kræver den valgte lokale model samt tilladelse til planer.").font(.caption)
                if current.pending > 0 {
                    Button("Åbn kladde · \(current.pending) nye") {
                        var updated = current; updated.pending = 0; persist(updated)
                        draft(mail ? "Gennemgå nye mails i min indbakke." : "Gennemgå mine seneste kalenderaftaler.")
                    }
                }
                Text("Tæller fra \(current.checked.formatted())").font(.caption)
                Button("Slet kanal og tæller", role: .destructive) {
                    UserDefaults.standard.removeObject(forKey: "lab.watch.\(owner).\(account.id)")
                }
                Text("Konto, eksisterende planer og tråde bevares. Planer kan slettes under Planer.").font(.caption)
            } else {
                Text("Tjek hændelses-id’er hvert minut, mens appen og denne bot er aktive. Ved genåbning hentes siden sidste tjek.").font(.caption)
                Button("Tilføj kanal og tillad tjek") { persist(LabEventCursor(now: Date(), active: true)) }
            }
        }
        .buttonStyle(.borderless)
    }
}

extension LabChat {
    func pollEvents() async {
        let owner = bot.id
        let defaults = UserDefaults.standard
        while !Task.isCancelled, bot.id == owner {
            if bot.access.services, let accounts = try? LabServices.accounts(owner) {
                for account in accounts where account.service == .gmail || account.service == .googlecalendar {
                    guard !Task.isCancelled, bot.id == owner, bot.access.services else { return }
                    let key = "lab.watch.\(owner).\(account.id)"
                    guard let saved = defaults.data(forKey: key),
                          var cursor = try? JSONDecoder().decode(LabEventCursor.self, from: saved),
                          cursor.paused == false else { continue }
                    if let date = bot.plans?.first(where: { $0.id == cursor.consent })?.date {
                        cursor.configure(paused: false, model: cursor.model, now: date)
                    }
                    let until = Date()
                    guard until.timeIntervalSince(cursor.checked) >= 1 else { continue }
                    do {
                        let ids = try await LabServices.eventIDs(owner: owner, account: account.id, since: cursor.checked, until: until)
                        guard !Task.isCancelled, bot.id == owner, bot.access.services,
                              defaults.data(forKey: key) == saved else { continue }
                        cursor.complete(ids: ids, nextBoundary: ids, until: until)
                        if let model = cursor.model, cursor.pending > 0, bot.access.reminders, !busy,
                           (bot.plans ?? []).filter({ $0.eventAccount == account.id }).count < 20 {
                            let kind = account.service == .gmail ? "nye mails" : "kalenderhændelser"
                            let prompt = "Lav en kort tjekliste til gennemgang af \(cursor.pending) \(kind). Du har kun antallet."
                            let plan = LabPlan(id: cursor.consent, prompt: prompt, date: until, daily: false,
                                               localModel: model, eventAccount: account.id)
                            // Reuse the same batch ID if interrupted between the two persistent writes.
                            if bot.plans?.contains(where: { $0.id == plan.id }) == true ||
                                navigate({ try $0.editBot(owner) { $0.plans = ($0.plans ?? []) + [plan] } }) {
                                cursor.configure(paused: false, model: model, now: until)
                            }
                        }
                        defaults.set(try JSONEncoder().encode(cursor), forKey: key)
                    } catch {
                        if !Task.isCancelled, bot.id == owner, defaults.data(forKey: key) == saved {
                            notice = "Kanalen kunne ikke tjekkes. Prøver igen om et minut."
                        }
                    }
                }
            }
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
        }
    }
}
