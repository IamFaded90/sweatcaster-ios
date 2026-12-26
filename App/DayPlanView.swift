import EventKit
import SwiftUI

@MainActor struct DayPlanView: View {
    private struct Booking: Identifiable { var id: UUID { task.id }; let task: DayPlan.Task; let slot: DayPlan.Slot }
    let bot: VillageBot
    var initialDraftID: UUID?
    var request: DayPlan.Request?
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var includeReminders = false
    @State private var adjustment = ""
    @State private var previousDraft: DayPlan.Draft?
    @State private var editIssue: String?
    @State private var editingWindow = false
    @State private var draft = DayPlanView.initialDraft()
    @State private var busyTimes: [DayPlan.Busy] = []
    @State private var events: [String] = []
    @State private var checkedDay: Date?
    @State private var store = EKEventStore()
    @State private var plan: DayPlan.Result?
    @State private var loading = false
    @State private var notice: String?
    @State private var title = ""
    // Unsubmitted fields live only while this planner is presented.
    @State private var pendingFields: [Date: (title: String, adjustment: String)] = [:]
    @State private var saved: [DayPlan.Draft] = []
    @State private var booking: Booking?
    @State private var browsing = DayPlan.Browsing()
    @State private var removingPlan: DayPlan.Draft?
    @State private var loaded = false
    // Plan 5 (01C): rulle-mål ved genåbning — kladdens lastTaskID.
    @State private var scrollTarget: UUID?
    @Environment(\.dismiss) private var dismiss
    private var library: DayPlan.Store { .init(botID: bot.id) }
    private var calendar: Calendar { .autoupdatingCurrent }
    private var sourcesCurrent: Bool {
        checkedDay.map { calendar.isDate($0, inSameDayAs: draft.day) } == true &&
        EKEventStore.authorizationStatus(for: .event) == .fullAccess &&
        PhoneAgentToolAccess.allowed("calendar_list", owner: bot.id)
    }
    static func initialDraft() -> DayPlan.Draft {
        let calendar = Calendar.autoupdatingCurrent, now = Date.now
        let day = calendar.startOfDay(for: now), start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? now
        let end = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day) ?? now.addingTimeInterval(3_600)
        return .init(day: day, start: start, end: end)
    }
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            List {
                weekHeader.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                if let request, calendar.isDate(request.day, inSameDayAs: draft.day) {
                    Section {
                        MusePanel("Din besked", icon: "pencil") {
                            Text(request.text).textSelection(.enabled)
                        }
                        Text(request.tasks.isEmpty ? "Tilføj opgaverne med varighed nedenfor." : "Tjek navn og varighed. Opgaver med samme navn beholder tiden fra kladden.")
                            .font(.footnote).foregroundStyle(palette.secondary)
                    }
                }
                if let plan { timeline(plan) }
                timeControls
                if !draft.tasks.isEmpty { adjustmentRow }
                taskEditor
                savedSection
            }.scrollContentBackground(.hidden).background { FadedBackground() }.tint(palette.iris)
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle("Planlægning").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                    if draft.tasks.count > 1 {
                        ToolbarItem(placement: .primaryAction) { EditButton().disabled(loading) }
                    }
                }
                .alert("Slet dagsplanen?", isPresented: Binding(
                    get: { removingPlan != nil }, set: { if !$0 { removingPlan = nil } }
                ), presenting: removingPlan) { item in
                    Button("Slet kladde", role: .destructive) { deleteDraft(item) }
                    Button("Annuller", role: .cancel) {}
                } message: { item in
                    Text("Kladden for \(item.day.formatted(date: .abbreviated, time: .omitted)) fjernes. Kalenderaftaler og påmindelser bevares.")
                }
                .onAppear {
                    do {
                        saved = try library.load(); guard !loaded else { return }; loaded = true
                        if let initialDraftID {
                            if let initial = saved.first(where: { $0.id == initialDraftID }) { draft = initial }
                            else { notice = "Denne kladde er ikke længere tilgængelig." }
                        } else {
                            let day = request?.day ?? draft.day
                            draft = saved.first(where: { calendar.isDate($0.day, inSameDayAs: day) })
                                ?? DayPlan.moved(draft, to: day, calendar: calendar)
                            if let request { draft = DayPlan.adding(request, to: draft, calendar: calendar) }
                        }
                    } catch { notice = error.localizedDescription }
                    // 01C: efter indlæsning er rulle-målet kladdens
                    // sidst rørte opgave (nil for gamle kladder).
                    scrollTarget = draft.lastTaskID
                }
                .onChange(of: draft.tasks) { _, _ in invalidate() }
                .onChange(of: draft.start) { _, _ in invalidate() }.onChange(of: draft.end) { _, _ in invalidate() }.onChange(of: draft.pause) { _, _ in invalidate() }
                .sheet(item: $booking) { request in
                    if sourcesCurrent, PhoneAgentToolAccess.allowed("calendar_create", owner: bot.id),
                       draft.tasks.contains(request.task), plan?.slots.contains(request.slot) == true {
                    BotPhoneActionReview(action: .init(kind: .calendar, title: request.task.title, localDate: BotPhoneAction.localFormatter().string(from: request.slot.start), endDate: BotPhoneAction.localFormatter().string(from: request.slot.end)), jobID: request.task.id, botName: bot.name, requiresAvailableTime: true,
                        onSaved: { receipt in if let index = draft.tasks.firstIndex(where: { $0.id == request.task.id }) { draft.tasks[index].receipt = receipt; save(); checkedDay = nil; plan = nil } }, onApplied: {})
                    } else { Text("Forslaget eller adgangen er ændret. Tjek tiderne igen.") }
                }
                // Plan 5 (01C): rul tilbage til den sidst rørte opgave,
                // når kladden genåbnes med et gemt lastTaskID.
                .onChange(of: scrollTarget) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }
    private var timeControls: some View {
        Section {
            MusePanel("Tidsrum og pauser", icon: "clock", isExpanded: $editingWindow) {
                DatePicker("Dag", selection: Binding(get: { draft.day }, set: changeDay), displayedComponents: .date).disabled(loading)
                DatePicker("Fra", selection: $draft.start, displayedComponents: .hourAndMinute).disabled(loading)
                DatePicker("Til", selection: $draft.end, displayedComponents: .hourAndMinute).disabled(loading)
                Stepper("Pause mellem aktiviteter · \(draft.pause) min", value: $draft.pause, in: 0...60, step: 5).disabled(loading)
            }
            if PhoneAgentToolAccess.allowed("reminder_list", owner: bot.id) {
                Toggle("Hent påmindelser ved næste tjek", isOn: $includeReminders).disabled(loading)
            }
            Button(sourcesCurrent ? "Læs kalenderen igen" : "Tjek ledige tider", systemImage: "calendar.badge.clock") { Task { await readSources() } }.frame(minHeight: 44).disabled(loading)
            if loading { ProgressView("Læser telefonens kilder…") }
            Text(sourcesCurrent ? "Kalenderen er læst for den valgte dag. Nye ændringer kontrolleres igen før en booking." : "Du kan se et forslag uden kalender. Tjek ledige tider for at holde dine aftaler fri.").font(.caption).foregroundStyle(.secondary)
            if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private var taskEditor: some View {
        Section("Opgaver og varighed") {
            let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
            HStack {
                TextField("Tilføj en opgave", text: $title)
                    .submitLabel(.done).onSubmit { add() }
                Button("Tilføj", systemImage: "plus") { add() }
                    .frame(minHeight: 44).buttonStyle(.borderless)
                    .disabled(!(1...240).contains(text.count) || draft.tasks.count >= 24)
            }.disabled(loading)
            if !text.isEmpty {
                Group {
                    if draft.tasks.count >= 24 { Text("Der er plads til højst 24 opgaver på en dag.") }
                    else if text.count > 240 { Text("Forkort opgaven til højst 240 tegn.") }
                    else { Text("Tryk Tilføj for at få opgaven med i kladden.") }
                }
                .font(.footnote).foregroundStyle(palette.secondary)
            }
            ForEach($draft.tasks) { $task in
                VStack(alignment: .leading, spacing: 7) {
                    TextField("Opgave", text: $task.title).disabled(task.receipt != nil)
                    if let receipt = task.receipt { Label(receipt, systemImage: "checkmark.circle") }
                    else {
                        Stepper("\(task.minutes) minutter", value: $task.minutes, in: 5...240, step: 5)
                        Picker("Prioritet", selection: $task.priority) { Text("Når der er plads").tag(0); Text("Normal").tag(1); Text("Vigtig").tag(2); Text("Først").tag(3) }
                        if let notBefore = task.notBefore {
                            DatePicker("Tidligst", selection: Binding(get: { task.notBefore ?? notBefore }, set: { task.notBefore = $0 }), displayedComponents: [.date,.hourAndMinute])
                            Button("Fjern flytning") { task.notBefore = nil; plan = nil }
                        }
                        HStack {
                            Button("Kort ned") { task.minutes = max(5, task.minutes - 10); plan = nil }
                            Button("Flyt") { task.notBefore = max(draft.start, Date.now); plan = nil }
                            Button(task.skip ? "Medtag igen" : "Spring over") { task.skip.toggle(); plan = nil }
                        }.frame(minHeight: 44)
                        if task.skip { Text("Sprunget over i denne plan").font(.caption) }
                    }
                    if task.reminderID != nil { Text("Kilde: Påmindelser · originalen bevares").font(.caption).foregroundStyle(.secondary) }
                }.padding(.vertical, 5).disabled(loading).buttonStyle(.borderless)
                    // 01C: rækken er rulle-målet, og et tryk på rækken
                    // markerer opgaven som den sidst rørte i kladden.
                    .id(task.id)
                    .simultaneousGesture(TapGesture().onEnded { draft.lastTaskID = task.id })
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Fjern fra planen", role: .destructive) {
                            let id = task.id
                            draft.tasks.removeAll { $0.id == id }
                            plan = nil
                        }.disabled(loading)
                    }
            }
            .onMove { from, to in
                guard !loading else { return }
                draft.tasks.move(fromOffsets: from, toOffset: to)
                plan = nil
            }
            if draft.tasks.count > 1 {
                Text("Rækkefølgen gælder opgaver med samme prioritet.").font(.footnote).foregroundStyle(palette.secondary)
            }
            Button(sourcesCurrent ? "Fordel opgaverne" : "Vis forslag uden kalender", systemImage: "sparkles") { arrange() }.frame(minHeight: 44).disabled(loading || draft.tasks.isEmpty)
            Button("Gem kladden", systemImage: "square.and.arrow.down") { save() }.frame(minHeight: 44).disabled(loading)
        }
    }

    @ViewBuilder private var savedSection: some View {
        if sourcesCurrent, plan == nil, !events.isEmpty {
            Section("Aftaler i kalenderen") {
                ForEach(events.indices, id: \.self) { confirmedEvent(events[$0]) }
            }
        }
        if !saved.isEmpty {
            Section("Gemte dagsplaner") {
                ForEach(saved) { old in
                    HStack {
                        Button(old.day.formatted(date: .abbreviated, time: .omitted)) {
                            guard draft.id != old.id else { return }
                            let next = browsing.select(old.day, current: draft, saved: saved, calendar: calendar)
                            loadDraft(next.id == old.id ? next : old)
                        }.frame(minHeight: 44)
                        Spacer()
                        Button(role: .destructive) { removingPlan = old } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }.accessibilityLabel("Slet kladde for " + old.day.formatted(date: .complete, time: .omitted))
                    }.buttonStyle(.borderless).disabled(loading)
                }
            }
        }
    }

    private func deleteDraft(_ item: DayPlan.Draft) {
        do {
            try library.remove(item.id)
            browsing.forget(item.id)
            pendingFields.removeValue(forKey: calendar.startOfDay(for: item.day))
            if draft.id == item.id { title = ""; adjustment = "" }
            saved = try library.load()
            if draft.id == item.id {
                loadDraft(DayPlan.moved(Self.initialDraft(), to: item.day, calendar: calendar))
            }
            notice = "Kladden er slettet."
        } catch { notice = error.localizedDescription }
    }

    private var weekHeader: some View {
        let day = calendar.startOfDay(for: draft.day)
        let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week) }
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(draft.day.formatted(.dateTime.locale(Locale(identifier: "da_DK")).weekday(.wide).day().month(.wide)))
                        .font(.title2.bold())
                    Text(bot.name + " · iPhone").font(.subheadline).foregroundStyle(palette.secondary)
                }
                Spacer()
                if !typeSize.isAccessibilitySize && !calendar.isDateInToday(draft.day) {
                    Button("I dag") { changeDay(.now) }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).frame(minHeight: 44).disabled(loading)
                }
            }
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 0) {
                    ForEach(days, id: \.self) { date in
                        let selected = calendar.isDate(date, inSameDayAs: day)
                        Button { changeDay(date) } label: {
                            VStack(spacing: 6) {
                                Text(date.formatted(.dateTime.locale(Locale(identifier: "da_DK")).weekday(.abbreviated))).font(.caption)
                                Text(date.formatted(.dateTime.day())).font(.subheadline.bold())
                                    .frame(width: 34, height: 34)
                                    .foregroundStyle(selected ? palette.onIris : palette.text)
                                    .background(selected ? palette.iris : Color.clear, in: Circle())
                            }
                            .frame(maxWidth: .infinity, minHeight: 57)
                            .foregroundStyle(palette.text)
                        }.buttonStyle(.plain).disabled(loading)
                            .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(4).fadedGlassSurface(radius: 28)
            } else {
                DatePicker("Vælg dag", selection: Binding(get: { draft.day }, set: changeDay), displayedComponents: .date).disabled(loading)
            }
        }.padding(.bottom, 6)
    }

    private struct TimelineItem: Identifiable {
        let id: String
        let start: Date
        var slot: DayPlan.Slot?
        var appointment: String?
    }

    private func entries(_ value: DayPlan.Result) -> [TimelineItem] {
        var result = value.slots.map { TimelineItem(id: $0.task.uuidString, start: $0.start, slot: $0) }
        if sourcesCurrent {
            for (index, time) in busyTimes.enumerated() where events.indices.contains(index) {
                result.append(TimelineItem(id: "fixed-\(index)", start: time.start, appointment: events[index]))
            }
        }
        return result.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
    }

    private func confirmedEvent(_ appointment: String) -> some View {
        Label(appointment, systemImage: "checkmark.circle")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.text)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(Color.blue.opacity(0.25), in: RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.cyan.opacity(0.7)) }
            .accessibilityLabel("Fast aftale, " + appointment)
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
    }

    private func timeline(_ value: DayPlan.Result) -> some View {
        Section(sourcesCurrent ? "Forslag mellem aftaler" : "Udkast uden kalendertjek") {
            ForEach(entries(value)) { item in
                if let appointment = item.appointment {
                    confirmedEvent(appointment)
                } else if let slot = item.slot, let task = draft.tasks.first(where: { $0.id == slot.task }) {
                    HStack(alignment: .top, spacing: 12) {
                        if !typeSize.isAccessibilitySize {
                            VStack {
                                Text(slot.start, style: .time).bold()
                                Text(slot.end, style: .time).foregroundStyle(palette.secondary)
                            }.font(.subheadline.monospacedDigit())
                        }
                        Capsule().fill(task.priority > 1 ? palette.iris : palette.cyan).frame(width: 3)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(task.title).font(.headline)
                            if typeSize.isAccessibilitySize {
                                Text(slot.start.formatted(date: .omitted, time: .shortened) + " – " + slot.end.formatted(date: .omitted, time: .shortened))
                            }
                            Text("\(task.minutes) min · Forslag").font(.footnote).foregroundStyle(palette.secondary)
                            if sourcesCurrent && PhoneAgentToolAccess.allowed("calendar_create", owner: bot.id) {
                                Button("Gennemgå aftale", systemImage: "calendar.badge.plus") {
                                    booking = .init(task: task, slot: slot)
                                }.buttonStyle(.borderless).frame(minHeight: 44)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(palette.iris.opacity(0.1), in: RoundedRectangle(cornerRadius: 13))
                        .overlay {
                            RoundedRectangle(cornerRadius: 13).strokeBorder(palette.iris, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                                .allowsHitTesting(false)
                        }
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                }
            }
            if !value.unplaced.isEmpty {
                Text("Mangler plads til " + draft.tasks.filter { value.unplaced.contains($0.id) }.map(\.title).joined(separator: ", "))
                    .foregroundStyle(palette.warning)
            }
            if !sourcesCurrent { Text("Tjek ledige tider før booking.").font(.footnote) }
        }
    }

    private var adjustmentRow: some View {
        Section("Tilpas med en besked") {
            TextField("Tilpas dagens rækkefølge eller tider", text: $adjustment, axis: .vertical).disabled(loading)
            Button("Tilpas forslaget", systemImage: "wand.and.stars") {
                do {
                    let updated = try DayPlan.edit(adjustment, draft: draft)
                    draft = updated
                    adjustment = ""
                    editIssue = nil
                    plan = nil
                    arrange()
                } catch { editIssue = error.localizedDescription }
            }.frame(minHeight: 44).disabled(adjustment.isEmpty || loading)
            if let editIssue { Text(editIssue).font(.footnote) }
            Text("Først og sidst ændrer prioriteten. Ledig tid og faste aftaler bestemmer de mulige tider.")
                .font(.footnote).foregroundStyle(palette.secondary)
        }
    }

    private func invalidate() {
        // A recalculation triggered by a single message should survive its own
        // onChange callbacks. A subsequent manual edit invalidates every slot.
        if previousDraft?.id != draft.id || previousDraft?.tasks != draft.tasks ||
            previousDraft?.start != draft.start || previousDraft?.end != draft.end || previousDraft?.pause != draft.pause {
            plan = nil
        }
    }

    private func loadDraft(_ value: DayPlan.Draft) {
        let current = calendar.startOfDay(for: draft.day)
        if title.isEmpty && adjustment.isEmpty { pendingFields.removeValue(forKey: current) }
        else { pendingFields[current] = (title, adjustment) }
        let fields = pendingFields.removeValue(forKey: calendar.startOfDay(for: value.day))
        draft = value; plan = nil; previousDraft = nil; checkedDay = nil
        busyTimes = []; events = []; editIssue = nil; notice = nil
        title = fields?.title ?? ""
        adjustment = fields?.adjustment ?? ""
    }

    private func changeDay(_ value: Date) {
        guard !loading, !calendar.isDate(value, inSameDayAs: draft.day) else { return }
        let target = browsing.select(value, current: draft, saved: saved, calendar: calendar)
        loadDraft(target)
    }

    private func add() {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !loading, (1...240).contains(text.count), draft.tasks.count < 24 else { return }
        let task = DayPlan.Task(title: text)
        draft.tasks.append(task)
        // 01C: den nytilføjede opgave er den sidst rørte.
        draft.lastTaskID = task.id
        title = ""; plan = nil
    }
    private func save() { do { try library.save(draft); saved = try library.load(); notice = "Kladden er gemt. Kalenderen ændres først ved en gennemgået booking." } catch { notice = error.localizedDescription } }
    private func arrange() {
        do {
            var current = draft
            if calendar.isDateInToday(draft.day) { current.start = max(current.start, Date(timeIntervalSince1970: ceil(Date.now.timeIntervalSince1970 / 300) * 300)) }
            plan = nil
            let result = try DayPlan.arrange(current, busy: sourcesCurrent ? busyTimes : [])
            previousDraft = draft
            plan = result
            notice = sourcesCurrent ? "Tiderne er forslag, indtil du godkender en aftale." : "Kalenderen er ikke tjekket. Tiderne kan overlappe aftaler."
            try library.save(draft); saved = try library.load()
        } catch { notice = error.localizedDescription }
    }
    private func readSources() async {
        guard !loading else { return }; loading = true; notice = nil; plan = nil; checkedDay = nil
        events = []; busyTimes = []
        defer { loading = false }
        do {
            try PhoneAgentToolAccess.require("calendar_list", owner: bot.id)
            var allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
            if EKEventStore.authorizationStatus(for: .event) == .notDetermined { allowed = try await store.requestFullAccessToEvents() }
            guard allowed else { notice = "Giv FadedAI fuld kalenderadgang i iPhones indstillinger for at planlægge mellem dine aftaler."; return }
            let day = calendar.startOfDay(for: draft.day), end = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            try PhoneAgentToolAccess.require("calendar_list", owner: bot.id)
            let found = store.events(matching: store.predicateForEvents(withStart: day, end: end, calendars: nil)).filter { $0.availability != .free }
            busyTimes = found.map { .init(start: $0.startDate, end: $0.endDate, source: $0.eventIdentifier ?? "Kalender") }
            events = found.map { event in
                let first = event.startDate.formatted(date: .omitted, time: .shortened)
                let last = event.endDate.formatted(date: .omitted, time: .shortened)
                let time = event.isAllDay ? "Hele dagen" : first + " – " + last
                return (event.title ?? "Aftale") + " · " + time
            }
            checkedDay = draft.day
            guard includeReminders else { return }
            includeReminders = false
            try PhoneAgentToolAccess.require("reminder_list", owner: bot.id)
            var remindersAllowed = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
            if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined { remindersAllowed = try await store.requestFullAccessToReminders() }
            if remindersAllowed {
                let reminders = await withCheckedContinuation { continuation in store.fetchReminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)) { continuation.resume(returning: $0 ?? []) } }
                try Task.checkCancellation()
                try PhoneAgentToolAccess.require("reminder_list", owner: bot.id)
                var known = Set(draft.tasks.compactMap(\.reminderID))
                for reminder in reminders.prefix(80) where draft.tasks.count < 24 && known.insert(reminder.calendarItemIdentifier).inserted {
                    draft.tasks.append(.init(title: String((reminder.title ?? "Påmindelse").prefix(240)), priority: reminder.priority > 0 && reminder.priority <= 4 ? 2 : 1, reminderID: reminder.calendarItemIdentifier))
                }
            } else { notice = "Kalenderen er læst. Tilføj opgaver selv, eller giv adgang til Påmindelser i iPhones indstillinger." }
        } catch { notice = error.localizedDescription }
    }
}

@MainActor struct DayPlanDestination: View {
    let owner: UUID
    var request: DayPlan.Request?
    var body: some View {
        if owner == ChatView.mainPreferenceOwnerID {
            DayPlanView(bot: VillageBot(id: owner, name: "FadedAI"), request: request)
        } else if owner != VillageBot.lumiID,
                  let bot = VillageBot.list(from: MigratedAppData.shared.villageBots).first(where: { $0.id == owner }) {
            DayPlanView(bot: bot, request: request)
        } else {
            ContentUnavailableView("Vælg en aktiv AI", systemImage: "person.crop.circle.badge.questionmark")
        }
    }
}

@MainActor struct DayPlanEntry: View {
    // Plan 4 runde A (01): ejeren følger med fra kalderen, så knappen i en
    // bots eget overblik åbner den bots dagsplan — ikke altid hovedbottens.
    var owner: UUID = ChatView.mainPreferenceOwnerID
    @State private var showing = false
    var body: some View {
        Button("Lav en realistisk dagsplan", systemImage: "calendar.badge.clock") { showing = true }.frame(minHeight: 44)
            .sheet(isPresented: $showing) {
                DayPlanDestination(owner: owner)
            }
    }
}
