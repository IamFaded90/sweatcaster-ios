import SwiftUI
import UIKit

enum VillageSurpriseIntent {
    static func matches(_ value: String) -> Bool {
        value.lowercased().range(of: #"^(?:(?:kan|vil) du )?(?:overrask mig|lav noget (?:nyt |nyttigt )?til (?:min |vores )?landsby|byg noget til (?:min |vores )?landsby|vis mine overraskelser|åbn overraskelser)\b"#,
                                options: .regularExpression) != nil
    }
}

struct VillageSurprise: Decodable, Identifiable {
    let id, botID: UUID
    let brief, state: String
    let figures: [String]
    let revision, bytes: Int
    let note: String?
    let addon: CodeAddOn?
    let checks: [String]?
    let steps: [String]?
    let completed: [Int]?

    static func checked(_ items: [Self], for botID: UUID) throws -> [Self] {
        guard items.allSatisfy({ $0.botID == botID }), Set(items.map(\.id)).count == items.count
        else { throw APIError.malformed }
        return items
    }

    @MainActor static func list(api: LiveAPI, botID: UUID) async throws -> [Self] {
        struct Library: Decodable { let items: [VillageSurprise] }
        let response: Library = try await api.moduleJSON("village-surprises",
            query: [.init(name: "bot_id", value: botID.uuidString)])
        try Task.checkCancellation()
        return try checked(response.items, for: botID)
    }

    var title: String { addon?.title ?? "En ny idé til landsbyen" }
    var stateTitle: String {
        switch state {
        case "queued": "Venter på ledig PC-tid"
        case "building": "Agenten bygger"
        case "ready": "Klar til at prøve"
        case "kept": "Gemt i dine tilføjelser"
        default: "Idéen skal prøves igen"
        }
    }
}

@MainActor struct VillageSurprisesView: View {
    let api: LiveAPI?
    let bot: VillageBot
    let prompt: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var brief = ""
    @State private var profiles: [VillageBot] = []
    @State private var selectedAgents: Set<UUID>
    @State private var jobs: [VillageSurprise] = []
    @State private var loadedTarget: String?
    @State private var loadError: String?
    @State private var refresh = 0
    @State private var busy = false
    @State private var notice: String?
    @State private var selected: VillageSurprise?
    @State private var createID = UUID()

