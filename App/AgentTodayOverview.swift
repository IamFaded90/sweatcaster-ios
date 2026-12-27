import EventKit
import PhoneAgentCore
import SwiftUI
import UIKit

@MainActor struct MorningOverviewSheet: View {
    let api: LiveAPI?
    @Environment(\.dismiss) private var dismiss
    // Plan 5 (01B): arket ejer den eneste ScrollView omkring overblikket
    // og dermed også rulningen til det element, "Næste handling" åbner.
    @State private var scrollTargetID: String?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    FadedCard { AgentTodayOverview(api: api, showsTitle: false, scrollTargetID: $scrollTargetID) }
                        .frame(maxWidth: 640)
                        .padding(FadedSpacing.edge)
                        .frame(maxWidth: .infinity)
                }
                .onChange(of: scrollTargetID) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .background { FadedBackground() }
            .navigationTitle("Dagens overblik")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { dismiss() } }
        }
    }
}

@MainActor private struct TodayDecisions: View {
    let owner: UUID
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var selected: AgentRecord?

    var body: some View {
        let mine = agent.records.filter { $0.owner == owner }
        let pending = [AgentRecord.State.awaitingApproval, .needsHelp, .paused].flatMap { state in
            mine.filter { $0.state == state }
        }
        if !pending.isEmpty {
            DisclosureGroup {
                ForEach(pending, id: \.id) { task in
                    Button { selected = task } label: {
                        HStack(spacing: 12) {
                            Image(systemName: task.state == .awaitingApproval ? "hand.raised" :
                                task.state == .paused ? "pause.circle" : "questionmark.circle")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(task.state == .awaitingApproval ? "Godkendelse" :
                                    task.state == .paused ? "På pause" : "Spørgsmål").font(.caption.bold())
                                Text(task.userRequest).lineLimit(2).foregroundStyle(.primary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            } label: {
                Label("Kræver din opmærksomhed · \(pending.count)", systemImage: "tray.full")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .sheet(item: $selected) { task in
                NavigationStack {
                    PhoneAgentTaskDetail(id: task.id, owner: owner)
                        .toolbar { Button("Luk") { selected = nil } }
                }
            }
        }
    }
}

@MainActor struct AgentTodayOverview: View {
    let api: LiveAPI?
    let botName: String
    let showsTitle: Bool
    // Plan 4, runde A (01): dagsplanens opgaver nøgles på den bot, overblikket
    // faktisk tilhører. Før blev de altid læst for hovedbotten
    // (ChatView.mainPreferenceOwnerID), så to bots med forskellige planer
    // kunne blandes sammen i samme overblik. Kalender og påmindelser er
    // brugerens egne på iPhonen og deles bevidst; kun planopgaver er pr. bot.
    let ownerID: UUID

    // Plan 5 (01B): målet for automatisk rulning ved "Næste handling".
    // Standard er en konstant nil-binding, så chat-indlejringer
    // (TeamToolCard, AgentChatActions) uændret kun fremhæver rækken —
    // værtens rulning ejes dér af chatten. Kun MorningOverviewSheet
    // binder en rigtig tilstand og ruller.
    @Binding var scrollTargetID: String?

    init(api: LiveAPI?, botName: String = "din agent", showsTitle: Bool = true,
         ownerID: UUID = ChatView.mainPreferenceOwnerID,
         scrollTargetID: Binding<String?> = .constant(nil)) {
        self.api = api
        self.botName = botName
        self.showsTitle = showsTitle
        self.ownerID = ownerID
        _scrollTargetID = scrollTargetID
    }

    private enum Source: String {
        case calendar = "Kalender"
        case reminders = "Påmindelser"

        var entity: EKEntityType { self == .calendar ? .event : .reminder }
        var icon: String { self == .calendar ? "calendar" : "checklist" }
    }

    private enum Chapter<Entry> {
        case loading
        case access(EKAuthorizationStatus)
        case unavailable(String)
        case ready([Entry])
    }

    private struct Event: Identifiable {
        let id, title: String
        let start, end: Date
        let allDay: Bool
        // Kun sand, når den virkelige EventKit-aftale selv har en alarm.
        let hasAlarm: Bool
    }

    private struct Reminder: Identifiable {
        let id, title: String
        let due: Date
        let hasTime: Bool
        // Kun sand, når den virkelige EventKit-påmindelse selv har en alarm.
        let hasAlarm: Bool
    }

    // Kort 027 + Plan 4 runde A (01A/01F): samme visning for alle dage i en
    // ugestribe. Ingen nye datakilder: kalender og påmindelser læses som
    // hidtil via EventKit, og opgaver kommer fra den allerede gemte
    // DayPlan-kladde (DayPlan.Store). Valgt dag er en konkret dato, så
    // ugeskift og "Tilbage til i dag" er ét tryk hver.

    private struct ReminderProposal: Identifiable {
        let id = UUID()
        let eventID: String
        let action: BotPhoneAction
    }

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scene
    @Environment(\.fadedPalette) private var palette
    @State private var store = EKEventStore()
    @State private var events: Chapter<Event> = .loading
    @State private var reminders: Chapter<Reminder> = .loading
    @State private var mail: Chapter<BotMailMessages.Message> = .loading
    @State private var requestingAccess: Source?
    @State private var selectedMail: BotMailMessages.Message?
    @State private var reminderProposal: ReminderProposal?
    @State private var remindedEvents = Set<String>()
    // QoL 01.3: ingen bekræftelsesdialog ved opgaveafslutning længere —
    // markeringen sker med det samme, og det sidst afsluttede punkt
    // kan fortrydes via kvitteringen (undoComplete).
    @State private var lastCompleted: Reminder?
    @State private var receipt: String?
    @State private var refreshID = UUID()
    // QoL 01.2: valgt dag og uge huskes ved genåbning.
    @AppStorage("todayOverview.selectedDate") private var selectedDate = Calendar.current.startOfDay(for: .now)
    @AppStorage("todayOverview.weekOffset") private var weekOffset = 0
    @State private var planTasks: [DayPlan.Task] = []
    @State private var planDraftID: UUID?
    @State private var planLoaded = false
    @State private var reminderReadID = UUID()
    @State private var expandedSources = Set<Source>()
    // 01B: det element, "Næste handling" sidst åbnede, markeres i listen.
    @State private var highlightedID: String?
    @State private var showPlanner = false
    // 01D + selvgennemgang S13: fejler en opdatering, beholdes det sidst
    // hentede resultat, og teksten her forklarer det i stedet for at vise
    // en tom eller falsk dag. Noten er pr. kilde (kalender/påmindelser/
    // mail), så én kildes succes aldrig sletter en anden kildes note,
    // og den senest kørte kilde ikke overskriver de andres.
    private enum StaleSource: CaseIterable { case calendar, reminders, mail }
    @State private var staleNotes: [StaleSource: String] = [:]
    // Ekstra friktion (01): antal aftaler pr. dag i ugestriben, så travle
    // dage kan ses uden at åbne hver dag enkeltvis.
    @State private var weekEventCounts: [Date: Int] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showsTitle { Text("Dagens overblik").font(.headline) }
            weekStrip
            ForEach(StaleSource.allCases, id: \.self) { source in
                if let note = staleNotes[source] {
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            // QoL 01.1: "Fortsæt hvor du slap" som første kort — den
            // samme reelle handling som hidtil lå nede i plansektionen
            // (åbn den gemte dagsplan for dagen), løftet op, ikke kopieret.
            if planLoaded, planDraftID != nil, planTasks.contains(where: { $0.receipt == nil }) {
                Button { showPlanner = true } label: {
                    MuseChoice(title: "Fortsæt din dagsplan", icon: "sun.max", height: 75)
                }.buttonStyle(MusePress())
            }
            if isTodaySelected { TodayDecisions(owner: ownerID).id(ownerID) }
            if let nextAction { nextActionCard(nextAction) }
            DayPlanEntry(owner: ownerID)
            phoneSection(.calendar, state: events, empty: emptyText(for: .calendar), row: eventRow)
            Divider()
            phoneSection(.reminders, state: reminders, empty: emptyText(for: .reminders), row: reminderRow)
            Divider()
            planTasksSection
            if isTodaySelected {
                Divider()
                gmailSection
            }
            if let receipt { Text(receipt).font(.subheadline).foregroundStyle(.secondary) }
            // QoL 01.3: fortryd den netop afsluttede påmindelse.
            if lastCompleted != nil {
                Button("Fortryd markering som færdig", systemImage: "arrow.uturn.backward") {
                    if let item = lastCompleted { Task { await undoComplete(item) } }
                }
                .frame(minHeight: 44)
            }
            Button {
                refreshID = UUID()
            } label: {
                MuseControlLabel(title: "Opdatér dagsoversigten", icon: "calendar")
            }.buttonStyle(MusePress())
            .disabled(requestingAccess != nil)
            .frame(minHeight: 44)
        }
        .privacySensitive()
        .task(id: refreshID) {
            readEvents()
            readPlanTasks()
            readWeekCounts()
            await readReminders()
        }
        .onChange(of: weekOffset) { _, _ in readWeekCounts() }
        .onChange(of: selectedDate) { _, _ in
            // 01D: kun den nyvalgte dags data hentes igen. Andre dages
            // resultater røres ikke, og en fejl erstatter ikke et tidligere
            // resultat med en tom dag (se staleNotes i læsefunktionerne).
            events = .loading
            reminders = .loading
            planLoaded = false
            highlightedID = nil
            refreshID = UUID()
        }
        .sheet(isPresented: $showPlanner) {
            DayPlanDestination(owner: ownerID)
        }
        .task(id: MailRefresh(target: api?.queueTargetID, refresh: refreshID)) {
            await readMail()
        }
        .onChange(of: scene) { _, value in
            if value == .active && requestingAccess == nil { refreshID = UUID() }
        }
        .sheet(item: $selectedMail) { item in
            if let api { AgentTodayMail(api: api, item: item) }
        }
        .sheet(item: $reminderProposal) { proposal in
            BotPhoneActionReview(action: proposal.action, jobID: proposal.id, botName: botName, onSaved: { receipt = $0 }) {
                remindedEvents.insert(proposal.eventID)
                Task { await readReminders() }
            }
        }
    }

    private struct MailRefresh: Hashable {
        let target: String?
        let refresh: UUID
    }

    private var targetDate: Date { selectedDate }

    private var isTodaySelected: Bool { Calendar.current.isDateInToday(selectedDate) }
    private var isTomorrowSelected: Bool { Calendar.current.isDateInTomorrow(selectedDate) }

    private var dayName: String {
        if isTodaySelected { return "i dag" }
        if isTomorrowSelected { return "i morgen" }
        return selectedDate.formatted(.dateTime.locale(Locale(identifier: "da_DK")).weekday(.wide).day().month())
    }

    private func emptyText(for source: Source) -> String {
        switch source {
        case .calendar: return "Du har ingen aftaler \(dayName)."
        case .reminders:
            return isTodaySelected
                ? "Du har ingen påmindelser med frist i dag eller tidligere."
                : "Du har ingen påmindelser med frist \(dayName)."
        }
    }

    private func selectDay(_ date: Date) {
        let day = Calendar.current.startOfDay(for: date)
        guard day != selectedDate else { return }
        selectedDate = day
    }

    // 01A + 01F: ugestribe med alle ugens dage, ugeskift med pilene og en
    // tydelig "I dag"-knap, så snart man står på en anden dag.
    private var weekStrip: some View {
        let calendar = Calendar.current
        let anchor = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: .now) ?? .now
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: anchor)?.start ?? calendar.startOfDay(for: anchor)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Forrige uge", systemImage: "chevron.left") { weekOffset -= 1 }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                Spacer()
                Text(selectedDate.formatted(.dateTime.locale(Locale(identifier: "da_DK")).weekday(.wide).day().month(.wide)))
                    .font(.subheadline.bold())
                Spacer()
                Button("Næste uge", systemImage: "chevron.right") { weekOffset += 1 }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { date in
                    let selected = calendar.isDate(date, inSameDayAs: selectedDate)
                    Button { selectDay(date) } label: {
                        VStack(spacing: 4) {
                            Text(date.formatted(.dateTime.locale(Locale(identifier: "da_DK")).weekday(.abbreviated)))
                                .font(.caption)
                            Text(date.formatted(.dateTime.day())).font(.subheadline.bold())
                            Text(weekEventCounts[calendar.startOfDay(for: date)].map { $0 == 1 ? "1 aftale" : "\($0) aftaler" } ?? " ")
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 57)
                        .foregroundStyle(selected ? palette.iris : Color.primary)
                        .background(selected ? palette.iris.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if !isTodaySelected {
                Button("Tilbage til i dag", systemImage: "calendar.badge.clock") {
                    weekOffset = 0
                    selectDay(.now)
                }
                .frame(minHeight: 44)
            }
        }
    }

    private func readWeekCounts() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { weekEventCounts = [:]; return }
        let calendar = Calendar.current
        let anchor = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: .now) ?? .now
        guard let week = calendar.dateInterval(of: .weekOfYear, for: anchor) else { return }
        var counts: [Date: Int] = [:]
        var day = week.start
        while day < week.end {
            guard let interval = calendar.dateInterval(of: .day, for: day) else { break }
            counts[calendar.startOfDay(for: day)] = Self.dayEvents(store: store, day: interval).count
            day = interval.end
        }
        weekEventCounts = counts
    }

    // 01B: målet for et tryk på "Næste handling" — det præcise element i
    // listen (eller dagsplanen for en planopgave) åbnes og markeres.
    private enum NextTarget {
        case event(String)
        case reminder(String)
        case planTask
    }

    private struct NextAction {
        let title: String
        let detail: String
        let target: NextTarget
    }

    // Næste relevante handling udledes kun af allerede indlæste, virkelige
    // data: første kommende/igangværende aftale, tidligste påmindelse med
    // frist eller første åbne opgave i den gemte dagsplan for dagen.
    private var nextAction: NextAction? {
        var candidates: [(time: Date, action: NextAction)] = []
        if case .ready(let list) = events {
            let now = Date()
            let relevant = isTodaySelected
                ? list.first(where: { !$0.allDay && $0.end > now }) ?? list.first(where: { $0.allDay && $0.end > now })
                : list.first(where: { !$0.allDay }) ?? list.first
            if let event = relevant {
                let detail: String
                if event.allDay {
                    detail = "Hele dagen \(dayName)"
                } else if isTodaySelected && event.start <= now {
                    detail = "I gang nu · slutter " + event.end.formatted(date: .omitted, time: .shortened)
                } else {
                    detail = "Aftale kl. " + event.start.formatted(date: .omitted, time: .shortened)
                }
                candidates.append((event.start, NextAction(title: event.title, detail: detail, target: .event(event.id))))
            }
        }
        if case .ready(let list) = reminders, let reminder = list.first {
            let overdue = isTodaySelected && reminder.due < Date()
            let detail = overdue
                ? "Påmindelse · fristen er overskredet"
                : "Påmindelse" + (reminder.hasTime ? " kl. " + reminder.due.formatted(date: .omitted, time: .shortened) : " med frist " + dayName)
            candidates.append((reminder.due, NextAction(title: reminder.title, detail: detail, target: .reminder(reminder.id))))
        }
        if let candidate = candidates.min(by: { $0.time < $1.time }) { return candidate.action }
        if planLoaded, let task = planTasks.first(where: { $0.receipt == nil }) {
            return NextAction(title: task.title,
                              detail: "Opgave i din gemte dagsplan · \(task.minutes) min",
                              target: .planTask)
        }
        return nil
    }

    private func nextActionCard(_ action: NextAction) -> some View {
        // 01B + 01C: et tryk åbner det præcise element. Aftaler og
        // påmindelser foldes ud og markeres i listen nedenfor; en
        // planopgave åbner dagsplanen, hvor kladden og de ikke-afsendte
        // felter er bevaret (DayPlanView.pendingFields pr. dag).
        Button { openNextAction(action.target) } label: {
            FadedCard {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Næste handling · tryk for at åbne", systemImage: "arrow.right.circle")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                    Text(action.title).font(.headline).lineLimit(2)
                    Text(action.detail).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Næste handling: \(action.title). \(action.detail). Tryk for at åbne.")
    }

    private func openNextAction(_ target: NextTarget) {
        switch target {
        case .event(let id):
            highlightedID = id
            // 01B: sæt også rulle-målet; i MorningOverviewSheet ruller
            // ScrollViewReader til rækken, i chat-indlejringer er
            // bindingen konstant nil, og kun fremhævningen virker.
            scrollTargetID = id
            expandedSources.insert(.calendar)
        case .reminder(let id):
            highlightedID = id
            scrollTargetID = id
            expandedSources.insert(.reminders)
        case .planTask:
            showPlanner = true
        }
    }

    private var planTasksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Opgaver i dagsplanen", systemImage: "list.bullet.clipboard").font(.subheadline.bold())
            if !planLoaded {
                ProgressView("Henter opgaver…")
            } else if planTasks.isEmpty {
                Text("Ingen opgaver i en gemt dagsplan for \(dayName).")
                    .foregroundStyle(.secondary)
            } else {
                // 01C: fortsæt den gemte kladde præcis hvor den blev
                // efterladt — DayPlanView genåbner samme kladde-id for
                // dagen og bevarer ikke-afsendte felter pr. dag.
                // (Fortsæt-knappen står nu øverst i overblikket, QoL 01.1.)
                ForEach(planTasks) { task in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(task.title)
                            if task.receipt != nil {
                                Label("Booket", systemImage: "checkmark.circle")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        Text("\(task.minutes) min").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }

    // Samme lagring som DayPlanEntry/DayPlanView, men nøglet på denne
    // visnings ejer (ownerID), så to bots' planer aldrig blandes. Der
    // læses kun, intet skrives eller opfindes.
    private func readPlanTasks() {
        let day = targetDate
        let drafts = (try? DayPlan.Store(botID: ownerID).load()) ?? []
        let draft = drafts.first(where: { Calendar.current.isDate($0.day, inSameDayAs: day) })
        planDraftID = draft?.id
        planTasks = draft?.tasks.filter { !$0.skip } ?? []
        planLoaded = true
    }

    private func phoneSection<Entry, Row: View>(_ source: Source, state: Chapter<Entry>, empty: String,
                                                 @ViewBuilder row: @escaping (Entry) -> Row) -> some View
    where Entry: Identifiable {
        VStack(alignment: .leading, spacing: 8) {
            Label(source.rawValue, systemImage: source.icon).font(.subheadline.bold())
            switch state {
            case .loading:
                ProgressView("Henter \(source.rawValue.lowercased())…")
            case .ready(let entries):
                if entries.isEmpty { Text(empty).foregroundStyle(.secondary) }
                let expanded = expandedSources.contains(source)
                ForEach(expanded ? entries : Array(entries.prefix(6)), content: row)
                if entries.count > 6 {
                    Button(expanded ? "Vis færre" : "Vis alle \(entries.count)",
                           systemImage: expanded ? "chevron.up" : "chevron.down") {
                        if expanded { expandedSources.remove(source) }
                        else { expandedSources.insert(source) }
                    }
                    .frame(minHeight: 44)
                }
            case .unavailable(let message):
                Text(message).foregroundStyle(.secondary)
            case .access(let status):
                Text("Giv adgang til \(source.rawValue.lowercased()) for at få det med i overblikket.")
                    .foregroundStyle(.secondary)
                if status == .denied || status == .restricted || status == .writeOnly {
                    Button("Åbn Indstillinger", systemImage: "gearshape") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .frame(minHeight: 44)
                } else {
                    Button("Giv adgang", systemImage: "lock.open") { Task { await requestAccess(to: source) } }
                        .disabled(requestingAccess != nil)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func eventRow(_ item: Event) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title)
            Text(eventTime(item)).font(.caption).foregroundStyle(.secondary)
            if item.hasAlarm {
                Label("Alarm er sat på aftalen", systemImage: "alarm")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if remindedEvents.contains(item.id) {
                Label("Påmindelse oprettet", systemImage: "checkmark").font(.caption)
            } else if item.start > .now, !item.allDay {
                Button("Mind mig om den", systemImage: "bell") { proposeReminder(for: item) }
                    .font(.subheadline).frame(minHeight: 44)
            }
        }
        .padding(6)
        .background(highlightedID == item.id ? palette.iris.opacity(0.15) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 10))
        // 01B: rækkens id er rulle-målet for ScrollViewReader i arket.
        .id(item.id)
    }

    private func eventTime(_ item: Event) -> String {
        if item.allDay { return "Hele dagen" }
        let calendar = Calendar.current
        let sameDay = calendar.isDate(item.start, inSameDayAs: item.end)
        let start = item.start.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
        let end = item.end.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
        return "\(start) – \(end)"
    }

    private func reminderRow(_ item: Reminder) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                Text(item.due.formatted(date: Calendar.current.isDateInToday(item.due) && item.hasTime ? .omitted : .abbreviated,
                                        time: item.hasTime ? .shortened : .omitted))
                    .font(.caption).foregroundStyle(.secondary)
                if item.hasAlarm {
                    Label("Alarm er sat på påmindelsen", systemImage: "alarm")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            // QoL 01.3: direkte markering uden bekræftelsesdialog;
            // fortryd sker via kvitteringen i bunden af overblikket.
            Button("Markér \(item.title) som færdig", systemImage: "checkmark.circle") {
                Task { await complete(item) }
            }
            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
        }
        .padding(6)
        .background(highlightedID == item.id ? palette.iris.opacity(0.15) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 10))
        // 01B: rækkens id er rulle-målet for ScrollViewReader i arket.
        .id(item.id)
    }

    private var gmailSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Vigtige ulæste mails", systemImage: "envelope").font(.subheadline.bold())
            switch mail {
            case .loading:
                ProgressView("Henter Gmail…")
            case .ready(let entries):
                if entries.isEmpty { Text("Gmail fandt ingen vigtige eller stjernemarkerede ulæste mails.").foregroundStyle(.secondary) }
                ForEach(entries) { item in
                    Button { selectedMail = item } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.subject.isEmpty ? "Uden emne" : item.subject)
                            if !item.sender.isEmpty { Text(item.sender).font(.caption).foregroundStyle(.secondary) }
                            // 17A: kort grund og næste skridt direkte i
                            // overblikket, udledt af mailens egne felter
                            // (GmailReaderData.triage). Kun uddrag er læst
                            // her — det står på selve rækken.
                            let triage = GmailReaderData.triage(for: item)
                            Text(triage.reason + " · " + triage.nextStep)
                                .font(.caption).foregroundStyle(.secondary)
                            Text("Kun uddrag læst · tryk for at åbne hele mailen")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            case .unavailable(let message):
                Text(message).foregroundStyle(.secondary)
            case .access:
                EmptyView()
            }
        }
    }

    private func readEvents() {
        let status = EKEventStore.authorizationStatus(for: .event)
        guard status == .fullAccess else {
            // 01D + tværgående prøve: er adgangen væk, men der allerede
            // ligger et hentet resultat, beholdes det med en note. Uden et
            // tidligere resultat vises adgangstilstanden — aldrig en falsk
            // tom dag.
            if case .ready = events {
                staleNotes[.calendar] = "Kalenderadgangen er ændret. Det sidst hentede resultat vises."
            } else { events = .access(status) }
            return
        }
        guard let day = Calendar.current.dateInterval(of: .day, for: targetDate) else {
            if case .ready = events {
                staleNotes[.calendar] = "Datoen kunne ikke læses. Det sidst hentede resultat vises."
            } else { events = .unavailable("Kunne ikke finde datoen for den valgte dag.") }
            return
        }
        staleNotes[.calendar] = nil
        events = .ready(Self.dayEvents(store: store, day: day))
    }

    private static func dayEvents(store: EKEventStore, day: DateInterval) -> [Event] {
        let predicate = store.predicateForEvents(withStart: day.start, end: day.end, calendars: nil)
        return store.events(matching: predicate).compactMap { item -> Event? in
            guard item.status != .canceled, let start = item.startDate, let end = item.endDate,
                  start < day.end, end > day.start else { return nil }
            return Event(id: "\(item.calendarItemIdentifier):\(start.timeIntervalSinceReferenceDate)",
                         title: item.title ?? "Aftale", start: start, end: end, allDay: item.isAllDay,
                         hasAlarm: !(item.alarms ?? []).isEmpty)
        }.sorted { $0.start < $1.start }
    }

    static func calendarSummary(for date: Date) -> String {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return "Adgang til Kalender mangler. Åbn Dagens overblik for at give læseadgang."
        }
        guard let day = Calendar.current.dateInterval(of: .day, for: date) else { return "Dagen kunne ikke findes." }
        let events = dayEvents(store: EKEventStore(), day: day)
        let danish = Locale(identifier: "da_DK")
        let heading = "Kalender \(date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: danish)))"
        guard !events.isEmpty else { return "\(heading): ingen aftaler." }
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: danish)
        let times: [String] = events.prefix(5).map { event in
            if event.allDay { return "hele dagen" }
            let start = event.start < day.start ? "fra dagen før" : event.start.formatted(time)
            let end = event.end >= day.end ? "til midnat" : event.end.formatted(time)
            return "\(start) – \(end)"
        }
        let more = events.count > times.count ? " (de første \(times.count) tider vises)" : ""
        return "\(heading): \(events.count) \(events.count == 1 ? "aftale" : "aftaler")\(more). " + times.joined(separator: ", ")
    }

    private func readReminders() async {
        let readID = UUID()
        reminderReadID = readID
        let status = EKEventStore.authorizationStatus(for: .reminder)
        guard status == .fullAccess else {
            if case .ready = reminders {
                staleNotes[.reminders] = "Adgangen til påmindelser er ændret. Det sidst hentede resultat vises."
            } else { reminders = .access(status) }
            return
        }
        let calendar = Calendar.current
        guard let day = calendar.dateInterval(of: .day, for: targetDate) else {
            if case .ready = reminders {
                staleNotes[.reminders] = "Datoen kunne ikke læses. Det sidst hentede resultat vises."
            } else { reminders = .unavailable("Kunne ikke finde datoen for den valgte dag.") }
            return
        }
        // I dag bevarer den hidtidige adfærd: overskredne og dagens frister.
        // I morgen viser kun frister, der falder på selve morgendagen.
        let isToday = isTodaySelected
        let predicate = isToday
            ? store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: day.end, calendars: nil)
            : store.predicateForIncompleteReminders(withDueDateStarting: day.start, ending: day.end, calendars: nil)
        let results: [Reminder]? = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { items in
                let due = items?.compactMap { item -> Reminder? in
                    guard let components = item.dueDateComponents else { return nil }
                    let dueCalendar = components.calendar ?? calendar
                    guard let date = dueCalendar.date(from: components),
                          isToday ? date < day.end : (date >= day.start && date < day.end) else { return nil }
                    return Reminder(id: item.calendarItemIdentifier, title: item.title ?? "Påmindelse",
                                    due: date, hasTime: components.hour != nil,
                                    hasAlarm: !(item.alarms ?? []).isEmpty)
                }
                continuation.resume(returning: due)
            }
        }
        guard !Task.isCancelled, reminderReadID == readID else { return }
        if let results { reminders = .ready(results.sorted { $0.due < $1.due }); staleNotes[.reminders] = nil }
        else if case .ready = reminders {
            // 01D: en mislykket genlæsning må ikke slette det resultat,
            // brugeren allerede står med.
            staleNotes[.reminders] = "Påmindelser kunne ikke opdateres. Det sidst hentede resultat vises."
        }
        else { reminders = .unavailable("Kunne ikke hente påmindelser. Opdatér for at prøve igen.") }
    }

