import EventKit
import Foundation
import SwiftUI

enum AgentAppointmentChangeIntent {
    static func matches(_ input: String) -> Bool {
        let text = AgentActionIntent.normalize(input)
        if ["ret en flyttet aftale", "find en flyttet aftale"].contains(text) { return true }
        if text.range(of: #"^(?:(?:kan|vil) du\s+)?(?:ikke|lad være med at)\b"#, options: .regularExpression) != nil { return false }
        let mentionsChange = text.range(of: #"\b(?:flyttet|rykket|ombooket|ændret|rescheduled)\b"#, options: .regularExpression) != nil
        let mentionsAppointment = text.range(of: #"\b(?:aftale\w*|tid\w*|booking\w*|appointment\w*)\b"#, options: .regularExpression) != nil
        let wantsAction = text.range(of: #"\b(?:ret|opdat[eé]r|flyt|ryk|få styr på|ordn|find|gør|hjælp|læg)\b"#, options: .regularExpression) != nil
        return mentionsChange && mentionsAppointment && wantsAction
    }

    static func query(_ input: String) -> String {
        let text = AgentActionIntent.normalize(input)
        if let match = ["tandlægen", "værkstedet", "lægen"].first(where: { word in
            text.range(of: "\\b" + word + "\\b", options: .regularExpression) != nil
        }) { return match }
        let suffix = text.range(of: #"\b(?:fra|hos)\s+([\p{L}\p{N}][\p{L}\p{N} -]{1,68})(?=[,.?!;]|$)"#, options: .regularExpression)
        guard let suffix else { return "" }
        return String(text[suffix].dropFirst(4)).trimmingCharacters(in: .whitespaces)
    }
}

struct MailAppointmentChange: Decodable, Equatable, Identifiable {
    let id, thread, sender, subject, quote: String
    let start, oldStart, end: TimeInterval?
    var date: Date? { start.map(Date.init(timeIntervalSince1970:)) }
    var oldDate: Date? { oldStart.map(Date.init(timeIntervalSince1970:)) }
    var link: URL? {
        guard thread.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://mail.google.com/mail/#all/" + thread)
    }
}

enum PhoneAppointmentEvidence {
    private static let revision = #"(?i)\b(?:(?:aftale(?:n)?|tid(?:en)?|booking|møde(?:t)?|appointment)\s+(?:(?:er|blev|bliver|is|was|has been|nu|blevet)\s+)*(?:flyttet|rykket|ombooket|ændret|rescheduled)|vi har (?:flyttet|rykket|ombooket|ændret) (?:din|dit) (?:aftale|tid|booking|møde)|we rescheduled (?:your|the) (?:appointment|booking))\b"#
    private static let uncertain = #"(?i)\b(?:hvis|såfremt|kan|kunne|måske|forslag|ikke|if|unless|could|may|might|not|propos\w*)\b|\?"#
    private static let cancellation = #"(?i)\b(?:aflyst|aflyser|annulleret|cancelled|canceled)\b"#
    private static let quotation = #"(?i)^(?:>|-+\s*(?:original message|oprindelig meddelelse|forwarded message)|on .{1,240} wrote:|den .{1,240} skrev:)"#
    private static let previousTime = #"(?i)\b(?:fra|from|tidligere|oprindelig(?:e)?(?: tid)?|gammel tid|original(?: time)?|previously)\s*[:–-]?\s*$"#
    private static let newTime = #"(?i)\b(?:ny(?:e)? (?:tid|tidspunkt|dato)|new (?:time|date))\s*[:–-]?\s*$"#
    private static let nonAppointmentTime = #"(?i)\b(?:svarfrist|betalingsfrist|afbudsfrist|deadline|senest|reply by|pay by|check[- ]?in)\b"#
    private static let months = [
        ["januar", "january", "jan"], ["februar", "february", "feb"], ["marts", "march", "mar"], ["april", "apr"],
        ["maj", "may"], ["juni", "june", "jun"], ["juli", "july", "jul"], ["august", "aug"], ["september", "sep"],
        ["oktober", "october", "okt", "oct"], ["november", "nov"], ["december", "dec"]
    ]
    private static let slot = try! NSRegularExpression(
        pattern: #"(?i)(?<!\w)(?:(\d{4})-(\d{2})-(\d{2})|(\d{1,2})[./-](\d{1,2})[./-](\d{4})|(\d{1,2})\.?\s+("#
            + months.flatMap { $0 }.joined(separator: "|")
            + #")\.?\s+(\d{4}))(?:T|\s*,\s*|\s+)(?:(?:klokken|kl\.?|at)\s*)?(\d{1,2})[:.]([0-5]\d)(?!\w|[:.]\d)"#)
    private static let externalZone = #"(?i)^\s*(?:UTC|GMT|CET|CEST|[ECMP][DS]T\b|Z\b|[+-]\d{2}:?\d{2}|[ap]\.?m\b)"#

    static func query(_ term: String) -> String {
        let safe = term.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(8)
            .map { String($0.prefix(32)) }.joined(separator: " ")
        return "newer_than:60d -in:sent -in:trash -in:spam {\"flyttet\" \"rykket\" \"ombooket\" \"ændret\" \"rescheduled\"}"
            + (safe.isEmpty ? "" : " " + safe)
    }

    static func times(in body: String, now: Date, zone: TimeZone) -> (new: Date, old: Date?, quote: String)? {
        guard body.count <= 12_000, !body.hasPrefix("Kort uddrag fra mailen:"),
              !body.hasSuffix("Resten kan læses i Gmail.") else { return nil }
        let lines = body.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .prefix { !matches(quotation, $0) }
        let active = lines.joined(separator: "\n")
        guard !matches(cancellation, active),
              let revisionLine = lines.first(where: { matches(revision, $0) && !matches(uncertain, $0) }) else { return nil }
        var current: [Date: String] = [:]
        var previous = Set<Date>()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        for line in lines {
            for match in slot.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let range = Range(match.range, in: line) else { continue }
                let before = String(line[..<range.lowerBound])
                if matches(nonAppointmentTime, before) { continue }
                guard !matches(uncertain, line), !matches(externalZone, String(line[range.upperBound...])),
                      let value = date(from: match, in: line, calendar: calendar) else { return nil }
                if matches(previousTime, before) { previous.insert(value) }
                else if matches(revision, before) || matches(newTime, before) { current[value] = line }
                else { return nil }
            }
        }
        guard current.count == 1, previous.count <= 1, let (value, line) = current.first, value > now,
              let horizon = calendar.date(byAdding: .day, value: 540, to: now), value <= horizon else { return nil }
        let evidence = revisionLine == line ? line : revisionLine + "\n" + line
        return (value, previous.first, String(evidence.prefix(560)))
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func date(from match: NSTextCheckingResult, in text: String, calendar: Calendar) -> Date? {
        func part(_ group: Int) -> String? {
            Range(match.range(at: group), in: text).map { String(text[$0]) }
        }
        func number(_ group: Int) -> Int? { part(group).flatMap(Int.init) }
        let wordMonth = part(8).flatMap { word in months.firstIndex { $0.contains(word.lowercased()) } }.map { $0 + 1 }
        guard let year = number(1) ?? number(6) ?? number(9), let month = number(2) ?? number(5) ?? wordMonth,
              let day = number(3) ?? number(4) ?? number(7), let hour = number(10), let minute = number(11),
              (1...12).contains(month), (1...31).contains(day), (0...23).contains(hour) else { return nil }
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: 0)
        guard let value = calendar.date(from: components),
              calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: value) == components,
              let start = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: value)),
              let first = calendar.nextDate(after: start, matching: components, matchingPolicy: .strict, repeatedTimePolicy: .first),
              let last = calendar.nextDate(after: start, matching: components, matchingPolicy: .strict, repeatedTimePolicy: .last),
              first == last else { return nil }
        return value
    }

    static func received(_ row: [String: Any]) -> Date? {
        func number(_ entry: Any?) -> Double? {
            (entry as? NSNumber)?.doubleValue ?? (entry as? String).flatMap(Double.init)
        }
        if let value = number(row["internalDate"]) ?? number(row["messageTimestamp"]), value.isFinite {
            let seconds = value >= 1_000_000_000_000 ? value / 1_000 : value
            return (1_000_000_000..<5_000_000_000).contains(seconds) ? Date(timeIntervalSince1970: seconds) : nil
        }
        guard let value = row["messageTimestamp"] as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: value)
    }

    static func latestInbound(_ response: [String: Any], thread identifier: String) throws -> String? {
        let value = AgentInternetPayload.object(response)
        let thread = (value["thread"] as? [String: Any]) ?? value
        guard (thread["id"] == nil && thread["threadId"] == nil ||
               AgentInternetPayload.identifier(thread["id"] ?? thread["threadId"]) == identifier),
              thread["nextPageToken"] == nil, value["nextPageToken"] == nil,
              let rows = thread["messages"] as? [[String: Any]], rows.count <= 50 else {
            throw AgentInternetPayload.Failure.malformed
        }
        var messages: [(String, Date)] = []
        for row in rows {
            guard (row["threadId"] == nil || AgentInternetPayload.identifier(row["threadId"]) == identifier),
                  let labels = row["labelIds"] as? [String],
                  let id = AgentInternetPayload.identifier(row["messageId"] ?? row["id"]) else {
                throw AgentInternetPayload.Failure.malformed
            }
            if !Set(labels).isDisjoint(with: ["SENT", "DRAFT", "SPAM", "TRASH"]) { continue }
            guard let stamp = received(row) else { throw AgentInternetPayload.Failure.malformed }
            messages.append((id, stamp))
        }
        let sorted = messages.sorted { $0.1 > $1.1 }
        guard let first = sorted.first else { return nil }
        return sorted.dropFirst().first?.1 == first.1 ? nil : first.0
    }
}

@MainActor private enum PhoneAppointmentMail {
    static func lookup(_ client: AgentPhoneMailClient, query: String, zone: TimeZone) async throws -> [MailAppointmentChange] {
        let value = try await client.call("GMAIL_FETCH_EMAILS", [
            "user_id": "me", "query": PhoneAppointmentEvidence.query(query), "max_results": 8, "verbose": false,
            "include_payload": false, "include_spam_trash": false
        ], pinAccount: true)
        let mails = try AgentInternetPayload.mails(value)
        var seen = Set<String>()
        var changes: [MailAppointmentChange] = []
        for mail in mails {
            try Task.checkCancellation()
            let thread: String?
            if let id = mail.threadID { thread = id }
            else {
                let message = try await read(client, id: mail.id)
                guard AgentInternetPayload.identifier(message["messageId"] ?? message["id"]) == mail.id else {
                    throw AgentInternetPayload.Failure.missingMessage
                }
                thread = AgentInternetPayload.identifier(message["threadId"])
            }
            guard let thread, seen.insert(thread).inserted else { continue }
            if let change = try await latest(client, thread: thread, zone: zone) { changes.append(change) }
            if seen.count == 5 { break }
        }
        return changes
    }