    init(api: LiveAPI?, bot: VillageBot, prompt: String = "") {
        self.api = api
        self.bot = bot
        self.prompt = prompt
        _selectedAgents = State(initialValue: [bot.id])
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    FadedCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Lad " + bot.name + " skabe noget").font(.title3.bold())
                            Text("Agenten laver en lille aktivitet med værktøjer, når PC’en har ledig tid.")
                            TextField("Hvad må agenten finde på?", text: $brief, axis: .vertical)
                                .lineLimit(3...6)
                            DisclosureGroup("Vælg de figurer, agenten må bruge") {
                                ForEach(profiles) { profile in
                                    Toggle(isOn: Binding(get: { selectedAgents.contains(profile.id) }, set: { yes in
                                        if yes { selectedAgents.insert(profile.id) } else { selectedAgents.remove(profile.id) }
                                    })) {
                                        HStack {
                                            VillageBotAvatar(bot: profile, size: 36, radius: 8)
                                            Text(profile.name)
                                        }
                                    }
                                }
                            }
                            FadedPrimaryButton("Giv agenten opgaven", icon: "sparkles") { create() }
                                .disabled(api == nil || busy || brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                          brief.count > 650 || selectedAgents.isEmpty)
                        }
                    }
                    ForEach(loadedTarget == api?.queueTargetID ? jobs.filter { $0.botID == bot.id } : []) { job in
                        Button { selected = job } label: {
                            FadedCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(job.title).font(.headline)
                                    Text(job.stateTitle).font(.subheadline)
                                    if let note = job.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.buttonStyle(.plain)
                    }
                    if api == nil { Text("Forbind din PC, så agenten kan bygge til landsbyen.") }
                    if busy { ProgressView("Gemmer opgaven på PC’en…") }
                    if let loadError { Text(loadError).foregroundStyle(.secondary) }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                }.padding(FadedSpacing.edge)
            }
            .background { FadedBackground(variant: .village) }
            .navigationTitle("Overraskelser").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Opdatér", systemImage: "arrow.clockwise") { refresh += 1 }.labelStyle(.iconOnly)
                }
            }
            .sheet(item: $selected, onDismiss: { refresh += 1 }) { job in
                if let api, loadedTarget == api.queueTargetID, job.botID == bot.id {
                    VillageSurpriseDetails(api: api, job: job)
                }
            }
            .onChange(of: "\(api?.queueTargetID ?? ""):\(bot.id)") { _, _ in
                selected = nil
                jobs = []
                loadedTarget = nil
                loadError = nil
                notice = nil
            }
            .task(id: "\(phase == .active):\(api?.queueTargetID ?? ""):\(bot.id):\(refresh)") {
                guard phase == .active else { return }
                profiles = (try? MigratedAppData.shared.loadBots().get()) ?? []
                if !profiles.contains(where: { $0.id == bot.id }) { profiles.insert(bot, at: 0) }
                if brief.isEmpty { brief = prompt.isEmpty ? "Lav en nyttig aktivitet til mit atelier med mine valgte figurer." : prompt }
                repeat {
                    await load()
                    guard jobs.contains(where: { ["queued", "building"].contains($0.state) }) else { return }
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                } while !Task.isCancelled && phase == .active
            }
        }
    }

    private func load() async {
        guard let api else { return }
        do {
            jobs = try await VillageSurprise.list(api: api, botID: bot.id)
            loadedTarget = api.queueTargetID
            loadError = nil
        } catch is CancellationError { return }
        catch {
            guard !Task.isCancelled else { return }
            loadError = (error as? APIError)?.title ?? "Aktiviteterne kunne ikke hentes fra PC’en."
        }
    }

    private func create() {
        guard let api, !busy else { return }
        busy = true
        notice = nil
        let figures = Set(profiles.filter { selectedAgents.contains($0.id) }.map {
            VillagePortraitIdentity.name(for: $0) ?? $0.villageFigure
        })
        Task { @MainActor in
            defer { busy = false }
            do {
                let body: [String: Any] = ["action": "create", "brief": brief, "figures": figures.sorted()]
                let result: VillageSurprise = try await api.saleAction("village-surprises/" + createID.uuidString,
                                                                      body: body, bot: bot.id)
                guard result.id == createID, result.botID == bot.id else { throw APIError.malformed }
                createID = UUID()
                refresh += 1
            } catch { notice = (error as? APIError)?.title ?? "Opgaven kunne ikke gemmes." }
        }
    }
}