    private func readMail() async {
        guard let api else {
            if case .ready = mail {
                staleNotes[.mail] = "PC-forbindelsen er væk. De sidst hentede mails vises."
            } else { mail = .unavailable("Forbind FadedAI til din PC for at få Gmail med i overblikket.") }
            return
        }
        // 01D: vis ikke en tom liste under genlæsning, når der allerede
        // ligger et resultat — netfejl må ikke koste delresultater.
        if case .ready = mail {} else { mail = .loading }
        do {
            let response: BotMailMessages = try await api.moduleJSON("composio/gmail/messages", timeout: 75,
                query: [URLQueryItem(name: "q", value: "in:inbox is:unread {is:important is:starred}")])
            guard !Task.isCancelled else { return }
            mail = .ready(Array(response.messages.prefix(5)))
            staleNotes[.mail] = nil
        } catch {
            guard !Task.isCancelled else { return }
            if case .ready = mail {
                staleNotes[.mail] = "Gmail kunne ikke opdateres. De sidst hentede mails vises."
            }
            else if case APIError.http(_, let problem) = error, let message = problem?.message { mail = .unavailable(message) }
            else { mail = .unavailable("Kunne ikke hente Gmail fra PC’en. Opdatér for at prøve igen.") }
        }
    }

    private func requestAccess(to source: Source) async {
        guard requestingAccess == nil else { return }
        requestingAccess = source
        defer { requestingAccess = nil }
        do {
            switch source {
            case .calendar:
                _ = try await store.requestFullAccessToEvents()
                readEvents()
            case .reminders:
                _ = try await store.requestFullAccessToReminders()
                await readReminders()
            }
        } catch {
            switch source {
            case .calendar: events = .unavailable("Kunne ikke åbne Kalender. Opdatér for at prøve igen.")
            case .reminders: reminders = .unavailable("Kunne ikke åbne Påmindelser. Opdatér for at prøve igen.")
            }
        }
    }