    static func latest(_ client: AgentPhoneMailClient, thread: String, zone: TimeZone) async throws -> MailAppointmentChange? {
        let result = try await client.call("GMAIL_FETCH_MESSAGE_BY_THREAD_ID", [
            "user_id": "me", "thread_id": thread
        ], pinAccount: true)
        guard let id = try PhoneAppointmentEvidence.latestInbound(result, thread: thread) else { return nil }
        let row = try await read(client, id: id)
        let mail = try AgentInternetPayload.message(row, expectedID: id)
        guard mail.threadID == thread else { throw AgentInternetPayload.Failure.missingMessage }
        if let labels = row["labelIds"] as? [String], !Set(labels).isDisjoint(with: ["SENT", "DRAFT", "SPAM", "TRASH"]) {
            return nil
        }
        guard let times = PhoneAppointmentEvidence.times(in: mail.text, now: .now, zone: zone) else { return nil }
        let headers = AgentPhoneMail.headers(row)
        return .init(id: id, thread: thread, sender: String((headers["from"] ?? row["sender"] as? String ?? "").prefix(120)),
                     subject: String((headers["subject"] ?? row["subject"] as? String ?? "").prefix(180)),
                     quote: times.quote, start: times.new.timeIntervalSince1970, oldStart: times.old?.timeIntervalSince1970, end: nil)
    }

