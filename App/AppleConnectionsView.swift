import Contacts
import ContactsUI
import EventKit
import EventKitUI
import Foundation
import MessageUI
import SwiftUI
import UIKit
#if canImport(AlarmKit)
import AlarmKit
#endif

struct AppleConnectionsView: View {
    let onChooseNote: ((String) -> Void)?
    var api: LiveAPI? = nil
    @Environment(\.openURL) private var openURL
    @State private var composer: Composer?

    var body: some View {
        List {
            PhoneAgendaSetup(api: api)
            Section("Planlægning") {
                NavigationLink {
                    AppleScheduleView(kind: .calendar, onChooseNote: onChooseNote)
                } label: { MuseControlLabel(title: "Kalender", icon: "calendar") }
                NavigationLink {
                    AppleScheduleView(kind: .reminders, onChooseNote: onChooseNote)
                } label: { MuseControlLabel(title: "Påmindelser", icon: "list.bullet.clipboard") }
                #if canImport(AlarmKit)
                if #available(iOS 26.0, *) {
                    NavigationLink {
                        FadedAlarmView()
                    } label: { MuseControlLabel(title: "Alarmer", icon: "clock") }
                } else {
                    Label("Alarmer kræver iOS 26", systemImage: "alarm")
                        .foregroundStyle(.secondary)
                }
                #endif
                Button("Åbn Genveje", systemImage: "square.on.square") {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
            }.museRowSurface()
            Section {
                NavigationLink {
                    AppleContactView(onChooseNote: onChooseNote)
                } label: { MuseControlLabel(title: "Kontakter", icon: "person.3.fill") }
                Button { composer = .message } label: { MuseControlLabel(title: "Skriv besked", icon: "bubble.left") }
                    .disabled(!MFMessageComposeViewController.canSendText())
                Button { composer = .mail } label: { MuseControlLabel(title: "Skriv mail", icon: "envelope") }
                    .disabled(!MFMailComposeViewController.canSendMail())
            } header: {
                Text("Kontakter og kladder")
            } footer: {
                Text("Du vælger modtager og sender selv fra Apples skrivevindue.")
                if !MFMailComposeViewController.canSendMail() {
                    Text("Tilføj en mailkonto i Apples Mail for at skrive en mail her.")
                }
                if !MFMessageComposeViewController.canSendText() {
                    Text("Skriv besked kræver en iPhone, der kan sende SMS eller iMessage.")
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Apple og iPhone")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $composer) { AppleComposer(mode: $0) }
    }

    fileprivate enum Composer: String, Identifiable {
        case message, mail
        var id: Self { self }
    }
}

struct AppleScheduleView: View {
    enum Kind {
        case calendar, reminders
        var title: String { self == .calendar ? "Kalender" : "Påmindelser" }
    }

    struct Entry: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
    }

    let kind: Kind
    let onChooseNote: ((String) -> Void)?
    @Environment(\.openURL) private var openURL
    @State private var store = EKEventStore()
    @State private var entries: [Entry] = []
    @State private var showCalendarEditor = false
    @State private var reminderTitle = ""
    @State private var reminderHasDate = false
    @State private var reminderDate = Date.now.addingTimeInterval(3_600)
    @State private var busy = false
    @State private var status: String?

    var body: some View {
        Form {
            Section {
                if kind == .calendar {
                    Button("Opret aftale", systemImage: "calendar.badge.plus") { showCalendarEditor = true }
                } else {
                    TextField("Ny påmindelse", text: $reminderTitle)
                    Toggle("Med tidspunkt", isOn: $reminderHasDate)
                    if reminderHasDate {
                        DatePicker("Tidspunkt", selection: $reminderDate, in: Date.now...)
                    }
                    Button("Gem påmindelse", systemImage: "plus.circle") { Task { await saveReminder() } }
                        .disabled(busy || reminderTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Section(kind == .calendar ? "De næste syv dage" : "Åbne påmindelser") {
                Button("Hent \(kind.title.lowercased())", systemImage: "arrow.clockwise") {
                    Task { await loadEntries() }
                }
                .disabled(busy)
                if busy { ProgressView() }
                if let status { Text(status).foregroundStyle(.secondary) }
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.title)
                        if !entry.detail.isEmpty {
                            Text(entry.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        if let onChooseNote {
                            Button("Vedhæft til chat", systemImage: "paperclip") {
                                onChooseNote([entry.title, entry.detail].filter { !$0.isEmpty }.joined(separator: "\n"))
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                if canChangeAccessInSettings {
                    Button("Åbn iPhone-indstillinger") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background { FadedBackground() }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .sheet(isPresented: $showCalendarEditor) {
            AppleCalendarEditor(store: store) { saved in
                showCalendarEditor = false
                if saved {
                    entries = []
                    status = "Aftalen er gemt."
                }
            }
        }
    }

    private func loadEntries() async {
        guard !busy else { return }
        busy = true
        status = nil
        entries = []
        defer { busy = false }
        do {
            switch kind {
            case .calendar:
                guard try await store.requestFullAccessToEvents() else { return showDenied() }
                let today = Calendar.current.startOfDay(for: .now)
                guard let end = Calendar.current.date(byAdding: .day, value: 7, to: today) else { return }
                let predicate = store.predicateForEvents(withStart: today, end: end, calendars: nil)
                entries = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.prefix(30).map { event in
                    var parts: [String] = []
                    if let start = event.startDate {
                        parts.append(start.formatted(date: .abbreviated, time: event.isAllDay ? .omitted : .shortened))
                        if !event.isAllDay {
                            let zone = event.timeZone ?? .current
                            parts.append(zone.abbreviation(for: start) ?? zone.identifier)
                        }
                    }
                    if let calendar = event.calendar {
                        parts.append(calendar.title)
                        if let account = calendar.source?.title, !account.isEmpty, account != calendar.title {
                            parts.append(account)
                        }
                    }
                    let names = (event.attendees ?? []).compactMap(\.name).filter { !$0.isEmpty }
                    if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
                    return Entry(title: event.title ?? "Aftale", detail: parts.filter { !$0.isEmpty }.joined(separator: " · "))
                }
            case .reminders:
                guard try await store.requestFullAccessToReminders() else { return showDenied() }
                entries = await withCheckedContinuation { continuation in
                    let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
                    store.fetchReminders(matching: predicate) { reminders in
                        continuation.resume(returning: (reminders ?? []).prefix(30).map {
                            let date = $0.dueDateComponents?.date?.formatted(date: .abbreviated, time: .omitted) ?? ""
                            let list = $0.calendar?.title ?? ""
                            return Entry(title: $0.title ?? "Påmindelse",
                                         detail: [date, list].filter { !$0.isEmpty }.joined(separator: " · "))
                        })
                    }
                }
            }
            if entries.isEmpty { status = "Der er ingen emner at vise." }
        } catch {
            status = "Kunne ikke hente \(kind.title.lowercased()). Prøv igen."
        }
    }

    private func showDenied() {
        status = "Giv FadedAI adgang i iPhone-indstillinger for at bruge denne funktion."
    }

    private var canChangeAccessInSettings: Bool {
        let access = EKEventStore.authorizationStatus(for: kind == .calendar ? .event : .reminder)
        return access == .denied || access == .restricted || (kind == .calendar && access == .writeOnly)
    }

    private func saveReminder() async {
        let title = reminderTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !title.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let check = try await PhoneActions.saveReminder(title: title, due: reminderHasDate ? reminderDate : nil, store: store)
            reminderTitle = ""
            reminderHasDate = false
            entries = []
            status = check.summary(for: .reminder)
        } catch {
            status = (error as? PhoneActions.Failure)?.message ?? "Påmindelsen kunne ikke gemmes."
        }
    }
}

struct AppleCalendarEditor: UIViewControllerRepresentable {
    let store: EKEventStore
    var suggestedTitle: String = ""
    var suggestedDate: Date? = nil
    let onFinish: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let controller = EKEventEditViewController()
        controller.eventStore = store
        let event = EKEvent(eventStore: store)
        if !suggestedTitle.isEmpty { event.title = suggestedTitle }
        if let date = suggestedDate {
            event.startDate = date
            event.endDate = date.addingTimeInterval(3600)
        }
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let onFinish: (Bool) -> Void
        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            onFinish(action == .saved)
        }
    }
}

struct AppleContactView: View {
    let onChooseNote: ((String) -> Void)?
    @State private var picking = false
    @State private var name = ""
    @State private var fields: [String] = []

    var body: some View {
        List {
            Button("Vælg kontakt", systemImage: "person.crop.circle") { picking = true }
            if !name.isEmpty {
                Section {
                    Text(name).font(.headline)
                    ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                        Text(field).textSelection(.enabled)
                        if let onChooseNote {
                            Button("Vedhæft dette felt", systemImage: "paperclip") {
                                onChooseNote([name, field].joined(separator: "\n"))
                            }
                        }
                    }
                    Button("Fjern valg") {
                        name = ""
                        fields = []
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background { FadedBackground() }
        .navigationTitle("Kontakter")
        .privacySensitive()
        .sheet(isPresented: $picking) {
            AppleContactPicker { contact in
                if let contact {
                    name = CNContactFormatter.string(from: contact, style: .fullName) ?? "Kontakt"
                    fields = contact.phoneNumbers.map { $0.value.stringValue } +
                        contact.emailAddresses.map { $0.value as String }
                }
                picking = false
            }
        }
    }
}

private struct AppleContactPicker: UIViewControllerRepresentable {
    let onFinish: (CNContact?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }
    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let controller = CNContactPickerViewController()
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let onFinish: (CNContact?) -> Void
        init(onFinish: @escaping (CNContact?) -> Void) { self.onFinish = onFinish }
        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) { onFinish(contact) }
        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { onFinish(nil) }
    }
}

private struct AppleComposer: UIViewControllerRepresentable {
    let mode: AppleConnectionsView.Composer
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: { dismiss() }) }
    func makeUIViewController(context: Context) -> UIViewController {
        switch mode {
        case .message:
            let controller = MFMessageComposeViewController()
            controller.messageComposeDelegate = context.coordinator
            return controller
        case .mail:
            let controller = MFMailComposeViewController()
            controller.mailComposeDelegate = context.coordinator
            return controller
        }
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate, MFMailComposeViewControllerDelegate {
        let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }
        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            onFinish()
        }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            onFinish()
        }
    }
}

@MainActor enum PhoneActions {
    enum Failure: Error {
        case calendarPermission, calendarReadPermission, calendarConflict, calendarMissing
        case reminderPermission, reminderList, unsupportedAlarm, alarmPermission, expired, destinationChanged

        var message: String {
            switch self {
            case .calendarPermission: "Giv FadedAI adgang til at oprette aftaler i iPhone-indstillinger."
            case .calendarReadPermission: "Giv FadedAI fuld kalenderadgang i iPhone-indstillinger for at finde ledige tider."
            case .calendarConflict: "Der ligger en aftale i tidsrummet. Vælg en anden tid."
            case .calendarMissing: "Vælg en standardkalender på din iPhone."
            case .reminderPermission: "Giv FadedAI adgang til Påmindelser i iPhone-indstillinger."
            case .reminderList: "Opret eller vælg en standardliste i Påmindelser på din iPhone."
            case .unsupportedAlarm: "Alarmer kræver iOS 26 eller nyere."
            case .alarmPermission: "Giv FadedAI alarmadgang i iPhone-indstillinger."
            case .expired: "Vælg et tidspunkt frem i tiden."
            case .destinationChanged: "Den godkendte kalender eller konto findes ikke længere eller er ændret. Gennemgå destinationen igen."
            }
        }
    }

    @discardableResult static func saveEvent(title: String, start: Date, end: Date, location: String,
                          jobID: UUID, store: EKEventStore, requiresAvailableTime: Bool = false,
                          calendarID: String? = nil, sourceID: String? = nil) async throws -> PhoneActionVerification {
        if requiresAvailableTime {
            guard try await store.requestFullAccessToEvents() else { throw Failure.calendarReadPermission }
        } else if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
            guard try await store.requestWriteOnlyAccessToEvents() else { throw Failure.calendarPermission }
        }
        guard start > .now, end > start else { throw Failure.expired }
        guard (calendarID == nil) == (sourceID == nil) else { throw Failure.destinationChanged }
        let selected = calendarID.flatMap { store.calendar(withIdentifier:$0) }
        guard calendarID == nil || selected != nil else { throw Failure.destinationChanged }
        guard let calendar = selected ?? store.defaultCalendarForNewEvents else { throw Failure.calendarMissing }
        guard calendar.allowsContentModifications, sourceID == nil || calendar.source?.sourceIdentifier == sourceID else { throw Failure.destinationChanged }
        let marker = URL(string: "fadedai://bot-action/\(jobID.uuidString.lowercased())")
        func check(_ saved: EKEvent) -> PhoneActionVerification {
            .event(titleMatches: saved.title == title && (calendarID == nil || saved.calendar.calendarIdentifier == calendarID)
                    && (sourceID == nil || saved.calendar.source?.sourceIdentifier == sourceID), locationMatches: (saved.location ?? "") == location,
                   start: saved.startDate, end: saved.endDate, expectedStart: start, expectedEnd: end, allDay: saved.isAllDay)
        }
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess, let marker {
            let predicate = store.predicateForEvents(withStart: start.addingTimeInterval(-86400),
                                                     end: end.addingTimeInterval(86400), calendars: nil)
            if let previous = store.events(matching: predicate).first(where: { $0.url == marker }) { return check(previous) }
        }
        if requiresAvailableTime,
           !AgentCalendarAvailability.blockingEvents(in: DateInterval(start: start, end: end), store: store).isEmpty {
            throw Failure.calendarConflict
        }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = end
        event.location = location.isEmpty ? nil : location
        event.url = marker
        event.calendar = calendar
        try store.save(event, span: .thisEvent)
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return .writeOnly }
        let reader = EKEventStore()
        guard let id = event.eventIdentifier, let saved = reader.event(withIdentifier: id) else { return .unavailable }
        return check(saved)
    }

    @discardableResult static func saveReminder(title: String, due: Date?, jobID: UUID? = nil, store: EKEventStore,
                             notes: String? = nil, preferredLists: [String] = [], calendarID: String? = nil, sourceID: String? = nil) async throws -> PhoneActionVerification {
        guard try await store.requestFullAccessToReminders() else { throw Failure.reminderPermission }
        let preferred = preferredLists.isEmpty ? nil : store.calendars(for: .reminder).first { list in
            list.allowsContentModifications && preferredLists.contains { list.title.localizedCaseInsensitiveCompare($0) == .orderedSame }
        }
        guard (calendarID == nil) == (sourceID == nil) else { throw Failure.destinationChanged }
        let selected = calendarID.flatMap { store.calendar(withIdentifier:$0) }
        guard calendarID == nil || selected != nil else { throw Failure.destinationChanged }
        guard let calendar = selected ?? preferred ?? store.defaultCalendarForNewReminders() else { throw Failure.reminderList }
        guard calendar.allowsContentModifications, sourceID == nil || calendar.source?.sourceIdentifier == sourceID else { throw Failure.destinationChanged }
        let reminder = EKReminder(eventStore: store)
        let wantedNotes = notes.map { String($0.prefix(2_000)) }
        func check(_ id: String) -> PhoneActionVerification {
            let reader = EKEventStore()
            guard let saved = reader.calendarItem(withIdentifier: id) as? EKReminder else { return .unavailable }
            let storedDate = saved.dueDateComponents.flatMap { $0.date ?? Calendar.current.date(from: $0) }
            let alerts = (saved.alarms ?? []).compactMap { alarm in
                alarm.absoluteDate ?? storedDate?.addingTimeInterval(alarm.relativeOffset)
            }
            let fieldsMatch = saved.title == title && (wantedNotes == nil || saved.notes == wantedNotes)
                && (preferred == nil || saved.calendar.calendarIdentifier == preferred?.calendarIdentifier)
                && (calendarID == nil || saved.calendar.calendarIdentifier == calendarID)
                && (sourceID == nil || saved.calendar.source?.sourceIdentifier == sourceID)
            return .reminder(fieldsMatch: fieldsMatch, isCompleted: saved.isCompleted,
                             due: storedDate, expectedDue: due, alerts: alerts)
        }
        if let jobID, let marker = URL(string: "fadedai://bot-action/\(jobID.uuidString.lowercased())") {
            let previous: String? = await withCheckedContinuation { continuation in
                let predicate = store.predicateForReminders(in: nil)
                store.fetchReminders(matching: predicate) { reminders in
                    continuation.resume(returning: reminders?.first { $0.url == marker }?.calendarItemIdentifier)
                }
            }
            if let previous { return check(previous) }
            reminder.url = marker
        }
        if let due {
            guard due > .now else { throw Failure.expired }
            var clock = Calendar(identifier: .gregorian)
            clock.timeZone = .current
            let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second, .calendar, .timeZone]
            reminder.startDateComponents = clock.dateComponents(fields, from: due)
            reminder.dueDateComponents = reminder.startDateComponents
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }
        reminder.calendar = calendar
        reminder.title = title
        reminder.notes = wantedNotes
        try store.save(reminder, commit: true)
        return check(reminder.calendarItemIdentifier)
    }

    #if canImport(AlarmKit)
    @available(iOS 26.0, *)
    private struct Metadata: AlarmMetadata {}

    @available(iOS 26.0, *)
    @discardableResult static func scheduleAlarm(title: String, date: Date, id: UUID) async throws -> PhoneActionVerification {
        let manager = AlarmManager.shared
        guard try await manager.requestAuthorization() == .authorized else { throw Failure.alarmPermission }
        func check(_ alarm: Alarm) -> PhoneActionVerification {
            guard case .fixed(let actual)? = alarm.schedule else { return .different }
            return PhoneActionVerification.sameTime(actual, date) ? .matched : .different
        }
        if let previous = try manager.alarms.first(where: { $0.id == id }) { return check(previous) }
        guard date > .now else { throw Failure.expired }
        let stop = AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill")
        let presentation = AlarmPresentation(alert: AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title),
                                                                             stopButton: stop))
        let attributes = AlarmAttributes(presentation: presentation, metadata: Metadata(), tintColor: .mint)
        _ = try await manager.schedule(id: id, configuration: .alarm(schedule: .fixed(date), attributes: attributes))
        guard let alarms = try? manager.alarms, let actual = alarms.first(where: { $0.id == id }) else { return .unavailable }
        return check(actual)
    }
    #endif
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
private struct FadedAlarmView: View {
    @State private var date = Date.now.addingTimeInterval(300)
    @State private var alarms: [Alarm] = []
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section("Ny alarm") {
                DatePicker("Tidspunkt", selection: $date)
                Button("Sæt alarm", systemImage: "alarm") { Task { await schedule() } }
                    .disabled(busy)
                if let status { Text(status).foregroundStyle(.secondary) }
            }.museRowSurface()
            Section("FadedAI-alarmer") {
                ForEach(alarms, id: \.id) { alarm in
                    if case .fixed(let time)? = alarm.schedule {
                        LabeledContent("Alarm", value: time.formatted(date: .abbreviated, time: .shortened))
                        Button("Fjern alarm", role: .destructive) {
                            do {
                                try AlarmManager.shared.cancel(id: alarm.id)
                                reload()
                            } catch {
                                status = "Alarmen kunne ikke fjernes."
                            }
                        }
                    }
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Alarmer")
        .task {
            reload()
            for await updated in AlarmManager.shared.alarmUpdates { alarms = updated }
        }
    }

    private func reload() {
        if let scheduled = (try? AlarmManager.shared.alarms) { alarms = scheduled }
    }

    private func schedule() async {
        guard !busy else { return }
        let selected = date
        guard selected > .now else {
            status = "Vælg et tidspunkt frem i tiden."
            return
        }
        busy = true
        defer { busy = false }
        do {
            let check = try await PhoneActions.scheduleAlarm(title: "FadedAI-alarm", date: selected, id: UUID())
            status = check.summary(for: .alarm)
            reload()
        } catch {
            status = (error as? PhoneActions.Failure)?.message ?? "Alarmen kunne ikke sættes."
        }
    }
}
#endif