@MainActor struct VillageSurpriseDetails: View {
    let api: LiveAPI
    @State var job: VillageSurprise
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var notice: String?
    @State private var revision = ""
    @State private var selectedTool: V0LocalTool?
    @State private var deleting = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    scene
                    Text(job.title).font(.title2.bold())
                    Text(job.stateTitle).font(.headline)
                    if let note = job.note { Text(note).foregroundStyle(.secondary) }
                    if let addon = job.addon {
                        if let steps = job.steps, !steps.isEmpty {
                            ForEach(steps.indices, id: \.self) { index in
                                Toggle(isOn: Binding(get: { job.completed?.contains(index) == true }, set: { done in
                                    change("progress", extra: ["index": index, "done": done])
                                })) { Text(steps[index]) }
                            }
                        } else { Text(addon.text) }
                        ForEach(Array(addon.actions.enumerated()), id: \.offset) { _, action in
                            if let tool = V0LocalTool.all.first(where: { $0.id == action.value }) {
                                FadedPrimaryButton(action.label, icon: "wrench.and.screwdriver") { selectedTool = tool }
                            }
                        }
                        Text(ByteCountFormatter.string(fromByteCount: Int64(job.bytes), countStyle: .file))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let checks = job.checks {
                        DisclosureGroup("PC-kontrol") {
                            ForEach(checks, id: \.self) { Label($0, systemImage: "checkmark") }
                                .font(.caption)
                        }
                    }
                    if job.state == "ready" {
                        FadedPrimaryButton("Behold i mine tilføjelser", icon: "tray.and.arrow.down") { change("keep") }
                    }
                    if ["ready", "error", "queued"].contains(job.state) {
                        TextField("Ret idéen", text: $revision, axis: .vertical).lineLimit(2...5)
                        FadedSecondaryButton("Byg en ny version", icon: "arrow.triangle.2.circlepath") {
                            change("revise", extra: ["brief": revision])
                        }.disabled(revision.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || revision.count > 650)
                    }
                    if job.state == "kept" {
                        NavigationLink { CodeAddOnsView(api: api) } label: {
                            Label("Åbn mine tilføjelser", systemImage: "square.grid.2x2")
                        }.frame(minHeight: 44)
                    }
                    if job.state != "building" {
                        Button("Slet aktiviteten", systemImage: "trash", role: .destructive) { deleting = true }
                            .frame(minHeight: 44)
                    }
                    if busy { ProgressView("Gemmer…") }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                }.disabled(busy).padding(FadedSpacing.edge)
            }
            .background { FadedBackground(variant: .village) }
            .navigationTitle("Agentens nye aktivitet").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
            .sheet(item: $selectedTool) { V0LocalToolSheet(tool: $0) }
            .confirmationDialog("Slet aktiviteten og dens gemte tilføjelse?", isPresented: $deleting) {
                Button("Slet", role: .destructive) { change("remove") }
                Button("Annuller", role: .cancel) {}
            }
            .onAppear { revision = job.brief }
            .task(id: phase == .active ? job.state : nil) {
                guard phase == .active else { return }
                while !Task.isCancelled && ["queued", "building"].contains(job.state) {
                    do { try await Task.sleep(for: .seconds(8)) } catch { return }
                    guard !busy, !deleting else { continue }
                    if let response = try? await VillageSurprise.list(api: api, botID: job.botID),
                       !Task.isCancelled, !busy, !deleting,
                       let current = response.first(where: { $0.id == job.id && $0.revision >= job.revision }) {
                        job = current
                    }
                }
            }
        }
    }

    private var scene: some View {
        ZStack(alignment: .bottom) {
            if let image = VillageProductionArt.image("room-research-lab") {
                Image(uiImage: image).resizable().scaledToFill()
            }
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(job.figures, id: \.self) { character in
                    if let image = (["lumi", "harper"].contains(character)
                        ? VillageProductionArt.portrait(character)
                        : VillageProductionArt.still(character: character)) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 100, maxHeight: 130)
                    }
                }
            }.padding(.bottom, 18).padding(.horizontal, 12)
        }
        .frame(height: 235).frame(maxWidth: .infinity).clipped()
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .accessibilityLabel("Aktivitet med de figurer, du har valgt")
    }

    private func change(_ action: String, extra: [String: Any] = [:]) {
        guard !busy else { return }
        busy = true
        notice = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let body = extra.merging(["action": action, "revision": job.revision]) { _, b in b }
                if action == "remove" {
                    struct Removed: Decodable { let removed: Bool }
                    let result: Removed = try await api.saleAction("village-surprises/" + job.id.uuidString, body: body, bot: job.botID)
                    guard result.removed else { throw APIError.malformed }
                    dismiss()
                } else {
                    let result: VillageSurprise = try await api.saleAction("village-surprises/" + job.id.uuidString, body: body, bot: job.botID)
                    guard result.botID == job.botID, result.id == job.id, result.revision >= job.revision else {
                        throw APIError.malformed
                    }
                    job = result
                }
            } catch { notice = (error as? APIError)?.title ?? "Aktiviteten kunne ikke opdateres." }
        }
    }
}

@MainActor struct LivingVillageView: View {
    private typealias Person = LivingVillage.Person
    private enum Page: String, CaseIterable {
        case people = "Beboere", families = "Slægt", history = "Historie"
    }