    private static func read(_ client: AgentPhoneMailClient, id: String) async throws -> [String: Any] {
        AgentInternetPayload.object(try await client.call("GMAIL_FETCH_MESSAGE_BY_MESSAGE_ID", [
            "user_id": "me", "message_id": id, "format": "full"
        ], pinAccount: true))
    }
}

@MainActor struct AgentAppointmentChange: View {
    private enum Source: Equatable {
        case phone(account: String, zone: TimeZone)
        case computer(String)
    }

    let api: LiveAPI?
    let onResult: (String, URL?) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var phoneConnection = ComposioCloudAccount.shared
    @State private var usePhone = false
    @State private var phoneSetup = false
    @State private var searchSource: Source?
    @State private var query: String
    @State private var changes: [MailAppointmentChange] = []
    @State private var selected: MailAppointmentChange?
    @State private var snapshot: AppointmentPhoneChange.Snapshot?
    @State private var eventID: String?
    @State private var reminderID: String?
    @State private var reminderChosen = false
    @State private var busy = false
    @State private var notice: String?
    @State private var confirmation = false
    @State private var receipt: String?

    init(api: LiveAPI?, prompt: String, onResult: @escaping (String, URL?) -> Void) {
        self.api = api
        self.onResult = onResult
        _query = State(initialValue: AgentAppointmentChangeIntent.query(prompt))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if receipt == nil {
                        if selected == nil, let image = MusePlace.mail.artwork {
                            MuseThumbnail(image: image, height: 124, radius: 16).accessibilityHidden(true)
                        }
                        Label(selected == nil ? "1 · Find mailen" : snapshot == nil ? "2 · Find aftalen" : "3 · Gennemgå ændringen",
                              systemImage: selected == nil ? "envelope" : "calendar")
                            .font(.headline).accessibilityAddTraits(.isHeader)
                    }
                    if api != nil && receipt == nil {
                        MuseStudioDevice(onPC: Binding(get: { !usePhone }, set: { usePhone = !$0 }))
                            .accessibilityLabel("Gmail-forbindelse").disabled(busy)
                    }
                    if let receipt {
                        FadedCard { Label(receipt, systemImage: "checkmark.circle").textSelection(.enabled) }
                    } else if onPhone && !phoneConnection.enabled {
                        Text("Find den nyeste mail på iPhone, og gennemgå ændringen, før du flytter aftalen.")
                        FadedPrimaryButton("Forbind Gmail på iPhone", icon: "link") { phoneSetup = true }
                    } else if let change = selected {
                        source(change)
                        if let snapshot { targets(snapshot, change: change) }
                        else { FadedPrimaryButton("Find aftalen på iPhone", icon: "calendar") { findTargets(change) }.disabled(busy) }
                        Button("Tilbage til mailene") { clearTargets(); selected = nil }.disabled(busy)
                    } else {
                        searchControls
                    }
                    if busy { ProgressView("Arbejder…") }
                    if let notice { Text(notice).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(FadedSpacing.edge)
            }
            .background { FadedBackground() }
            .navigationTitle("Flyttet aftale")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
            .confirmationDialog("Flyt aftale og påmindelse?", isPresented: $confirmation, titleVisibility: .visible) {
                Button("Gem ændringer") { apply() }
                Button("Annuller", role: .cancel) {}
            }
            .sheet(isPresented: $phoneSetup) { AgentPhoneConnections(api: api) }
        }
        .privacySensitive()
        .task(id: searchRoute) { await search() }
    }

