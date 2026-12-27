import Charts
import SwiftUI

@MainActor struct AssistantPagesView: View {
    let owner: UUID
    var initialPage: String? = nil
    let refresh: (String) async throws -> Void

    @State private var pages: [AssistantPage] = []
    private var ownPages: [AssistantPage] { pages.filter { $0.owner == owner } }
    @State private var selectedID: String?
    @State private var loadedOwner: UUID?
    private var loaded: Bool { loadedOwner == owner }
    @State private var loadIssue: String?
    @State private var listRequest: UUID?
    @State private var creating = false
    @State private var topic = ""
    @State private var instruction = ""
    @State private var adding = false
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    private let store = AssistantPageStore.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.l) {
                    HStack {
                        Text("Mine sider").font(.largeTitle.bold())
                        Spacer()
                        Button("Ny side", systemImage: "plus") { adding = true }
                            .labelStyle(.iconOnly).font(.title2.bold()).frame(width: 46, height: 46)
                            .foregroundStyle(palette.isDark ? Color.black : Color.white)
                            .background(palette.iris, in: RoundedRectangle(cornerRadius: 16))
                            .disabled(!loaded || creating)
                    }
                    if creating || (!loaded && loadIssue == nil) {
                        ProgressView(creating ? "Åbner siden…" : "Henter Pages…")
                    } else if let loadIssue {
                        Label(loadIssue, systemImage: "exclamationmark.circle").foregroundStyle(palette.secondary)
                        Button("Prøv igen", systemImage: "arrow.clockwise") { Task { await load() } }
                            .frame(minHeight: 44)
                    }
                    if let notice { Label(notice, systemImage: "info.circle").foregroundStyle(palette.secondary) }
                    ForEach(ownPages) { page in pageRow(page) }
                    if loaded {
                        Button { adding = true } label: {
                            MuseChoice(title: "Følg et nyt emne", icon: "pencil", height: 110)
                        }.buttonStyle(MusePress()).disabled(creating)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 12, alignment: .top)]) {
                            if !ownPages.contains(where: { $0.id == AssistantPage.mineBilfundID }) {
                                Button { createMineBilfund(demo: false) } label: {
                                    MuseChoice(title: "Bilskabelon", icon: "tag", height: 74)
                                }
                            }
                            if !ownPages.contains(where: \.isDemo) {
                                Button { createMineBilfund(demo: true) } label: {
                                    MuseChoice(title: "Prøv demoen", icon: "chart.xyaxis.line", height: 74)
                                }
                            }
                        }.buttonStyle(MusePress()).disabled(creating)
                    }
                }
                .frame(maxWidth: 760)
                .padding(FadedSpacing.edge)
                .frame(maxWidth: .infinity)
            }
            .background { FadedBackground(variant: .pages) }
            .foregroundStyle(palette.text)
            .navigationTitle("Pages")
            .sheet(isPresented: $adding) {
                NavigationStack {
                    Form {
                        Section("Hvad vil du følge?") {
                            TextField("Sidens navn", text: $topic)
                                .textFieldStyle(.fadedTask)
                            TextField("Hvad skal jeg følge? Tilføj evt. kilder.", text: $instruction, axis: .vertical).lineLimit(3...8)
                                .textFieldStyle(.fadedTask)
                            if let problem = newPageProblem {
                                Label(problem, systemImage: "info.circle").font(.footnote)
                            }
                        }.museRowSurface()
                        Text("Gemmes lokalt. Indsæt link eller regnestykke og vælg Opdatér nu.")
                        if let notice { Text(notice) }
                    }.musePageSurface().navigationTitle("Ny side")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Annuller") { adding = false }.disabled(creating) }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Opret") { makePage() }.disabled(creating || newPageProblem != nil)
                            }
                        }
                }.interactiveDismissDisabled(creating)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
            .navigationDestination(item: $selectedID) { id in
                AssistantPageDetail(owner: owner, id: id, refresh: refresh)
            }
            .refreshable { await load() }
            .task(id: owner) {
                if loadedOwner != owner { selectedID = nil; notice = nil; pages = [] }
                await load()
                guard !Task.isCancelled, loaded else { return }
                if let initialPage, ownPages.contains(where: { $0.id == initialPage }) { selectedID = initialPage }
            }
            .onReceive(NotificationCenter.default.publisher(for: .assistantPagesChanged)) { _ in
                Task { await load() }
            }
        }
    }

    private func pageRow(_ page: AssistantPage) -> some View {
        Button {
            selectedID = page.id
        } label: {
            FadedCard {
                HStack(alignment: .top, spacing: FadedSpacing.m) {
                    Image(systemName: page.isMineBilfund ? "car.fill" : "chart.bar.xaxis")
                        .foregroundStyle(palette.cyan)
                        .frame(width: 26)
                        .padding(.top, 3)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: FadedSpacing.s) {
                        HStack(alignment: .firstTextBaseline, spacing: FadedSpacing.s) {
                            Text(page.title).font(.headline)
                            if page.isDemo { FadedBadge("Demo", tone: .info) }
                        }
                        if let metric = page.content.kpis.first {
                            Text(metric.label).font(.caption).foregroundStyle(palette.secondary)
                            Text(metric.value).font(.title.bold()).monospacedDigit()
                            if let delta = metric.delta { Text(delta).font(.subheadline.bold()).foregroundStyle(palette.iris) }
                        }
                        if let line = page.content.charts.first, line.type == .line, let series = line.datasets.first {
                            let continuous = !series.values.contains(nil)
                            Chart {
                                ForEach(series.values.indices, id: \.self) { i in
                                    if let value = series.values[i] {
                                        PointMark(x: .value("Punkt", i), y: .value("Værdi", value)).foregroundStyle(palette.cyan)
                                        if continuous {
                                            LineMark(x: .value("Punkt", i), y: .value("Værdi", value)).foregroundStyle(palette.cyan)
                                        }
                                    }
                                }
                            }.chartXAxis(.hidden).frame(height: 110).accessibilityLabel(line.title)
                            Text(line.title).font(.caption)
                        }
                        if !page.content.summary.isEmpty {
                            Text(page.content.summary).lineLimit(2).foregroundStyle(palette.secondary)
                        }
                        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                            Text("Gemt \(page.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                            if !page.isDemo {
                                Label(page.planSummary, systemImage: page.planSymbol)
                                if page.lastRefreshProblem != nil {
                                    Label("Sidste forsøg lykkedes ikke", systemImage: "exclamationmark.triangle")
                                        .foregroundStyle(palette.warning)
                                }
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondary).accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        guard !Task.isCancelled else { return }
        let request = UUID()
        listRequest = request
        loadIssue = nil
        do {
            let current = try await store.list(owner: owner)
            guard !Task.isCancelled, listRequest == request else { return }
            pages = current
            loadedOwner = owner
        } catch {
            guard !Task.isCancelled, listRequest == request else { return }
            loadedOwner = nil
            loadIssue = error.localizedDescription
        }
    }

    private var newPageProblem: String? {
        let name = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if AssistantPage.slug(name).isEmpty { return "Giv siden et navn med bogstaver eller tal." }
        if name.count > 120 || name.utf8.count > 480 { return "Forkort navnet til højst 120 tegn." }
        if prompt.isEmpty { return "Skriv, hvad FadedAI skal undersøge eller beregne." }
        if prompt.utf8.count > 4_000 { return "Forkort instruktionen. Den fylder mere end 4.000 byte." }
        return nil
    }

    private func makePage() {
        guard loaded, !creating, newPageProblem == nil else { return }
        let title = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = String(AssistantPage.slug(title).prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard id != AssistantPage.mineBilfundID else { notice = "Vælg bilskabelonen eller et andet navn."; return }
        creating = true
        notice = nil
        Task {
            defer { creating = false }
            do {
                let page = try await store.create(id: id, owner: owner, title: title,
                    content: .init(summary: "Afventer første opdatering."), refreshPrompt: prompt)
                await load()
                adding = false
                topic = ""; instruction = ""
                selectedID = page.id
            } catch { notice = error.localizedDescription }
        }
    }

    private func createMineBilfund(demo: Bool) {
        guard loaded, !creating else { return }
        creating = true
        notice = nil
        Task {
            defer { creating = false }
            do {
                let page: AssistantPage
                if demo { page = try await store.seedMineBilfund(owner: owner) }
                else { page = try await store.createMineBilfund(owner: owner) }
                await load()
                selectedID = page.id
            } catch {
                notice = error.localizedDescription
            }
        }
    }
}

@MainActor struct AssistantPageDetail: View {
    let owner: UUID
    let id: String
    var resultLink: AssistantPageTools.ResultLink? = nil
    let refresh: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @State private var page: AssistantPage?
    @State private var notice: String?
    @State private var updating = false
    @State private var savingFavorite = false
    @State private var editingSchedule: AssistantPage?
    @State private var deleteCandidate: AssistantPage?
    @State private var confirmingDelete = false
    @State private var deleting = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var maxPrice = ""
    @State private var onlyFavorites = false
    @State private var ordering: [Int: AssistantPage.Table.Sort] = [:]
    @State private var comparisonToClear: AssistantPage?
    @State private var editingOffer: PoloOfferEditor.Selection?
    private let store = AssistantPageStore.shared

    private var visiblePage: AssistantPage? {
        guard let page, page.owner == owner, page.id == id else { return nil }
        return page
    }

    var body: some View {
        pageScroll
            .task(id: owner.uuidString + id) {
                resetFilters()
                await load()
            }
            .onReceive(NotificationCenter.default.publisher(for: .assistantPagesChanged)) { _ in
                Task { await load() }
            }
            .sheet(item: $editingSchedule) { snapshot in
                // Keep the draft bound to the version the user opened even if another run finishes.
                AssistantPageScheduleEditor(page: snapshot, saved: { editingSchedule = nil })
            }
            .sheet(item: $editingOffer) { selection in
                if selection.page.owner == owner, selection.page.id == id, selection.page.instanceID == page?.instanceID {
                    PoloOfferEditor(selection: selection)
                }
            }
            .confirmationDialog("Slet denne Page?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Slet Page", role: .destructive) {
                    if let deleteCandidate { deletePage(deleteCandidate) }
                }
                Button("Annuller", role: .cancel) { deleteCandidate = nil }
            } message: {
                Text("Siden, dens sammenligning, opdateringsplan, favoritter, eventuelle indbytningstilbud og historik slettes fra FadedAI. Eksterne kilder og oplysninger i andre dele af appen bevares.")
            }
            .alert("Slet sammenligningen?", isPresented: Binding<Bool>(
                get: { comparisonToClear != nil }, set: { if !$0 { comparisonToClear = nil } }
            ), presenting: comparisonToClear) { candidate in
                Button("Slet sammenligning", role: .destructive) {
                    Task {
                        do {
                            try await store.clearComparison(id: id, owner: owner, expectedVersion: candidate.version,
                                                            expectedInstanceID: candidate.instanceID)
                            await load()
                        } catch { notice = error.localizedDescription }
                    }
                }
                Button("Annuller", role: .cancel) {}
            } message: { _ in
                Text("De sammenlignede rækker fjernes. Siden og historikken med tidligere nøgletal bevares. Næste indholdsopdatering laver en ny sammenligning.")
            }
    }

    private var pageScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.l) {
                if let page = visiblePage {
                    overview(page)
                    tables(page)
                    history(page)
                    management(page)
                } else if let message = notice {
                    Label(message, systemImage: "exclamationmark.circle")
                    Button("Prøv igen", systemImage: "arrow.clockwise") {
                        self.notice = nil
                        Task { await load() }
                    }.frame(minHeight: 44)
                } else {
                    ProgressView("Åbner siden…")
                }
            }
            .frame(maxWidth: 760)
            .padding(FadedSpacing.edge)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground(variant: .pages) }
        .foregroundStyle(palette.text)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(visiblePage?.title ?? "Page")
    }

    @ViewBuilder private func overview(_ page: AssistantPage) -> some View {
        header(page)
        if let notice {
            FadedCard(size: .compact) { Label(notice, systemImage: "info.circle") }
                .accessibilityAddTraits(.updatesFrequently)
        }
        if !page.content.summary.isEmpty && !(page.lastRefreshProblem != nil && page.content.summary == "Afventer første opdatering.") {
            summary(page.content.summary)
        }
        if let layout = page.content.collection {
            PageCollectionView(page: page, layout: layout).id(page.instanceID.uuidString + String(page.version))
        }
        if let changes = page.comparison { comparisonCard(changes, page: page) }
        if !page.content.kpis.isEmpty { kpis(page.content.kpis) }
        ForEach(page.content.charts, id: \.id) { data in
            AssistantPageChartView(data: data)
        }
    }

    @ViewBuilder private func tables(_ page: AssistantPage) -> some View {
        if page.isMineBilfund {
            carControls(page)
            retiredOffers(page)
        } else if !page.content.tables.isEmpty {
            FadedSearchField(title: "Søg i tabeller", query: $query, focus: $searchFocused) { query = ""; searchFocused = true }
        }
        if !query.isEmpty || !maxPrice.isEmpty || onlyFavorites || !ordering.isEmpty {
            Button("Nulstil filtre og sortering", systemImage: "arrow.counterclockwise") {
                resetFilters()
            }.frame(minHeight: 44)
        }
        ForEach(page.content.tables.indices, id: \.self) { index in
            detailTable(page.content.tables[index], index: index, page: page)
        }
        if page.isMineBilfund && page.content.tables.isEmpty && !onlyFavorites && page.canRefresh && page.lastRefreshProblem == nil {
            FadedCard { Text("Der er ingen bilfund endnu. Tryk Opdatér nu for at søge.") }
        }
    }

    private func header(_ page: AssistantPage) -> some View {
        FadedCard(size: .hero, accent: palette.cyan) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                Text(page.title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if page.isDemo { FadedBadge("Demo · fiktive data", tone: .info) }
                Text("Version \(page.version) · Gemt \(page.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondary)
                if !page.isDemo {
                    if let success = page.lastSuccessfulRunAt {
                        Label("Senest gennemført \(success.formatted(date: .abbreviated, time: .shortened))", systemImage: "checkmark.circle")
                            .font(.subheadline)
                    }
                    if !updating, !page.refreshing, let due = page.nextRunAt, due <= Date() {
                        let busy = LocalCompute.isRunning || LocalCompute.queuedCount > 0
                        let access = PhoneAgentToolAccess.allowed("set_page_schedule", owner: page.owner)
                        let reason = !access ? "AI’en mangler adgang." : (busy ? "Telefonen er optaget." : "Afventer næste kontrol.")
                        Label(reason + " Viser senest gemte indhold.", systemImage: "clock")
                            .font(.subheadline)
                    }
                    if updating || page.refreshing {
                        ProgressView("Opdaterer…").accessibilityAddTraits(.updatesFrequently)
                    } else {
                        refreshOptions(page)
                    }
                }
            }
        }
    }

    @ViewBuilder private func refreshOptions(_ page: AssistantPage) -> some View {
        if let problem = page.lastRefreshProblem {
            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                Label(runName(problem.state), systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.warning)
                let first = page.lastSuccessfulRunAt == nil && page.content.summary == "Afventer første opdatering."
                Text("Forsøg \(problem.startedAt.formatted(date: .abbreviated, time: .shortened)) · " +
                     (first ? "Siden er gemt. Der er endnu ingen resultater." : "Gemte data er bevaret."))
                    .font(.caption).foregroundStyle(palette.secondary)
                if let reason = problem.message, !reason.isEmpty {
                    Text(reason.replacingOccurrences(of: "\nSidste gemte resultat er bevaret.", with: "")).font(.subheadline)
                }
                Button("Ret instruktion og kilder", systemImage: "pencil") { editingSchedule = page }
                    .frame(minHeight: 44).disabled(deleting)
            }
        }
        if page.canRefresh {
            FadedPrimaryButton(page.lastRefreshProblem == nil ? "Opdatér nu" : "Prøv igen", icon: "arrow.clockwise") { update() }
                .disabled(deleting)
            Button { editingSchedule = page } label: {
                Label(page.planSummary, systemImage: page.planSymbol).font(.subheadline)
                    .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityHint("Redigér instruktion og opdateringsplan")
            .disabled(deleting)
        } else {
            Text("Beskriv, hvad FadedAI skal tjekke, før du opdaterer siden.")
                .font(.subheadline).foregroundStyle(palette.secondary)
            FadedPrimaryButton("Tilføj instruktion", icon: "pencil") { editingSchedule = page }
                .disabled(deleting)
        }
    }

    private func summary(_ text: String) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("Status")
                Text(text)
            }
        }
    }

    private func kpis(_ metrics: [AssistantPage.KPI]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: FadedSpacing.m)], spacing: FadedSpacing.m) {
            ForEach(metrics.indices, id: \.self) { index in
                let metric = metrics[index]
                FadedCard {
                    VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                        Text(metric.label).font(.subheadline).foregroundStyle(palette.secondary)
                        Text(metric.value).font(.title2.weight(.semibold)).monospacedDigit()
                        if let target = metric.target {
                            Text("Mål \(target)").font(.caption).foregroundStyle(palette.secondary)
                        }
                        if let delta = metric.delta {
                            Label(delta, systemImage: trendIcon(metric.trend))
                                .font(.caption.weight(.medium))
                                .accessibilityLabel(trendLabel(metric.trend) + " " + delta)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func trendIcon(_ trend: AssistantPage.Trend) -> String {
        switch trend {
        case .up: "arrow.up.right"
        case .down: "arrow.down.right"
        case .neutral: "minus"
        }
    }

    private func trendLabel(_ trend: AssistantPage.Trend) -> String {
        switch trend {
        case .up: "Stigning"
        case .down: "Fald"
        case .neutral: "Ændring"
        }
    }

    private func comparisonCard(_ changes: AssistantPage.Comparison, page: AssistantPage) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("Seneste indholdsopdatering · v\(changes.beforeVersion) → v\(changes.afterVersion)")
                MusePanel("\(changes.metrics.count) nøgletal · \(changes.rows.count) rækker med ændringer", icon: "chart.xyaxis.line") {
                    VStack(alignment: .leading, spacing: FadedSpacing.m) {
                        Text("Gemte tal. Du åbner selv kilderne.")
                            .font(.footnote).foregroundStyle(palette.secondary)
                        if changes.partial {
                            Label("Udsnit. Kun entydige nøgletal og rækker med ét unikt link kan sammenlignes. Højst 40 rækkeændringer vises.",
                                  systemImage: "info.circle").font(.footnote)
                        }
                        ForEach(changes.metrics, id: \.label) { metric in
                            valueDifference(metric)
                        }
                        ForEach(changes.rows, id: \.source) { row in
                            Divider()
                            comparisonRow(row)
                        }
                        if !page.isDemo {
                            Button("Slet sammenligning", systemImage: "trash", role: .destructive) {
                                comparisonToClear = page
                            }.frame(minHeight: 44).disabled(updating || deleting || page.refreshing)
                        }
                    }.padding(.top, FadedSpacing.s)
                }
            }
        }
    }

    private func valueDifference(_ change: AssistantPage.Comparison.Value) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: change.label).font(.caption).foregroundStyle(palette.secondary)
            Text(verbatim: (change.before ?? "Ikke med før") + " → " + (change.after ?? "Ikke med nu"))
                .font(.subheadline.weight(.medium)).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }

    private func comparisonRow(_ row: AssistantPage.Comparison.Row) -> some View {
        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            Text(verbatim: row.title).font(.headline)
            switch row.kind {
            case .added: Label("Nyt link i opslaget", systemImage: "plus.circle")
            case .changed: Label("Samme link, nye oplysninger", systemImage: "arrow.triangle.2.circlepath")
            case .absent: Label("Ikke med i dette opslag. Årsag ukendt.", systemImage: "questionmark.circle")
            }
            ForEach(row.changes, id: \.label) { change in
                valueDifference(change)
            }
            if let url = AssistantWatchRequest.url(row.source) {
                Link(destination: url) {
                    Label(url.host ?? "Åbn kilde", systemImage: "arrow.up.right").frame(minHeight: 44)
                }
            }
        }
    }

    private func sortMenu(_ table: AssistantPage.Table, index: Int, count: Int) -> some View {
        let current = ordering[index]
        return HStack {
            Text("\(count) af \(table.rows.count)").font(.caption).foregroundStyle(palette.secondary)
            Spacer()
            Menu {
                ForEach(table.columns.indices, id: \.self) { column in
                    Button(table.columns[column]) {
                        ordering[index] = .init(column: column, heading: table.columns[column])
                    }
                }
                if let current {
                    Divider()
                    Button(current.descending ? "Vis stigende" : "Vis faldende") {
                        ordering[index]?.descending.toggle()
                    }
                    Button("Oprindelig rækkefølge") { ordering[index] = nil }
                }
            } label: {
                Label(current?.heading ?? "Sortér",
                      systemImage: current.map { $0.descending ? "arrow.down" : "arrow.up" } ?? "arrow.up.arrow.down")
                    .frame(minHeight: 44)
            }
        }
    }

    private func carControls(_ page: AssistantPage) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedSectionLabel("Find i dine bilfund")
                FadedSearchField(title: "Søg efter bil, område eller indbytning", query: $query, focus: $searchFocused) { query = ""; searchFocused = true }
                TextField("Makspris i kr.", text: $maxPrice)
                    .textFieldStyle(.fadedTask)
                    .keyboardType(.numberPad)
                Toggle("Kun favoritter", isOn: $onlyFavorites)
                if onlyFavorites {
                    if page.favorites.isEmpty {
                        Text("Du har ingen favoritter endnu. Gem en bil med stjernen ved kilden.")
                            .foregroundStyle(palette.secondary)
                    }
                    let currentURLs = Set(page.content.tables.flatMap { $0.rows.compactMap(sourceURL) })
                    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    let savedOnly = page.favorites.filter { favorite in
                        !currentURLs.contains(favorite.url) && (term.isEmpty || favorite.title.localizedStandardContains(term))
                    }
                    if !savedOnly.isEmpty {
                        if AssistantPage.danishPrice(maxPrice) == nil {
                            Text("Gemte biler uden pris fra seneste opslag").font(.subheadline)
                            ForEach(savedOnly) { favorite in
                                HStack {
                                    Link(favorite.title, destination: favorite.url)
                                    Spacer()
                                    Button("Fjern favorit", systemImage: "star.slash") {
                                        changeFavorite(favorite, alreadyFavorite: true)
                                    }
                                    .labelStyle(.iconOnly)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .disabled(savingFavorite || deleting)
                                }
                            }
                        } else {
                            Text("Favoritter uden aktuel pris vises, når du fjerner maksprisen.")
                                .foregroundStyle(palette.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func retiredOffers(_ page: AssistantPage) -> some View {
        let currentSources = Set(page.carListings.map(\.source))
        let old = (page.poloOffers ?? []).filter { !currentSources.contains($0.id) }
        if !old.isEmpty {
            FadedCard {
                MusePanel("Tidligere tilbud på din Polo · \(old.count)", icon: "tag") {
                    Text("Disse biler var ikke med sidst og tæller ikke med.")
                        .font(.subheadline).foregroundStyle(palette.secondary)
                    ForEach(old) { offer in
                        Button {
                            editingOffer = .init(page: page, listing: offer.listing, previous: offer)
                        } label: {
                            Label(offer.listing.title + " · " + offer.offeredAt.formatted(date: .abbreviated, time: .omitted),
                                  systemImage: "archivebox").frame(minHeight: 44)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func poloAction(_ page: AssistantPage, car: AssistantPage.CarListing) -> some View {
        let previous = page.poloOffers?.first { $0.id == car.source }
        if let check = page.carCheck {
            let date = check.date.formatted(date: .abbreviated, time: .shortened)
            switch check.state(for: car) {
            case .new: Label("Ny i opslaget · " + date, systemImage: "sparkle")
            case .checkedAgain: Label("Genkontrolleret · " + date, systemImage: "arrow.clockwise")
            case .old: Label("Opslag mindst 7 dage gammelt · " + date, systemImage: "clock.badge.exclamationmark")
            }
        } else {
            Text("Dato for opslag ukendt").foregroundStyle(palette.secondary)
        }
        if let offer = page.activeOffer(for: car) {
            Text("Dit tilbud fra " + offer.offeredAt.formatted(date: .abbreviated, time: .omitted))
                .font(.caption).foregroundStyle(palette.secondary)
            Text(offer.calculation).font(.subheadline.bold()).monospacedDigit()
        } else if previous != nil {
            Text("Annoncen eller prisen er ændret. Tjek tilbuddet igen.").font(.subheadline)
        }
        Button(previous == nil ? "Tilføj tilbud på min Polo" : "Vis, ret eller slet tilbud", systemImage: "car") {
            editingOffer = .init(page: page, listing: car, previous: previous)
        }
        // UX S9: ingen lokal tint-overstyring — rodens accent gælder.
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 44).disabled(updating || deleting)
    }

    private func detailTable(_ table: AssistantPage.Table, index tableIndex: Int, page: AssistantPage) -> some View {
        let filtered = table.rows.indices.filter { matches(table.rows[$0], table: table, favorites: page.favorites) }
        let visible = table.ordered(filtered, by: ordering[tableIndex])
        let cars = page.carListings
        return FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedSectionLabel(table.title)
                if table.rows.count > 1 { sortMenu(table, index: tableIndex, count: visible.count) }
                if visible.isEmpty {
                    Text("Ingen rækker matcher.").foregroundStyle(palette.secondary)
                }
                ForEach(visible, id: \.self) { index in
                    if index != visible.first { Divider() }
                    let row = table.rows[index]
                    VStack(alignment: .leading, spacing: FadedSpacing.s) {
                        ForEach(table.columns.indices, id: \.self) { column in
                            if row.indices.contains(column) {
                                tableCell(table.columns[column], value: row[column], emphasized: column == 0)
                            }
                        }
                        if page.isMineBilfund, let url = sourceURL(row) {
                            if let car = cars.first(where: { $0.source == url.absoluteString }) {
                                poloAction(page, car: car)
                            }
                            let favorite = AssistantPage.Favorite(url: url, title: row.first ?? url.host ?? "Bil")
                            let selected = page.favorites.contains(where: { $0.url == url })
                            Button(selected ? "Fjern favorit" : "Gem som favorit", systemImage: selected ? "star.fill" : "star") {
                                changeFavorite(favorite, alreadyFavorite: selected)
                            }
                            .font(.subheadline.weight(.semibold))
                            // UX S9: ingen lokal tint-overstyring — rodens accent gælder.
                            .frame(minHeight: 44)
                            .disabled(savingFavorite || deleting)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func tableCell(_ label: String, value: String, emphasized: Bool) -> some View {
        if let url = AssistantWatchRequest.url(value) {
            Link(destination: url) {
                Label("\(label) · \(url.host ?? url.absoluteString)", systemImage: "arrow.up.right")
                    .frame(minHeight: 44, alignment: .leading)
            }
        } else if emphasized {
            Text(value.isEmpty ? "Mangler data" : value).font(.headline)
        } else {
            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                Text(label).font(.caption).foregroundStyle(palette.secondary)
                Text(value.isEmpty ? "Mangler data" : value)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private func history(_ page: AssistantPage) -> some View {
        if !page.history.isEmpty || !page.runs.isEmpty {
            FadedCard {
                MusePanel("Historik og kørsler", icon: "clock") {
                    VStack(alignment: .leading, spacing: FadedSpacing.m) {
                        ForEach(page.history.sorted { $0.version > $1.version }, id: \.version) { snapshot in
                            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                                VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                                    Text("Version \(snapshot.version) · \(snapshot.timestamp.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.subheadline.weight(.semibold))
                                    Text(snapshot.summary).foregroundStyle(palette.secondary)
                                    ForEach(snapshot.kpis.indices, id: \.self) { index in
                                        let metric = snapshot.kpis[index]
                                        Text("\(metric.label) · \(metric.value)").font(.caption)
                                    }
                                }.accessibilityElement(children: .combine)
                                // 09C (Plan 5): gendannelse som ny version,
                                // når snapshotet har det fulde indhold med.
                                // Ældre snapshots har kun resuméet bevaret.
                                if snapshot.content != nil {
                                    Button("Gendan som ny version", systemImage: "arrow.uturn.backward") {
                                        restoreSnapshot(snapshot, page: page)
                                    }
                                    .frame(minHeight: 44)
                                    .disabled(updating || deleting || page.refreshing || page.isDemo)
                                } else {
                                    Text("Kun resumé er bevaret for denne version — den kan ikke gendannes.")
                                        .font(.caption).foregroundStyle(palette.secondary)
                                }
                            }
                        }
                        if !page.history.isEmpty && !page.runs.isEmpty { Divider() }
                        ForEach(Array(page.runs.reversed())) { run in
                            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                                Text(runName(run.state)).font(.subheadline.weight(.semibold))
                                Text(run.startedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                                if let message = run.message { Text(message).foregroundStyle(palette.secondary) }
                            }.accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.top, FadedSpacing.m)
                }
            }
        }
    }

    private func management(_ page: AssistantPage) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                if page.canRefresh {
                    if let instruction = page.schedule?.updatePrompt ?? page.refreshPrompt {
                        MusePanel("Det tjekker FadedAI", icon: "slider.horizontal.3") {
                            Text(instruction).font(.subheadline).foregroundStyle(palette.secondary)
                                .padding(.top, FadedSpacing.s)
                        }
                    }
                    FadedSecondaryButton(page.schedule == nil ? "Planlæg opdateringer" : "Ret opdateringsplan", icon: "calendar") {
                        editingSchedule = page
                    }
                    .disabled(updating || deleting || page.refreshing)
                }
                if deleting {
                    ProgressView("Sletter…")
                } else {
                    FadedSecondaryButton("Slet Page", icon: "trash", role: .destructive) {
                        deleteCandidate = page
                        confirmingDelete = true
                    }
                    .disabled(updating || savingFavorite || page.refreshing)
                }
            }
        }
    }

    private func runName(_ state: AssistantPage.RunState) -> String {
        switch state {
        case .running: "Opdaterer"
        case .completed: "Opdatering gennemført"
        case .failed: "Opdateringen fejlede"
        case .interrupted: "Opdateringen blev afbrudt"
        }
    }

    private func sourceURL(_ row: [String]) -> URL? {
        row.lazy.compactMap { AssistantWatchRequest.url($0) }.first
    }

    private func matches(_ row: [String], table: AssistantPage.Table, favorites: [AssistantPage.Favorite]) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty && !row.contains(where: { $0.localizedStandardContains(term) }) { return false }
        if onlyFavorites && !favorites.contains(where: { $0.url == sourceURL(row) }) { return false }
        guard let maximum = AssistantPage.danishPrice(maxPrice),
              let index = table.columns.firstIndex(where: { $0.localizedStandardContains("pris") }) else { return true }
        return row.indices.contains(index) && (AssistantPage.danishPrice(row[index]).map { $0 <= maximum } ?? false)
    }

    private func resetFilters() {
        query = ""
        onlyFavorites = false
        maxPrice = ""
        ordering.removeAll()
    }

    private func load() async {
        do {
            let current = try await store.get(id: id, owner: owner)
            try Task.checkCancellation()
            if let resultLink {
                guard resultLink.matches(current), PhoneAgentToolAccess.enabled("Pages", owner: owner) else {
                    throw AssistantPageStore.Failure.missing
                }
            }
            // A stored failed attempt already carries the explanation in the header.
            if notice == current.lastRefreshProblem?.message || notice == page?.lastRefreshProblem?.message {
                notice = nil
            }
            if page?.instanceID != current.instanceID { resetFilters() }
            else if page?.version != current.version {
                ordering = ordering.filter { key, sort in
                    guard current.content.tables.indices.contains(key) else { return false }
                    let columns = current.content.tables[key].columns
                    return columns.indices.contains(sort.column) && columns[sort.column] == sort.heading
                }
            }
            page = current
        } catch is CancellationError {
        } catch {
            page = nil
            notice = error.localizedDescription
        }
    }

    private func update() {
        guard !updating, !deleting else { return }
        updating = true
        notice = nil
        Task {
            defer { updating = false }
            do {
                try await refresh(id)
                await load()
            } catch is CancellationError {
                await load()
            } catch {
                notice = error.localizedDescription
                await load()
            }
        }
    }

    /// 09C (Plan 5): gendan via AssistantPageStore.restore — gendannelsen
    /// bliver selv en ny version, og den nuværende version bevares i
    /// historikken, så der ikke er brug for en ekstra bekræftelsesdialog.
    private func restoreSnapshot(_ snapshot: AssistantPage.Snapshot, page: AssistantPage) {
        guard !updating, !deleting, !page.isDemo else { return }
        updating = true
        notice = nil
        Task {
            defer { updating = false }
            do {
                _ = try await store.restore(id: id, owner: owner, version: snapshot.version)
                await load()
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    private func changeFavorite(_ favorite: AssistantPage.Favorite, alreadyFavorite: Bool) {
        guard !savingFavorite, !deleting else { return }
        savingFavorite = true
        Task {
            defer { savingFavorite = false }
            do {
                page = try await store.setFavorite(id: id, owner: owner, favorite: favorite, selected: !alreadyFavorite,
                                                   expectedInstanceID: resultLink?.instanceID ?? page?.instanceID)
            } catch { notice = error.localizedDescription }
        }
    }

    private func deletePage(_ candidate: AssistantPage) {
        guard !deleting, !updating, !savingFavorite else { return }
        deleting = true
        deleteCandidate = nil
        notice = nil
        Task {
            defer { deleting = false }
            do {
                try await store.delete(id: id, owner: owner, expectedVersion: candidate.version,
                                       expectedInstanceID: candidate.instanceID)
                dismiss()
            } catch {
                notice = error.localizedDescription
                await load()
            }
        }
    }
}

private struct AssistantPageChartView: View {
    private struct Point: Identifiable {
        let series: Int
        let position: Int
        let value: Double
        var id: String { "\(series)-\(position)" }
    }

    let data: AssistantPage.Chart
    @Environment(\.fadedPalette) private var palette
    @State private var selectedPosition: Double?
    @State private var selectedAngle: Double?

    private var points: [Point] {
        data.datasets.enumerated().flatMap { series, dataset in
            dataset.values.enumerated().compactMap { position, value in
                guard data.labels.indices.contains(position), let value, value.isFinite else { return nil }
                return Point(series: series, position: position, value: value)
            }
        }
    }

    var body: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedSectionLabel(data.title)
                if points.isEmpty {
                    Text("Ingen målte værdier endnu.").foregroundStyle(palette.secondary)
                } else {
                    switch data.type {
                    case .line, .bar:
                        cartesian
                    case .pie:
                        distribution
                    case .progress:
                        progress
                    }
                    MusePanel("Vis dataværdier", icon: "terminal") {
                        VStack(alignment: .leading, spacing: FadedSpacing.s) {
                            ForEach(points) { point in
                                LabeledContent(pointLabel(point), value: point.value.formatted(.number.precision(.fractionLength(0...2))))
                            }
                        }.padding(.top, FadedSpacing.s)
                    }.font(.subheadline)
                }
            }
        }
    }

    private var cartesian: some View {
        let selected = selectedPosition.map { Int($0.rounded()) }
        return VStack(alignment: .leading, spacing: FadedSpacing.s) {
            Chart {
                ForEach(points) { point in
                    if data.type == .line {
                        LineMark(x: .value("Punkt", Double(point.position)), y: .value("Værdi", point.value),
                                 series: .value("Serie", point.series))
                            .foregroundStyle(chartColor(point.series))
                        PointMark(x: .value("Punkt", Double(point.position)), y: .value("Værdi", point.value))
                            .foregroundStyle(chartColor(point.series))
                    } else {
                        BarMark(x: .value("Punkt", Double(point.position)), y: .value("Værdi", point.value))
                            .foregroundStyle(chartColor(point.series))
                            .position(by: .value("Serie", point.series))
                    }
                }
                if let selected, data.labels.indices.contains(selected) {
                    RuleMark(x: .value("Valgt punkt", Double(selected)))
                        .foregroundStyle(palette.secondary.opacity(0.65))
                }
            }
            .chartXScale(domain: -0.5...(Double(data.labels.count) - 0.5))
            .chartXAxis {
                let step = max(1, (data.labels.count + 3) / 4)
                AxisMarks(values: data.labels.indices.filter { $0.isMultiple(of: step) }.map { Double($0) }) { mark in
                    AxisTick()
                    AxisValueLabel {
                        if let value = mark.as(Double.self), data.labels.indices.contains(Int(value)) {
                            Text(data.labels[Int(value)]).foregroundStyle(palette.secondary)
                        }
                    }
                }
            }
            .chartXSelection(value: $selectedPosition)
            .frame(height: 190)
            if let selected, data.labels.indices.contains(selected) {
                Text(data.labels[selected]).font(.subheadline.weight(.semibold))
                ForEach(points.filter { $0.position == selected }) { point in
                    LabeledContent(data.datasets[point.series].label,
                                   value: point.value.formatted(.number.precision(.fractionLength(0...2))))
                        .font(.caption)
                }
            } else if data.datasets.count > 1 {
                ForEach(data.datasets.indices, id: \.self) { series in
                    Label(data.datasets[series].label, systemImage: "circle.fill")
                        .foregroundStyle(chartColor(series)).font(.caption)
                }
            }
        }
    }

    private var distribution: some View {
        let slices = points.filter { $0.value > 0 }
        var end = 0.0
        let selected = slices.first { point in
            end += point.value
            return selectedAngle.map { $0 < end } ?? false
        }
        return VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if slices.isEmpty {
                Text("Ingen positive værdier at fordele.").foregroundStyle(palette.secondary)
            } else {
                Chart(slices) { point in
                    SectorMark(angle: .value("Værdi", point.value), innerRadius: .ratio(0.61), angularInset: 2)
                        .foregroundStyle(chartColor(point.series + point.position))
                        .opacity(selected == nil || selected?.id == point.id ? 1 : 0.46)
                }
                .chartAngleSelection(value: $selectedAngle)
                .frame(height: 185)
                if let selected {
                    LabeledContent(pointLabel(selected),
                                   value: selected.value.formatted(.number.precision(.fractionLength(0...2))))
                        .font(.subheadline)
                }
            }
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            ForEach(points.filter { (0...100).contains($0.value) }) { point in
                ProgressView(value: point.value, total: 100) {
                    LabeledContent(pointLabel(point),
                                   value: (point.value / 100).formatted(.percent.precision(.fractionLength(0...2))))
                }
                .tint(chartColor(point.series))
            }
            if points.contains(where: { !(0...100).contains($0.value) }) {
                Text("Værdier uden for 0–100 % vises under dataværdier.").font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }

    private func pointLabel(_ point: Point) -> String {
        data.datasets.count > 1 ? data.labels[point.position] + " · " + data.datasets[point.series].label : data.labels[point.position]
    }

    private func chartColor(_ index: Int) -> Color {
        let colors = [palette.cyan, palette.green, palette.purple, palette.warning, palette.coral]
        return colors[index % colors.count]
    }
}

@MainActor private struct AssistantPageScheduleEditor: View {
    let page: AssistantPage
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var enabled: Bool
    @State private var intervalText: String
    @State private var usesClock: Bool
    @State private var weekdaysOnly: Bool
    @State private var timeOfDay: Date
    @State private var prompt: String
    @State private var isSaving = false
    @State private var confirmingRemove = false
    @State private var notice: String?

    init(page: AssistantPage, saved: @escaping () -> Void) {
        self.page = page
        self.saved = saved
        // Adding a manual instruction must never silently start automatic web searches.
        _enabled = State(initialValue: page.schedule?.enabled ?? false)
        _intervalText = State(initialValue: String(page.schedule?.intervalMinutes ?? 1_440))
        _prompt = State(initialValue: page.schedule?.updatePrompt ?? page.refreshPrompt ?? "")
        let clock = page.schedule?.clock
        _usesClock = State(initialValue: clock != nil)
        _weekdaysOnly = State(initialValue: clock?.weekdaysOnly ?? false)
        var calendar = Calendar.current
        calendar.timeZone = clock.flatMap { TimeZone(identifier: $0.timeZoneID) } ?? .current
        _timeOfDay = State(initialValue: calendar.date(bySettingHour: clock?.hour ?? 9,
            minute: clock?.minute ?? 0, second: 0, of: .now) ?? .now)
    }

    private var scheduleTimeZone: TimeZone {
        (page.schedule?.clock).flatMap { TimeZone(identifier: $0.timeZoneID) } ?? .current
    }

    private var draft: AssistantPage.Schedule? {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 4_000 else { return nil }
        let interval = Int(intervalText.trimmingCharacters(in: .whitespacesAndNewlines))
        let minutes = enabled && !usesClock ? interval : (page.schedule?.intervalMinutes ?? 1_440)
        guard let minutes, AssistantPage.Schedule.allowedMinutes.contains(minutes) else { return nil }
        var calendar = Calendar.current
        calendar.timeZone = scheduleTimeZone
        let clock = usesClock ? AssistantPage.Schedule.Clock(
            hour: calendar.component(.hour, from: timeOfDay),
            minute: calendar.component(.minute, from: timeOfDay),
            weekdaysOnly: weekdaysOnly, timeZoneID: scheduleTimeZone.identifier) : nil
        return AssistantPage.Schedule(enabled: enabled, intervalMinutes: minutes, updatePrompt: text,
                                      lastRunAt: clock == page.schedule?.clock ? page.schedule?.lastRunAt : nil,
                                      clock: clock)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Hvad skal FadedAI opdatere?", text: $prompt, axis: .vertical).textFieldStyle(.fadedTask)
                        .lineLimit(3...6)
                    if prompt.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count > 4_000 {
                        Text("Forkort instruktionen for at gemme den.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text(page.title)
                } footer: {
                    Text("iPhone opdaterer siden. Netopslag bruger din valgte søgetjeneste.")
                }
                Section {
                    Toggle("Opdatér automatisk", isOn: $enabled)
                    if enabled {
                        Picker("Gentagelse", selection: $usesClock) {
                            Text("Interval").tag(false)
                            Text("Fast klokkeslæt").tag(true)
                        }
                        if usesClock {
                            DatePicker("Klokkeslæt", selection: $timeOfDay, displayedComponents: .hourAndMinute)
                                .environment(\.timeZone, scheduleTimeZone)
                            Toggle("Kun hverdage", isOn: $weekdaysOnly)
                        } else {
                            Menu {
                                ForEach([60, 360, 1_440, 10_080], id: \.self) { value in
                                    Button(AssistantPage.intervalLabel(value)) { intervalText = String(value) }
                                }
                            } label: { Label("Vælg et interval", systemImage: "clock") }
                            LabeledContent("Antal minutter") {
                                TextField("15–43200", text: $intervalText).textFieldStyle(.fadedTask)
                                    .multilineTextAlignment(.trailing)
                                    .keyboardType(.numberPad)
                                    .accessibilityLabel("Minutter mellem opdateringer")
                            }
                        }
                    }
                } header: {
                    Text("Opdateringsplan")
                } footer: {
                    Text(enabled
                         ? "Vælg et fast klokkeslæt eller et interval fra 15 minutter til 30 dage. FadedAI tjekker, når appen er åben og den lokale model er ledig."
                         : "Du kan opdatere manuelt med den gemte instruktion.")
                }
                if let draft {
                    Section(draft == page.schedule ? "Gældende plan" : "Når du gemmer") {
                        let anchor = draft == page.schedule ? page.updatedAt : Date.now
                        if let next = draft.nextRunAt(since: anchor) {
                            Label(draft.clock?.label ?? AssistantPage.intervalLabel(draft.intervalMinutes), systemImage: "calendar")
                            Text(next <= .now
                                 ? "Tjekket kan starte, så snart FadedAI er ledig."
                                 : "Næste tjek tidligst \(next.formatted(date: .abbreviated, time: .shortened))")
                                .foregroundStyle(.secondary)
                        } else {
                            Label("Kun manuel opdatering", systemImage: "hand.tap")
                        }
                    }
                }
                if page.schedule != nil {
                    Button("Fjern plan og instruktion", role: .destructive) { confirmingRemove = true }.disabled(isSaving)
                }
                if let notice { Text(notice).foregroundStyle(.secondary) }
                if isSaving { ProgressView("Gemmer…") }
            }
            .scrollContentBackground(.hidden)
            .background { FadedBackground(variant: .pages) }
            .navigationTitle("Opdatering")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() }.disabled(isSaving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gem") { if let draft { persist(draft) } }
                        .disabled(isSaving || draft == nil || draft == page.schedule)
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
        .confirmationDialog("Fjern planen og dens instruktion?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Fjern plan og instruktion", role: .destructive) { persist(nil) }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text(page.refreshPrompt == nil
                 ? "Data og historik bevares. Tilføj en ny instruktion før næste opdatering."
                 : "Data og historik bevares. Manuelle opdateringer bruger igen sidens oprindelige instruktion.")
        }
    }

    private func persist(_ schedule: AssistantPage.Schedule?) {
        guard !isSaving else { return }
        isSaving = true
        notice = nil
        Task {
            defer { isSaving = false }
            do {
                _ = try await AssistantPageStore.shared.setSchedule(id: page.id, owner: page.owner,
                                                                    expectedVersion: page.version, schedule: schedule,
                                                                    expectedInstanceID: page.instanceID)
                saved()
            } catch { notice = error.localizedDescription }
        }
    }
}

private extension AssistantPage.PoloOffer {
    static func money(_ oere: Int) -> String {
        (Double(oere) / 100).formatted(.currency(code: "DKK").locale(Locale(identifier: "da_DK")))
    }

    var calculation: String {
        let value = totalOere ?? differenceOere
        let title = value < 0 ? "Til gode" : "Mellempris"
        let note = totalOere == nil ? " før eventuelle gebyrer" : " med angivne gebyrer"
        return title + note + " · " + Self.money(abs(value))
    }
}

@MainActor private struct PoloOfferEditor: View {
    typealias Offer = AssistantPage.PoloOffer
    typealias Car = AssistantPage.CarListing
    struct Selection: Identifiable {
        let page: AssistantPage
        let listing: Car
        let previous: Offer?
        var id: String { listing.source }
        var editable: Bool {
            page.carListings.contains(listing) && (previous?.listing.title ?? listing.title) == listing.title
        }
    }

    let selection: Selection
    @Environment(\.dismiss) private var dismiss
    @State private var reference: String
    @State private var date: Date
    @State private var amount: String
    @State private var fee: String
    @State private var confirmed = false
    @State private var saving = false
    @State private var removing = false
    @State private var notice: String?

    init(selection: Selection) {
        self.selection = selection
        let previous = selection.previous
        _reference = State(initialValue: previous?.reference ?? "")
        _date = State(initialValue: previous?.offeredAt ?? .now)
        func input(_ oere: Int) -> String { "\(oere / 100)," + String(format: "%02d", oere % 100) }
        _amount = State(initialValue: previous.map { input($0.amountOere) } ?? "")
        _fee = State(initialValue: previous?.extraFeeOere.map(input) ?? "")
    }

    private var proposed: Offer? {
        guard selection.editable, let price = Car.amount(amount),
              fee.isEmpty || Car.amount(fee) != nil else { return nil }
        let candidate = Offer(listing: selection.listing, reference: reference.trimmingCharacters(in: .whitespacesAndNewlines),
                              offeredAt: date, amountOere: price, extraFeeOere: Car.amount(fee))
        return candidate.valid && date <= .now ? candidate : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                listingSection
                previousOfferSection
                if selection.editable {
                    offerInputSection
                    calculationSection
                }
                if selection.previous != nil {
                    Button("Slet dette tilbud", role: .destructive) { removing = true }
                }
                if let notice { Text(notice).accessibilityAddTraits(.updatesFrequently) }
            }
            .scrollContentBackground(.hidden)
            .background { FadedBackground(variant: .pages) }
            .navigationTitle("Min Polo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .onChange(of: proposed) { _, _ in confirmed = false }
            .confirmationDialog("Slet kun dit gemte indbytningstilbud?", isPresented: $removing, titleVisibility: .visible) {
                Button("Slet tilbud", role: .destructive) { save(nil) }
                Button("Annuller", role: .cancel) {}
            }
        }
    }

    private var listingSection: some View {
        Section("Annonce") {
            Text(selection.listing.title).font(.headline)
            LabeledContent("Kontantpris", value: Offer.money(selection.listing.priceOere))
            if let url = AssistantWatchRequest.url(selection.listing.source) {
                Link(destination: url) { Text(url.absoluteString).font(.footnote) }
            }
            Text("Gem kun tilbud på din egen Polo.")
                .font(.footnote)
        }
    }

    @ViewBuilder
    private var previousOfferSection: some View {
        if let old = selection.previous, !selection.editable || old.requiresReconfirmation {
            Section("Tidligere tilbud · bruges ikke") {
                Text(old.listing.title + " · " + Offer.money(old.listing.priceOere))
                Text(verbatim: old.reference)
                Text(old.offeredAt.formatted(date: .abbreviated, time: .omitted))
                LabeledContent("Polo", value: Offer.money(old.amountOere))
                LabeledContent("Ekstra gebyrer", value: old.extraFeeOere.map(Offer.money) ?? "Ukendt")
            }
        }
    }

    private var offerInputSection: some View {
        Section("Dit tilbud i DKK") {
            TextField("Kilde, fx forhandler og tilbudsnummer", text: $reference).textFieldStyle(.fadedTask)
            DatePicker("Tilbudsdato", selection: $date, in: ...Date.now, displayedComponents: .date)
            TextField("Pris for din Polo", text: $amount).textFieldStyle(.fadedTask).keyboardType(.decimalPad)
            TextField("Ekstra gebyrer, hvis kendt", text: $fee).textFieldStyle(.fadedTask).keyboardType(.decimalPad)
            Text("Kun ekstra gebyrer. Skriv 0 for ingen, eller lad stå tomt ved tvivl.")
                .font(.footnote)
        }
    }

    private var calculationSection: some View {
        Section("Din beregning") {
            if let offer = proposed {
                Text(calculationInputs(offer))
                Text(offer.calculation).font(.headline).monospacedDigit()
            } else {
                Text("Angiv kilde og en positiv indbytningspris. Brug fx 24.500,00.").font(.footnote)
            }
            Toggle("Jeg bekræfter tilbuddet til denne bil og pris", isOn: $confirmed)
            Button("Gem tilbud på iPhone") {
                if let proposed, confirmed { save(proposed) }
            }.disabled(!confirmed || proposed == nil)
            Text("Kun gemt i denne Page. Ingen kontakt til forhandleren.").font(.footnote)
        }
    }

    private func calculationInputs(_ offer: Offer) -> String {
        let price = Offer.money(offer.listing.priceOere)
        let tradeIn = Offer.money(offer.amountOere)
        let extraFee = offer.extraFeeOere.map { " + " + Offer.money($0) } ?? ""
        return "\(price) − \(tradeIn)" + extraFee
    }

    private func save(_ offer: Offer?) {
        guard !saving else { return }
        saving = true
        let page = selection.page
        Task {
            defer { saving = false }
            do {
                try await AssistantPageStore.shared.setPoloOffer(owner: page.owner, expectedVersion: page.version,
                    expectedInstanceID: page.instanceID, previous: selection.previous, offer: offer)
                dismiss()
            } catch { notice = error.localizedDescription }
        }
    }
}

private extension AssistantPage {
    var isMineBilfund: Bool { id == Self.mineBilfundID || id == Self.mineBilfundDemoID }
    var refreshing: Bool { runs.contains { $0.state == .running } }

    var planSymbol: String {
        if refreshing { return "arrow.clockwise" }
        if !canRefresh { return "pencil" }
        return nextRunAt == nil ? "hand.tap" : "clock"
    }

    var planSummary: String {
        if refreshing { return "Opdaterer…" }
        if !canRefresh { return "Mangler instruktion" }
        guard let schedule, let nextRunAt else { return "Kun manuel opdatering" }
        let date = nextRunAt.formatted(date: .abbreviated, time: .shortened)
        return nextRunAt <= .now
            ? "Afventer tjek · planlagt til \(date)"
            : (schedule.clock?.label ?? Self.intervalLabel(schedule.intervalMinutes)) + " · tidligst " + date
    }

    static func intervalLabel(_ minutes: Int) -> String {
        if minutes == 10_080 { return "Ugentligt" }
        if minutes == 1_440 { return "Dagligt" }
        if minutes.isMultiple(of: 1_440) { return "Hver \(minutes / 1_440). dag" }
        if minutes == 60 { return "Hver time" }
        if minutes.isMultiple(of: 60) { return "Hver \(minutes / 60). time" }
        return "Hvert \(minutes). minut"
    }
}