    @ObservedObject var life: VillageLifeSimulator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedID: String?
    @State private var page: Page = .people
    @State private var creating = false
    @State private var deleting: Person?
    @State private var resetting = false
    @State private var feedback: String?

    init(life: VillageLifeSimulator, selectedID: String? = nil, showHistory: Bool = false) {
        self.life = life
        _selectedID = State(initialValue: selectedID)
        _page = State(initialValue: showHistory ? .history : .people)
    }

    private var people: [Person] {
        life.living.people.values.sorted { a, b in
            if a.generation != b.generation { return a.generation < b.generation }
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    private var chosen: Person? {
        selectedID.flatMap { life.living.people[$0] } ?? people.first
    }

    private func name(_ person: Person) -> String {
        let matches = people.filter { $0.name == person.name }
        guard matches.count > 1, let index = matches.firstIndex(where: { $0.id == person.id }) else { return person.name }
        return "\(person.name) · \(index + 1)"
    }

    private func visit(_ person: Person) {
        feedback = nil
        selectedID = person.id
        page = .people
    }

    var body: some View {
        NavigationStack {
            if life.isDemoClock {
                ContentUnavailableView("Vælg Min landsby", systemImage: "house",
                                       description: Text("Spilpersonerne hører til din gemte landsby."))
                    .toolbar { Button("Luk") { dismiss() } }
            } else {
                content
            }
        }
        .presentationDetents([.large])
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if typeSize.isAccessibilitySize {
                    pagePicker.pickerStyle(.menu)
                } else {
                    pagePicker.pickerStyle(.segmented)
                }
                switch page {
                case .people: residents
                case .families: families
                case .history: history
                }
                resetSection
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .id(page.rawValue + (selectedID ?? ""))
        .foregroundStyle(palette.text)
        .background { FadedBackground(variant: .village) }
        .navigationTitle("Livet i landsbyen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Ny spilperson", systemImage: "person.badge.plus") { creating = true }
                    .labelStyle(.iconOnly).disabled(!life.living.canAdd)
            }
            ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } }
        }
        .sheet(isPresented: $creating) {
            LivingResidentEditor(life: life) { id in
                selectedID = id
                page = .people
                feedback = nil
            }
        }
        .alert(deleting.map { "Slet \(name($0))?" } ?? "Slet spilperson?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { target in
            Button("Slet spilperson", role: .destructive) {
                guard !life.isDemoClock, life.living.people[target.id]?.isLocal == true else { return }
                life.removeResident(target.id)
                feedback = nil
                selectedID = nil
            }
            Button("Annuller", role: .cancel) {}
        } message: { target in
            Text("Du sletter \(name(target)) fra spillet sammen med personens relationer og alle historier, hvor personen indgår. Efterkommere bliver i landsbyen. De beholder en anonym slægtslinje uden personens navn eller id. Dine AI-profiler og opgaver bevares.")
        }
    }

    private var pagePicker: some View {
        Picker("Landsbyliv", selection: $page) {
            ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    @ViewBuilder private var residents: some View {
        if let person = chosen {
            portraitStrip(person)
            biography(person)
            relationships(person)
            powers(person)
        } else {
            ContentUnavailableView("Her er plads til den første", systemImage: "house.and.flag",
                                   description: Text("Giv din første spilperson et navn, et udseende og en personlighed."))
        }
        FadedPrimaryButton("Ny spilperson", icon: "person.badge.plus") { creating = true }
            .disabled(!life.living.canAdd)
        Text(life.living.canAdd
             ? "En spilperson lever lokalt i landsbyen. Den får ingen adgang til dine filer eller rigtige opgaver."
             : "Landsbyen er fuld. Du kan slette en lokal spilperson for at få plads.")
            .font(.footnote).foregroundStyle(palette.secondary)
    }

    private func portraitStrip(_ current: Person) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(people) { person in
                        let active = current.id == person.id
                        Button { visit(person) } label: {
                            VStack(spacing: 4) {
                                LivingPortrait(sprite: person.sprite, size: 60)
                                Text(name(person)).font(.caption.bold()).lineLimit(1)
                            }
                            .frame(width: 92).padding(.vertical, 8)
                            .background(active ? palette.iris.opacity(0.14) : palette.card, in: RoundedRectangle(cornerRadius: 16))
                            .overlay {
                                RoundedRectangle(cornerRadius: 16)
                                    .strokeBorder(active ? palette.iris : palette.border, lineWidth: active ? 2 : 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(name(person))
                        .accessibilityValue(person.trait.title)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .id(person.id)
                    }
                }
            }
            .onChange(of: current.id, initial: true) { _, id in reader.scrollTo(id, anchor: .center) }
        }
    }

    private func biography(_ person: Person) -> some View {
        FadedCard(accent: palette.iris) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    LivingPortrait(sprite: person.sprite, size: 72)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(name(person)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Label(person.trait.title, systemImage: person.trait.symbol)
                            .font(.subheadline.bold()).foregroundStyle(palette.iris)
                        Text("\(person.age) spilår · Generation \(person.generation)")
                            .font(.footnote).foregroundStyle(palette.secondary)
                    }
                }
                Text(person.summary).font(.subheadline)
                ProgressView(value: Double(person.growth), total: 100) {
                    Text("Udvikling")
                } currentValueLabel: { Text("\(person.growth) %").monospacedDigit() }
                    .font(.caption.bold()).tint(palette.iris)
                if person.isLocal {
                    Divider()
                    Button("Slet spilperson", systemImage: "trash", role: .destructive) {
                        deleting = person
                    }
                    .frame(minHeight: 44)
                    .accessibilityLabel("Slet spilpersonen " + name(person))
                } else {
                    Label("AI-profil · administreres på Kontoret", systemImage: "desktopcomputer")
                        .font(.footnote).foregroundStyle(palette.secondary)
                }
            }
        }
    }

    private func relation(_ person: Person, to other: Person) -> String? {
        var labels: [String] = []
        if person.parents.contains(other.id) { labels.append("Forælder") }
        if other.parents.contains(person.id) { labels.append("Barn") }
        if person.partnerID == other.id { labels.append("Partner") }
        let score = life.living.bond(person.id, other.id)
        if score >= 70 { labels.append("Nære venner") }
        else if score >= 30 { labels.append("Venner") }
        if score != 0 { labels.append("Tillid " + (score > 0 ? "+" : "") + String(score)) }
        return labels.isEmpty ? nil : labels.joined(separator: " · ")
    }

    private func personLink(_ person: Person, detail: String) -> some View {
        Button { visit(person) } label: {
            HStack(spacing: 10) {
                LivingPortrait(sprite: person.sprite, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name(person)).font(.subheadline.bold())
                    Text(detail).font(.caption).foregroundStyle(palette.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption)
            }
            .multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Vis beboer")
    }

    private func relationships(_ person: Person) -> some View {
        let others = people.filter { $0.id != person.id && relation(person, to: $0) != nil }
        return FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Relationer", systemImage: "person.2.fill").font(.headline)
                if others.isEmpty {
                    Text("Ingen registrerede bånd endnu.").font(.subheadline).foregroundStyle(palette.secondary)
                }
                ForEach(others) { other in
                    personLink(other, detail: relation(person, to: other) ?? "")
                }
            }
        }
    }

    private func effect(_ power: LivingVillage.Power, for person: Person) -> String {
        switch power {
        case .encourage: "Giver op til 10 udviklingspoint."
        case .mediate: "Hjælper ved den største konflikt og øger tilliden mellem de to med 25."
        case .inspire: person.trait == .creative
            ? "Giver op til 5 udviklingspoint og gør forskningsværkstedet til førstevalg i to minutter."
            : "Giver op til 5 udviklingspoint og gør videostudiet til førstevalg i to minutter."
        }
    }

    private func powers(_ person: Person) -> some View {
        return FadedCard(accent: palette.lime) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Grib ind", systemImage: "sparkles").font(.headline)
                if life.paused {
                    Label("Fortsæt landsbylivet for at bruge dine kræfter.", systemImage: "pause.circle")
                        .font(.subheadline)
                }
                ForEach(LivingVillage.Power.allCases, id: \.rawValue) { power in
                    Button {
                        guard !life.isDemoClock else { return }
                        let previous = life.living.stories.first?.id
                        if life.usePower(power, on: person.id) {
                            if let story = life.living.stories.first, story.id != previous {
                                feedback = story.text
                            } else {
                                feedback = "\(power.title) · \(name(person))"
                            }
                        } else {
                            feedback = power == .mediate ? "Der er ingen åben konflikt at mægle i lige nu." :
                                "Kunne ikke bruge denne kraft lige nu."
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: power.symbol).font(.title3).foregroundStyle(palette.lime)
                                .frame(width: 32, height: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(power.title).font(.subheadline.bold())
                                Text(effect(power, for: person))
                                    .font(.caption).foregroundStyle(palette.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle()).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    .disabled(life.paused)
                }
                if let feedback {
                    Divider()
                    Text(feedback).font(.subheadline).accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
    }

    @ViewBuilder private var families: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Lad familier vokse", isOn: Binding(
                    get: { life.living.autoFamilies },
                    set: { if !life.isDemoClock { life.setFamilies($0) } }
                )).tint(palette.lime)
                Text("Voksne uden fælles slægt kan danne par efter flere gode møder på forskellige dage. De kan få op til to børn. Børn bliver voksne efter seks kalenderdage. Slår du det fra, bevarer du de familier, der allerede er her.")
                    .font(.footnote).foregroundStyle(palette.secondary)
            }
        }
        let generations = Set(people.map(\.generation)).sorted()
        if generations.isEmpty {
            Text("Opret en spilperson under Beboere for at starte den første generation.")
                .foregroundStyle(palette.secondary)
        }
        ForEach(generations, id: \.self) { generation in
            FadedCard {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Generation \(generation)", systemImage: "leaf.fill")
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(people.filter { $0.generation == generation }) { person in
                        personLink(person, detail: familyDetail(person))
                    }
                }
            }
        }
    }

    private func familyDetail(_ person: Person) -> String {
        var lines = ["\(person.age) år · " + (person.isChild ? "Barn" : "Voksen")]
        let parents = person.parents.compactMap { life.living.people[$0] }.map { name($0) }
        if !parents.isEmpty {
            lines.append("Barn af " + parents.joined(separator: " og "))
        }
        if let id = person.partnerID, let partner = life.living.people[id] {
            lines.append("Partner med " + name(partner))
        }
        return lines.joined(separator: "\n")
    }

    @ViewBuilder private var history: some View {
        if life.living.stories.isEmpty {
            ContentUnavailableView("Historien begynder her", systemImage: "book",
                                   description: Text("Når noget sker mellem beboerne, kan du læse om det her."))
        }
        ForEach(life.living.stories) { story in
            FadedCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label(story.date.formatted(date: .abbreviated, time: .shortened), systemImage: story.symbol)
                        .font(.caption.bold()).foregroundStyle(palette.iris)
                    Text(story.text).font(.subheadline)
                    ForEach(people.filter { story.ids.contains($0.id) }) { person in
                        Button { visit(person) } label: {
                            Label(name(person), systemImage: "person.crop.circle")
                                .font(.subheadline.bold()).frame(minHeight: 44)
                        }
                        .foregroundStyle(palette.lime)
                        .accessibilityHint("Vis beboer")
                    }
                }
            }
        }
    }

    private var resetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            FadedSecondaryButton("Nulstil spilpersoner og slægt", icon: "trash", role: .destructive) {
                resetting = true
            }
            .alert("Start landsbylivet forfra?", isPresented: $resetting) {
                Button("Nulstil landsbylivet", role: .destructive) {
                    guard !life.isDemoClock else { return }
                    life.resetResidents()
                    selectedID = nil
                    feedback = nil
                    page = .people
                }
                Button("Annuller", role: .cancel) {}
            } message: {
                Text("Alle lokale spilpersoner, børn, slægtslinjer, relationer, historier og personlighedsfremskridt her slettes. Landsbylivet starter forfra med dine eksisterende AI’er. AI-profiler, den separate landsbybog og rigtige opgaver bevares.")
            }
        }
        .padding(.top, 8)
    }
}