    private var onPhone: Bool { api == nil || usePhone }

    private var searchRoute: String {
        if onPhone { return phoneConnection.enabled ? "phone:connected" : "phone" }
        return "pc:" + (api?.queueTargetID ?? "")
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if onPhone { FadedDetailText("Søger i din tilsluttede Gmail via iPhones internet.") }
            TextField("Søg efter afsender eller aftale", text: $query)
                .submitLabel(.search).onSubmit { Task { await search() } }
                .padding(12).fadedGlassSurface().disabled(busy)
            FadedPrimaryButton("Find flyttede aftaler", icon: "envelope.badge") { Task { await search() } }.disabled(busy)
            ForEach(changes) { change in
                Button {
                    selected = change
                    notice = nil
                } label: {
                    FadedCard {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(change.subject.isEmpty ? "Flyttet aftale" : change.subject).font(.headline)
                            Text(change.sender).font(.caption).foregroundStyle(.secondary)
                            if let date = change.date { time(date) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(.plain).disabled(busy)
            }
        }
    }

    private func source(_ change: MailAppointmentChange) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(change.subject.isEmpty ? "Flyttet aftale" : change.subject).font(.headline)
                Text(change.sender).font(.caption).foregroundStyle(.secondary)
                if let old = change.oldDate { HStack { Text("Før"); time(old) }.foregroundStyle(.secondary) }
                if let date = change.date { HStack { Text("Ny tid").bold(); time(date) } }
                Text(change.quote).font(.subheadline).textSelection(.enabled)
                if let url = change.link { Link("Åbn kilden i Gmail", destination: url) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func targets(_ snapshot: AppointmentPhoneChange.Snapshot, change: MailAppointmentChange) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if snapshot.events.isEmpty {
                Text("Jeg fandt ingen redigerbar aftale ved den gamle tid. Tjek kalenderen, og prøv igen.")
            } else {
                Text("Vælg den eksisterende aftale").font(.headline)
                ForEach(snapshot.events) { event in
                    choice(event.title, list: event.calendar, date: event.start, selected: event.id == eventID) {
                        eventID = event.id
                        reminderID = nil
                        reminderChosen = false
                    }
                }
            }
            if let event = snapshot.events.first(where: { $0.id == eventID }), let date = change.date {
                let reminders = snapshot.reminders(for: event, change: change)
                Text("Påmindelse").font(.headline)
                ForEach(reminders) { reminder in
                    choice(reminder.title, list: reminder.calendar, date: reminder.due, selected: reminder.id == reminderID) {
                        reminderID = reminder.id
                        reminderChosen = true
                    }
                }
                let newTitle = reminders.isEmpty ? "Opret en påmindelse" : "Opret en ny i stedet"
                choice(newTitle, list: "", date: nil, selected: reminderChosen && reminderID == nil) {
                    reminderID = nil
                    reminderChosen = true
                }
                if reminderChosen {
                    let due = reminders.first(where: { $0.id == reminderID })?.due
                    let next = AppointmentPhoneChange.reminderDate(oldDue: due, eventStart: event.start, newStart: date, now: .now)
                    HStack { Text("Påmind mig"); time(next) }.font(.subheadline)
                }
                FadedPrimaryButton("Gennemgå og flyt", icon: "calendar.badge.clock") { confirmation = true }
                    .disabled(busy || !reminderChosen)
            }
            Button("Find aftalen igen", systemImage: "arrow.clockwise") { findTargets(change) }.disabled(busy)
        }
    }

    private func choice(_ title: String, list: String, date: Date?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold))
                    if let date { time(date).font(.caption) }
                    if !list.isEmpty { Text(list).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            .padding(12).fadedGlassSurface()
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain).disabled(busy)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func time(_ date: Date) -> Text { Text(date.formatted(date: .abbreviated, time: .shortened)) }

