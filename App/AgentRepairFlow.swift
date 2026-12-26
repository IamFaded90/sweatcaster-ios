import SwiftUI
import UniformTypeIdentifiers

@MainActor struct AgentRepairFlow: View {
    let api: LiveAPI?
    var initialReport = ""
    var onResult: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @State private var catalog: AgentRepairData.Catalog?
    @State private var job: AgentRepairData.Job?
    @State private var project = ""
    @State private var selected = Set<String>()
    @State private var sourceSearch = ""
    @State private var profile = "auto"
    @State private var report = ""
    @State private var busy = false
    @State private var importing = false
    @State private var notice: String?
    @State private var operation: Task<Void, Never>?
    @State private var bundleURL: URL?
    @State private var delivered = Set<String>()
    @State private var confirmApproval = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: FadedSpacing.edge) {
                        repairHeader
                        if let notice { FadedToast(notice) }
                        if let job { details(job).id(job.id) }
                        if let catalog { intake(catalog) }
                        if api != nil && busy && job?.active != true {
                            ProgressView("Kontakter PC’en…").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        recentJobs
                    }
                    .padding(FadedSpacing.edge)
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: job?.id) { _, next in
                    removeBundle()
                    if let next { reader.scrollTo(next, anchor: .top) }
                }
            }
            .background { FadedBackground(variant: .terminal) }
            .navigationTitle("Ret en fejl")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if api != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Opdatér", systemImage: "arrow.clockwise", action: reload)
                            .labelStyle(.iconOnly)
                            .disabled(busy)
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } }
            }
        }
        .task {
            if report.isEmpty { report = initialReport }
            reload()
        }
        .onDisappear { operation?.cancel(); removeBundle() }
        .onChange(of: project) { _, value in
            sourceSearch = ""
            selected = Set(catalog?.projects.first(where: { $0.id == value })?.files.prefix(5).map(\.id) ?? [])
            if report.isEmpty, value == "fadedai/repair-demo" { report = "20 procent rabat på 100 kroner skal give 80 kroner. Nu giver funktionen et forkert beløb." }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .json, .data]) { result in importLog(result) }
        .confirmationDialog("Godkend ændringen?", isPresented: $confirmApproval, titleVisibility: .visible) {
            Button(job?.state == "reviewOnMac" ? "Godkend forslag til Mac-test" : "Godkend på separat lokal gren") { approve() }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text(job?.state == "reviewOnMac"
                 ? "Forslaget gemmes på en separat lokal gren til kontrol på Mac."
                 : "Ændringen får sin egen lokale gren med de kontroller, der er kørt.")
        }
    }

    private var repairHeader: some View {
        FadedCard(size: .hero, accent: palette.cyan) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedBadge(api == nil ? "PC kræves til projektet" : "PC forbundet", tone: api == nil ? .info : .success)
                Text("Fra fejl til rettelse").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                FadedDetailText(api == nil
                    ? "Forbind din PC for at undersøge et projekt og gemme reparationsresultatet."
                    : "Beskriv fejlen eller tilføj en log. Se grundlaget for rettelsen og de kontroller, der er kørt.")
            }
        }
    }

    @ViewBuilder private var recentJobs: some View {
        let previous = catalog?.jobs.filter { $0.id != job?.id } ?? []
        if !previous.isEmpty {
            FadedSectionLabel("Tidligere reparationer")
            ForEach(previous) { item in
                Button { open(item) } label: {
                    FadedCard(size: .compact) {
                        HStack(spacing: FadedSpacing.m) {
                            Image(systemName: "tray.full").foregroundStyle(palette.secondary).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.repository).font(.subheadline.weight(.semibold))
                                FadedDetailText(item.stateTitle)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.secondary).accessibilityHidden(true)
                        }.frame(minHeight: 44)
                    }
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
        }
    }

    private func intake(_ catalog: AgentRepairData.Catalog) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedSectionLabel("Ny reparationsopgave")
                Picker("Projekt", selection: $project) {
                    ForEach(catalog.projects) { value in Text(value.title).tag(value.id) }
                }
                .frame(minHeight: 44)
                .disabled(busy)
                reportField
                if let current = catalog.projects.first(where: { $0.id == project }) { sourceOptions(current) }
                checkOptions(catalog)
                FadedPrimaryButton("Undersøg fejlen", icon: "hammer") { start() }.disabled(intakeBlocker != nil)
                if let intakeBlocker { FadedDetailText(intakeBlocker) }
            }
        }
    }

    private var intakeBlocker: String? {
        if busy { return "Vent på PC’en." }
        if project.isEmpty { return "Vælg et projekt." }
        if report.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Beskriv fejlen, eller importér en log." }
        if report.count > 48_000 { return "Forkort rapporten til 48.000 tegn." }
        return nil
    }

    private var reportField: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            FadedSectionHeader("Beskriv fejlen", detail: "Hvad sker der, og hvad forventede du?")
            TextEditor(text: $report)
                .scrollContentBackground(.hidden)
                .padding(FadedSpacing.s)
                .frame(minHeight: 140, maxHeight: 230)
                .fadedGlassSurface(radius: FadedRadius.medium)
                .accessibilityLabel("Fejlbeskrivelse")
                .disabled(busy)
            FadedSecondaryButton("Importér log", icon: "doc.badge.plus") { importing = true }.disabled(busy)
            FadedDetailText("Vælg en .ips-, .log-, .txt- eller .json-fil. PC’en fjerner mulige adgangsnøgler, før den gemmer rapporten.")
        }
    }

    private func sourceOptions(_ current: AgentRepairData.Project) -> some View {
        MusePanel("Kildefiler og tests · \(selected.count) valgt", icon: "doc") {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                TextField("Find en fil", text: $sourceSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.fadedTask)
                FadedDetailText("Vælg op til fem filer.")
                ForEach(current.files.filter { sourceSearch.isEmpty || $0.id.localizedCaseInsensitiveContains(sourceSearch) }) { source in
                    Toggle(isOn: Binding(get: { selected.contains(source.id) }, set: { yes in
                        if yes { selected.insert(source.id) } else { selected.remove(source.id) }
                    })) {
                        Label(source.id, systemImage: source.test ? "checkmark.square" : "doc.text")
                    }
                    .font(FadedTypography.code)
                    .frame(minHeight: 44)
                    .disabled(busy || selected.count >= 5 && !selected.contains(source.id))
                }
            }.padding(.top, FadedSpacing.s)
        }.frame(minHeight: 44)
    }

    private func checkOptions(_ catalog: AgentRepairData.Catalog) -> some View {
        MusePanel("Kontrol og testmiljø", icon: "terminal") {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                Picker("Kontrol", selection: $profile) {
                    Text("Automatisk").tag("auto")
                    Text("Python-test").tag("python")
                    Text("iPhone / Mac").tag("ios")
                }.frame(minHeight: 44).disabled(busy)
                FadedDetailText(catalog.runner.detail)
                FadedDetailText(catalog.detail)
            }.padding(.top, FadedSpacing.s)
        }.frame(minHeight: 44)
    }

    private func details(_ job: AgentRepairData.Job) -> some View {
        FadedCard(accent: statusTone(job).color(in: palette)) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedBadge(job.stateTitle, tone: statusTone(job))
                    .accessibilityAddTraits(.updatesFrequently)
                Text(job.repository).font(.headline).accessibilityAddTraits(.isHeader)
                Text(job.summary).font(.subheadline).textSelection(.enabled)
                if job.active {
                    ProgressView("Arbejder i en separat kopi").font(.footnote)
                    FadedDetailText("Opgaven fortsætter på PC’en, hvis du lukker siden.")
                }
                verification(job)
                evidence(job)
                if let diff = job.diff, !diff.isEmpty { diffDetails(diff) }
                jobActions(job)
            }
        }
    }

    private func statusTone(_ job: AgentRepairData.Job) -> FadedStatusTone {
        switch job.state {
        case "review", "approved": .success
        case "needsMac", "reviewOnMac", "approvedForMac", "needsEvidence", "needsInput", "interrupted": .warning
        case "failed": .error
        default: .info
        }
    }

    @ViewBuilder private func verification(_ job: AgentRepairData.Job) -> some View {
        if job.before != nil || job.after != nil {
            Divider()
            FadedSectionLabel("Kontroller kørt på PC’en")
            if let before = job.before { check("Før rettelsen", before) }
            if let after = job.after { check("Efter rettelsen", after) }
        }
        if let handoff = job.handoff { macHandoff(handoff) }
    }

    private func evidence(_ job: AgentRepairData.Job) -> some View {
        MusePanel("Beviser og arbejdstrin", icon: "archivebox") {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel(job.evidence.title)
                if let build = job.evidence.build {
                    Label("iPhone-build \(build)", systemImage: "iphone").font(.subheadline)
                }
                ForEach(Array(job.evidence.lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line).font(FadedTypography.code).textSelection(.enabled)
                }
                ForEach(Array(job.steps.enumerated()), id: \.offset) { _, step in FadedDetailText(step) }
                LabeledContent("Grundrevision") {
                    Text(verbatim: job.baseRevision).font(FadedTypography.code).textSelection(.enabled)
                }
            }.padding(.top, FadedSpacing.s)
        }.frame(minHeight: 44)
    }

    private func diffDetails(_ diff: String) -> some View {
        MusePanel("Se ændringer i koden", icon: "chevron.left.forwardslash.chevron.right") {
            FadedNumberedDiff(diff: diff)
                .padding(.top, FadedSpacing.s)
        }.frame(minHeight: 44)
    }

    private func macHandoff(_ handoff: AgentRepairData.Handoff) -> some View {
        DisclosureGroup(handoff.state == "waitingForMac" ? "Afventer bygning og test på Mac" : "Rapport modtaget fra Mac") {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedDetailText(handoff.detail)
                ForEach(Array(handoff.steps.enumerated()), id: \.offset) { _, step in FadedDetailText(step) }
                FadedSecondaryButton("Hent opgaven til Mac", icon: "square.and.arrow.down") { download() }.disabled(busy)
                if let bundleURL {
                    ShareLink("Del reparationspakken", item: bundleURL).frame(minHeight: 44)
                }
            }.padding(.top, FadedSpacing.s)
        }.frame(minHeight: 44)
    }

    @ViewBuilder private func jobActions(_ job: AgentRepairData.Job) -> some View {
        if job.state == "review" || job.state == "reviewOnMac" {
            FadedPrimaryButton(job.state == "reviewOnMac" ? "Godkend forslag til Mac-test" : "Godkend den testede ændring",
                               icon: "checkmark.seal") { confirmApproval = true }
                .disabled(busy)
        }
        if job.state == "interrupted" {
            FadedPrimaryButton("Genoptag samme kontrol", icon: "play.circle") { resume(job) }.disabled(busy)
        }
        if !job.active {
            FadedSecondaryButton("Slet rapport og arbejdskopier", icon: "trash", role: .destructive) { remove(job) }
                .disabled(busy)
        }
    }

    private func check(_ title: String, _ run: AgentRepairData.TestRun) -> some View {
        DisclosureGroup(title + " · " + (run.passed ? "Bestod" : "Fejlede")) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedDetailText("\(run.testsRun) tests · \(run.failures) fejlede · \(run.errors) fejl · \(run.skipped) sprunget over")
                Text(verbatim: run.command).font(FadedTypography.code).textSelection(.enabled)
                LabeledContent("Testhash") {
                    Text(verbatim: run.testDigest).font(FadedTypography.code).textSelection(.enabled)
                }
                ScrollView(.horizontal) {
                    Text(verbatim: run.log).font(FadedTypography.code).textSelection(.enabled)
                }
            }.padding(.top, FadedSpacing.s)
        }.frame(minHeight: 44)
    }

    private func reload() {
        guard !busy, let api else { return }
        perform {
            let result: AgentRepairData.Catalog = try await api.moduleJSON("agent-repair", timeout: 35)
            try Task.checkCancellation()
            catalog = result
            if project.isEmpty { project = result.projects.first?.id ?? "" }
            if let current = job { job = result.jobs.first(where: { $0.id == current.id }) }
            else { job = result.jobs.first }
            if let job { try await watch(job.id) }
        }
    }

    private func start() {
        guard let api else { return }
        perform {
            struct Body: Encodable { let id: String; let report: String; let repository: String; let files: [String]; let profile: String }
            let body = Body(id: UUID().uuidString.lowercased(), report: report, repository: project, files: selected.sorted(), profile: profile)
            job = try await api.moduleJSON("agent-repair/jobs", upload: JSONEncoder().encode(body), timeout: 30)
            try Task.checkCancellation()
            if let job { try await watch(job.id) }
        }
    }

    private func open(_ previous: AgentRepairData.Job) {
        job = previous
        perform { try await watch(previous.id) }
    }

    private func watch(_ id: String) async throws {
        guard let api else { return }
        repeat {
            let fresh: AgentRepairData.Job = try await api.moduleJSON("agent-repair/jobs/" + id, timeout: 20)
            try Task.checkCancellation()
            job = fresh
            if !fresh.active {
                let delivery = id + ":" + fresh.state
                if delivered.insert(delivery).inserted { onResult(fresh.stateTitle + ": " + fresh.summary) }
                return
            }
            try await Task.sleep(for: .seconds(3))
        } while !Task.isCancelled
    }

    private func approve() {
        guard let api, let job else { return }
        perform {
            let fresh: AgentRepairData.Job = try await api.moduleJSON("agent-repair/jobs/" + job.id + "/approve", upload: Data("{}".utf8), timeout: 35)
            try Task.checkCancellation()
            self.job = fresh
            onResult(fresh.stateTitle + ": " + fresh.summary)
        }
    }

    private func resume(_ previous: AgentRepairData.Job) {
        guard let api else { return }
        perform {
            job = try await api.moduleJSON("agent-repair/jobs/" + previous.id + "/resume", upload: Data("{}".utf8), timeout: 30)
            try Task.checkCancellation()
            try await watch(previous.id)
        }
    }

    private func download() {
        guard let api, let job else { return }
        perform {
            let bundle: AgentRepairData.Bundle = try await api.moduleJSON("agent-repair/jobs/" + job.id + "/bundle", timeout: 25, maximumBytes: 1_000_000)
            try Task.checkCancellation()
            guard bundle.data.count <= 700000 else { throw APIError.malformed }
            removeBundle()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("FadedAI-reparation-" + UUID().uuidString + ".zip")
            try bundle.data.write(to: url, options: [.atomic, .completeFileProtection])
            bundleURL = url
        }
    }

    private func remove(_ previous: AgentRepairData.Job) {
        guard let api else { return }
        perform {
            struct Deleted: Decodable { let deleted: Bool }
            let receipt: Deleted = try await api.moduleJSON("agent-repair/jobs/" + previous.id + "/remove", upload: Data("{}".utf8), timeout: 25)
            guard receipt.deleted else { throw APIError.malformed }
            try Task.checkCancellation()
            job = nil
            removeBundle()
            catalog = try await api.moduleJSON("agent-repair", timeout: 35)
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        notice = nil
        operation = Task {
            defer { busy = false }
            do { try await action() }
            catch is CancellationError { return }
            catch { notice = AgentPCFeedback.message(error, fallback: "Kunne ikke hente reparationsopgaven. Opdatér for at se PC’ens faktiske status.") }
        }
    }

    private func importLog(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            guard ["ips", "log", "txt", "json"].contains(url.pathExtension.lowercased()) else { throw APIError.input }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 1_000_000 else { throw APIError.input }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let data = try file.read(upToCount: 1_000_001) ?? Data()
            guard data.count <= 1_000_000, let text = String(data: data, encoding: .utf8) else { throw APIError.input }
            report = String(text.prefix(48000))
            profile = "ios"
            notice = text.count > 48000 ? "De første 48.000 tegn er taget med. Gem gerne den fulde original til Mac-testen." : "Loggen er klar. Vælg projektet, så rapporten bindes til den rigtige revision."
        } catch { notice = "Vælg en læsbar .ips-, .log- eller .txt-fil under 1 MB." }
    }

    private func removeBundle() {
        if let bundleURL { try? FileManager.default.removeItem(at: bundleURL) }
        bundleURL = nil
    }
}