@MainActor private struct LivingPortrait: View {
    let sprite: String
    let size: CGFloat

    var body: some View {
        Group {
            if let image = VillageProductionArt.still(character: sprite) {
                Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
            } else {
                Image(systemName: "person.fill").font(.title)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

@MainActor private struct LivingResidentEditor: View {
    @ObservedObject var life: VillageLifeSimulator
    let added: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var name = ""
    @State private var trait: LivingVillage.Trait = .curious
    @State private var sprite = "adam"
    @State private var error: String?
    @FocusState private var naming: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    @State private var saved = false
    private var valid: Bool { !saved && (1...40).contains(trimmed.count) && life.living.canAdd && !life.isDemoClock }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    FadedCard(accent: palette.iris) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                LivingPortrait(sprite: sprite, size: 78)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(trimmed.isEmpty ? "Ny beboer" : trimmed).font(.title2.bold()).lineLimit(2)
                                    Label(trait.title, systemImage: trait.symbol).font(.subheadline.bold())
                                        .foregroundStyle(palette.iris)
                                }
                            }
                            TextField("Navn på spilpersonen", text: $name)
                                .focused($naming).textContentType(.nickname)
                                .textInputAutocapitalization(.words).autocorrectionDisabled()
                                .textFieldStyle(.roundedBorder)
                                .submitLabel(.done).onSubmit { naming = false }
                            Text("\(trimmed.count) af 40 tegn")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(trimmed.count > 40 ? palette.coralText : palette.secondary)
                        }
                    }
                    Text("Personlighed").font(.headline).accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 220 : 135))], spacing: 10) {
                        ForEach(LivingVillage.Trait.allCases, id: \.rawValue) { choice in
                            Button { trait = choice } label: {
                                Label(choice.title, systemImage: choice.symbol)
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(trait == choice ? palette.iris : palette.card, in: RoundedRectangle(cornerRadius: 14))
                                    .foregroundStyle(trait == choice ? palette.onIris : palette.text)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(trait == choice ? .isSelected : [])
                        }
                    }
                    if trait == .bully {
                        Text("En bølle kan skabe uenighed, men bliver til en spøgefugl efter to forsoninger.")
                            .font(.footnote).foregroundStyle(palette.secondary)
                    }
                    Text("Udseende").font(.headline).accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84))], spacing: 12) {
                        ForEach(VillageCharacterCatalog.all) { figure in
                            Button { sprite = figure.id } label: {
                                LivingPortrait(sprite: figure.id, size: 76)
                                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                                    .background(palette.card, in: RoundedRectangle(cornerRadius: 16))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 16)
                                            .strokeBorder(sprite == figure.id ? palette.iris : palette.border,
                                                          lineWidth: sprite == figure.id ? 3 : 1)
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if sprite == figure.id {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(palette.iris).padding(5)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(figure.detail)
                            .accessibilityAddTraits(sprite == figure.id ? .isSelected : [])
                        }
                    }
                    Text("Figuren og personligheden gemmes kun i det lokale spil.")
                        .font(.footnote).foregroundStyle(palette.secondary)
                    if !life.living.canAdd {
                        Text("Der er ikke plads til flere spilpersoner.").foregroundStyle(palette.coralText)
                    }
                    if let error { Text(error).foregroundStyle(palette.coralText) }
                    FadedPrimaryButton("Opret spilperson", icon: "plus", action: save).disabled(!valid)
                }
                .padding(FadedSpacing.edge).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { FadedBackground(variant: .village) }
            .foregroundStyle(palette.text)
            .navigationTitle("Ny spilperson").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Opret", action: save).disabled(!valid) }
            }
        }
    }

    private func save() {
        guard valid else { return }
        guard let id = life.addResident(name: trimmed, trait: trait, sprite: sprite) else {
            error = "Spilpersonen kunne ikke oprettes. Prøv igen."
            return
        }
        saved = true
        added(id)
        dismiss()
    }
}