    private func proposeReminder(for item: Event) {
        let earlier = item.start.addingTimeInterval(-1_800)
        let due = earlier > .now ? earlier : item.start
        let date = BotPhoneAction.localFormatter().string(from: due)
        let action = BotPhoneAction(kind: .reminder, title: String(item.title.prefix(120)), localDate: date,
                                    location: nil, endDate: nil, needsDate: false)
        reminderProposal = ReminderProposal(eventID: item.id, action: action)
    }

    private func complete(_ item: Reminder) async {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
              let reminder = store.calendarItem(withIdentifier: item.id) as? EKReminder else {
            receipt = "Påmindelsen kunne ikke findes på din iPhone."
            await readReminders()
            return
        }
        do {
            reminder.isCompleted = true
            try store.save(reminder, commit: true)
            let reader = EKEventStore()
            if let saved = reader.calendarItem(withIdentifier: item.id) as? EKReminder, saved.isCompleted {
                receipt = "Tjekket i Påmindelser: Den er markeret som færdig."
                // QoL 01.3: kun en bekræftet afslutning kan fortrydes.
                lastCompleted = item
            } else {
                receipt = "iPhone modtog ændringen. Jeg kunne ikke bekræfte, at påmindelsen er markeret som færdig."
            }
        } catch {
            store.reset()
            receipt = "Påmindelsen kunne ikke markeres som færdig."
        }
        await readReminders()
    }