    private func clearTargets() {
        snapshot = nil
        eventID = nil
        reminderID = nil
        reminderChosen = false
        notice = nil
    }

    private struct Results: Decodable { let changes: [MailAppointmentChange] }
    private struct Lookup: Encodable { let zone: String; let query: String?; let thread: String? }

    private func lookup(_ api: LiveAPI, query: String? = nil, thread: String? = nil) async throws -> [MailAppointmentChange] {
        let payload = Lookup(zone: TimeZone.current.identifier, query: query, thread: thread)
        let result: Results = try await api.moduleJSON("mail-reschedule", upload: JSONEncoder().encode(payload), timeout: 90)
        return result.changes.filter { $0.date != nil && $0.link != nil }
    }

    private func search() async {
        guard !busy, receipt == nil else { return }
        searchSource = nil
        clearTargets()
        selected = nil
        changes = []
        guard !onPhone || phoneConnection.enabled else { return }
        busy = true
        defer { busy = false }
        do {
            let result: [MailAppointmentChange]
            let source: Source
            if onPhone {
                let client = try await AgentPhoneMailClient.connect()
                let zone = TimeZone.current
                result = try await PhoneAppointmentMail.lookup(client, query: query, zone: zone)
                source = .phone(account: client.accountID, zone: zone)
            } else if let api {
                result = try await lookup(api, query: query)
                source = .computer(api.queueTargetID)
            } else { return }
            try Task.checkCancellation()
            searchSource = source
            changes = result
            if changes.count == 1 { selected = changes.first }
            if changes.isEmpty {
                notice = onPhone
                    ? "Ingen nyere mail havde én bekræftet ny tid med fuld dato og klokkeslæt. Prøv afsenderens navn."
                    : "Jeg fandt ingen nyere mail med én klar ny dato og et klokkeslæt. Prøv et andet navn."
            }
        } catch is CancellationError {} catch { show(error) }
    }