    // QoL 01.3: fortryd en netop bekræftet afslutning — samme EventKit-
    // vej baglæns (isCompleted = false) med samme bekræftelseslæsning.
    private func undoComplete(_ item: Reminder) async {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
              let reminder = store.calendarItem(withIdentifier: item.id) as? EKReminder else {
            receipt = "Påmindelsen kunne ikke findes på din iPhone, så fortrydelsen kunne ikke gennemføres."
            lastCompleted = nil
            await readReminders()
            return
        }
        do {
            reminder.isCompleted = false
            try store.save(reminder, commit: true)
            let reader = EKEventStore()
            if let saved = reader.calendarItem(withIdentifier: item.id) as? EKReminder, !saved.isCompleted {
                receipt = "Fortryd: Påmindelsen er åben igen."
            } else {
                receipt = "iPhone modtog fortrydelsen. Jeg kunne ikke bekræfte, at påmindelsen er åben igen."
            }
        } catch {
            store.reset()
            receipt = "Fortrydelsen kunne ikke gennemføres."
        }
        lastCompleted = nil
        await readReminders()
    }
}

@MainActor private struct AgentTodayMail: View {
    let api: LiveAPI
    let item: BotMailMessages.Message

    @Environment(\.dismiss) private var dismiss
    @State private var content: String?
    @State private var truncated = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(item.subject.isEmpty ? "Uden emne" : item.subject).font(.headline)
                    Text(item.sender).font(.subheadline).foregroundStyle(.secondary)
                    // 17B: tydelig forskel på uddrag og åbnet mail.
                    if content != nil {
                        Label(truncated ? "Kun et uddrag af mailen er hentet" : "Hele mailen er åbnet",
                              systemImage: truncated ? "doc.text.magnifyingglass" : "envelope.open")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let content { Text(content).textSelection(.enabled) }
                    else if let problem { Text(problem).foregroundStyle(.secondary) }
                    else { ProgressView("Henter mailen…") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .musePageSurface()
            .navigationTitle("Gmail").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
            .task(id: item.id) {
                do {
                    let response: BotMailContent = try await api.moduleJSON(
                        "composio/gmail/message/\(Server.segment(item.id))", timeout: 75)
                    guard !Task.isCancelled else { return }
                    truncated = response.truncated == true
                    content = response.text.isEmpty ? "Mailen indeholder ingen læsbar tekst." : response.text
                } catch {
                    guard !Task.isCancelled else { return }
                    problem = "Kunne ikke åbne mailen via PC’en."
                }
            }
        }
        .privacySensitive()
    }
}