    private func findTargets(_ change: MailAppointmentChange) {
        guard !busy else { return }
        clearTargets()
        busy = true
        Task {
            defer { busy = false }
            do {
                let found = try await AppointmentPhoneChange.read(change)
                snapshot = found
                if found.events.count == 1 && (found.events[0].matchesSource || change.oldDate != nil) {
                    let event = found.events[0]
                    eventID = event.id
                    let reminders = found.reminders(for: event, change: change)
                    if reminders.count == 1 { reminderID = reminders[0].id; reminderChosen = true }
                }
            } catch { show(error) }
        }
    }

    private func apply() {
        guard let source = searchSource, let change = selected, let snapshot, let eventID, reminderChosen, !busy,
              let event = snapshot.events.first(where: { $0.id == eventID }) else { return }
        let reminder = snapshot.reminders(for: event, change: change).first(where: { $0.id == reminderID })
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                let latest: MailAppointmentChange?
                switch source {
                case .computer(let pc):
                    if !onPhone, let api, api.queueTargetID == pc {
                        latest = try await lookup(api, thread: change.thread).first
                    } else { latest = nil }
                case .phone(let account, let zone):
                    if onPhone, TimeZone.current == zone {
                        let client = try await AgentPhoneMailClient.connect()
                        if client.accountID == account {
                            latest = try await PhoneAppointmentMail.latest(client, thread: change.thread, zone: zone)
                        } else { latest = nil }
                    } else { latest = nil }
                }
                guard latest == change else {
                    clearTargets()
                    selected = nil
                    searchSource = nil
                    changes = []
                    notice = "Mailen, forbindelsen eller tidszonen har ændret sig. Find den nyeste mail igen."
                    return
                }
                try Task.checkCancellation()
                let result = try await AppointmentPhoneChange.apply(change, event: event, reminder: reminder)
                receipt = result
                onResult(result, change.link)
            } catch { show(error) }
        }
    }

    private func show(_ error: Error) {
        if case APIError.http(_, let problem) = error, let message = problem?.message { notice = message }
        else { notice = error.localizedDescription }
    }
}
