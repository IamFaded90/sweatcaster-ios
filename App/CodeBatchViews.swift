// Batch jobs, multi-file proposals and explicit approval on the paired PC.

import Foundation
import LocalAuthentication
import SwiftUI

struct BatchReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let api: LiveAPI

    var body: some View {
        NavigationStack {
            BatchReviewView(api: api)
                .toolbar { Button("Luk") { dismiss() } }
        }
    }
}

struct BatchReviewView: View {
    @Environment(\.pcBotTools) private var pcBotTools
    @Environment(\.fadedPalette) private var palette

    private struct ProposalRoute: Hashable {
        let id: String
        let goal: String?
        let repo: String
    }

    private enum Work: Equatable {
        case enqueueing, cloning, removing

        var title: String {
            switch self {
            case .enqueueing: "Sender opgaven til PC’en…"
            case .cloning: "Henter projektet fra GitHub…"
            case .removing: "Fjerner den lokale projektkopi…"
            }
        }
    }

    let api: LiveAPI
    @State private var jobs: [CodeBatchList.Job] = []
    @State private var repo = ""
    @State private var goal = ""
    @State private var highPriority = false
    @State private var paths = ""
    @State private var failure: String?
    @State private var notice: String?
    @State private var work: Work?
    @State private var loadingJobs = false
    @State private var jobsFailure: String?
    @State private var projectToClone: String?
    @State private var projectToRemove: String?
    @State private var showRepositorySearch = false
    @State private var showProjectTools = false
    private enum ProjectTab: Hashable { case code, builds, changes }
    @State private var tab: ProjectTab = .code
    @State private var logRepo: String?
    private var logProject: String {
        (logRepo ?? repo).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    @State private var showQueue = true
    @Environment(\.dynamicTypeSize) private var projectTypeSize

    private var projectName: String { repo.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var taskGoal: String { goal.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var busy: Bool { work != nil }

    private var batchFiles: [String] {
        paths.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private var batchBlocker: String? {
        if projectName.isEmpty { return "Skriv projektets navn på GitHub." }
        if taskGoal.isEmpty { return "Beskriv, hvad du vil have ændret." }
        if taskGoal.count > 1_000 { return "Forkort opgaven til højst 1.000 tegn." }
        if batchFiles.isEmpty { return "Vælg mindst én fil til forslaget." }
        if batchFiles.count > 5 { return "Vælg højst fem filstier." }
        if Set(batchFiles).count != batchFiles.count { return "Brug hver filsti én gang." }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.edge) {
                projectTabs.disabled(busy)
                feedback
                switch tab {
                case .code:
                    projectForm.disabled(busy)
                    scopeForm.disabled(busy)
                    submitForm.disabled(busy)
                case .builds:
                    FadedCard {
                        VStack(alignment: .leading, spacing: FadedSpacing.s) {
                            Label("Seneste fejl på GitHub", systemImage: "hammer")
                                .font(FadedTypography.action)
                            TextField("ejer/projekt", text: Binding(get: { logRepo ?? repo }, set: { logRepo = $0 }))
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .textFieldStyle(.fadedTask).accessibilityLabel("Projekt til byggelog")
                            if logProject != projectName && !projectName.isEmpty {
                                Button("Brug kodeprojektet") { logRepo = nil }.frame(minHeight: 44)
                            }
                            GitHubFailurePanel(api: api, repo: logProject).id(logProject)
                        }
                    }
                case .changes:
                    queuePanel
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background { FadedBackground(variant: .terminal) }
        .foregroundStyle(palette.text)
        .navigationTitle("Code Bot")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationDestination(for: ProposalRoute.self) { proposal in
            BatchProposalView(api: api, id: proposal.id, goal: proposal.goal, repo: proposal.repo)
        }
        .sheet(isPresented: $showRepositorySearch) {
            CodeRepositorySearchView(api: api, repository: projectName, onSelect: addPath)
        }
        .confirmationDialog("Hent projekt fra GitHub?", isPresented: Binding(
            get: { projectToClone != nil }, set: { if !$0 { projectToClone = nil } }
        ), titleVisibility: .visible, presenting: projectToClone) { project in
            Button("Hent projektet") { Task { await clone(project) } }
            Button("Annuller", role: .cancel) { }
        } message: { project in
            Text("PC’en henter \(project) til Agent Workspace.")
        }
        .confirmationDialog("Slet lokal Git-kopi?", isPresented: Binding(
            get: { projectToRemove != nil }, set: { if !$0 { projectToRemove = nil } }
        ), titleVisibility: .visible, presenting: projectToRemove) { project in
            Button("Slet den lokale kopi", role: .destructive) { Task { await removeCopy(project) } }
        } message: { project in
            Text("PC’en frigør plads ved at slette FadedAI’s lokale kopi af \(project).")
        }
        .task { await reload() }
        .refreshable { await reload() }
    }

    @ViewBuilder private var projectTabs: some View {
        HStack {
            Image(systemName: "folder.fill").foregroundStyle(palette.cyan)
            let name = tab == .builds ? logProject : projectName
            Text(tab == .changes ? "Alle projekter" : (name.isEmpty ? "GitHub-projekt" : name))
                .font(FadedTypography.action).lineLimit(2).privacySensitive()
            Spacer()
            if loadingJobs { ProgressView() }
        }.padding(14).fadedGlassSurface(radius: 16)
        if projectTypeSize.isAccessibilitySize { projectPicker.pickerStyle(.menu) }
        else { projectPicker.pickerStyle(.segmented) }
    }

    private var projectPicker: some View {
        Picker("Projektvisning", selection: $tab) {
            Text("Kode").tag(ProjectTab.code)
            Text("Byggelog").tag(ProjectTab.builds)
            Text("Ændringer").tag(ProjectTab.changes)
        }
    }

    @ViewBuilder private var feedback: some View {
        if let work {
            FadedCard(size: .compact) {
                ProgressView(work.title).accessibilityAddTraits(.updatesFrequently)
                    .frame(minHeight: 40, alignment: .leading)
            }
        } else if let failure {
            FadedCard(size: .compact) { FadedDetailText(failure) }
        } else if let notice {
            FadedCard(size: .compact) { FadedDetailText(notice) }
        }
    }

    private var projectForm: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                if tab == .code { FadedSectionLabel("1 · Vælg projekt") }
                TextField("ejer/projekt", text: $repo)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textFieldStyle(.fadedTask)
                    .accessibilityLabel("GitHub-projekt")
                if tab == .code {
                MusePanel("Projekt på PC’en", icon: "terminal", isExpanded: $showProjectTools) {
                    VStack(alignment: .leading, spacing: FadedSpacing.s) {
                        FadedSecondaryButton("Hent projekt til PC’en", icon: "arrow.down.circle") { projectToClone = projectName }
                        Button("Slet lokal projektkopi", systemImage: "trash", role: .destructive) {
                            projectToRemove = projectName
                        }.frame(minHeight: 44)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, FadedSpacing.s)
                    .disabled(projectName.isEmpty)
                }
                .frame(minHeight: 44)
                }
            }
        }
    }

    private var scopeForm: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedSectionLabel("2 · Beskriv opgaven")
                TextField("Hvad skal ændres, og hvordan skal det virke?", text: $goal, axis: .vertical)
                    .lineLimit(3...7)
                    .textFieldStyle(.fadedTask)
                    .accessibilityLabel("Beskriv kodeopgaven")
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    FadedSectionHeader("3 · Filer · \(batchFiles.count)/5", detail: "Søg, eller skriv én filsti pr. linje.")
                    MusicPictureButton(title: "Søg i projektet", art: .office, symbol: "magnifyingglass", height: 98) {
                        showRepositorySearch = true
                    }.disabled(projectName.isEmpty || batchFiles.count >= 5)
                    TextField("Fx App/Settings.swift", text: $paths, axis: .vertical)
                        .lineLimit(2...6)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textFieldStyle(.fadedTask)
                        .accessibilityLabel("Filstier")
                }
                if !taskGoal.isEmpty {
                    Text("\(taskGoal.count) / 1.000 tegn")
                        .font(.caption.monospacedDigit()).foregroundStyle(taskGoal.count > 1_000 ? palette.coral : palette.secondary)
                }
            }
        }
    }

    private var submitForm: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                Toggle("Høj prioritet", isOn: $highPriority)
                FadedPrimaryButton(work == .enqueueing ? "Sender til PC’en…" : "Bed om et forslag", icon: "terminal") {
                    Task { await enqueue() }
                }
                    .disabled(batchBlocker != nil)
                FadedDetailText(batchBlocker ?? "Gennemgå ændringer og testresultater, før du godkender.")
            }
        }
    }

    private var queuePanel: some View {
        let openJobs = jobs.filter { ["queued", "running", "review"].contains($0.status) }
        let summary = if loadingJobs { "Henter kodejob…" }
            else if jobsFailure != nil { "Status utilgængelig" }
            else if openJobs.count == 1 { "1 åben opgave" }
            else { "\(openJobs.count) åbne opgaver" }
        return FadedCard(size: .compact) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                DisclosureGroup(isExpanded: $showQueue) {
                    VStack(alignment: .leading, spacing: FadedSpacing.s) {
                        Button("Opdatér kodekø", systemImage: "arrow.clockwise") { Task { await reload() } }
                            .frame(minHeight: 44).disabled(loadingJobs)
                        if let jobsFailure { FadedDetailText(jobsFailure) }
                        else if jobs.isEmpty && !loadingJobs { FadedDetailText("Dine forslag vises her.") }
                        ForEach(jobs) { job in
                            jobLink(job)
                        }
                    }.padding(.top, FadedSpacing.s)
                } label: {
                    FadedSectionHeader("Kodekø", detail: summary)
                        .frame(minHeight: 44)
                }
                if !showQueue, let next = openJobs.first(where: { $0.status == "review" }) ?? openJobs.first {
                    jobLink(next)
                }
                if !showQueue, let jobsFailure {
                    RetryNotice(message: jobsFailure) { Task { await reload() } }.disabled(loadingJobs)
                }
            }
        }
    }

    private func jobLink(_ job: CodeBatchList.Job) -> some View {
        NavigationLink(value: ProposalRoute(id: job.id, goal: job.goal, repo: job.repo)) {
            HStack(spacing: FadedSpacing.m) {
                Group {
                    switch job.status {
                    case "running": ProgressView().tint(palette.cyan)
                    case "queued": Image(systemName: "clock")
                    case "review": Image(systemName: "doc.text.magnifyingglass")
                    case "failed": Image(systemName: "exclamationmark.triangle")
                    default: Image(systemName: "chevron.left.forwardslash.chevron.right")
                    }
                }.foregroundStyle(palette.cyan).frame(width: 32, height: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.goal).font(FadedTypography.action).lineLimit(2)
                    FadedDetailText(job.repo)
                    if let created = job.created {
                        Text(Date(timeIntervalSince1970: created), format: .dateTime.day().month().hour().minute()).font(.caption)
                    }
                    // Card 006: each job's own result is visible in the list
                    // itself, with the same tone as the report screen.
                    FadedBadge(batchStatus(job.status), tone: batchTone(job.status))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func addPath(_ path: String) {
        guard batchFiles.count < 5, !batchFiles.contains(path) else { return }
        paths = (batchFiles + [path]).joined(separator: "\n")
    }

    private func reload() async {
        guard !loadingJobs else { return }
        loadingJobs = true
        defer { loadingJobs = false }
        do {
            let received = try await api.codeBatches().jobs
            try Task.checkCancellation()
            jobs = received
            jobsFailure = nil
        } catch is CancellationError { return }
        catch { AppDiagnostics.record(error); jobsFailure = pcBusyMessage(error) ?? "Kodekøen kunne ikke hentes. Kontrollér forbindelsen til PC’en." }
    }

    private func enqueue() async {
        guard !busy, batchBlocker == nil else { return }
        work = .enqueueing
        failure = nil
        notice = nil
        defer { work = nil }
        do {
            try pcBotTools?.require("create_code_proposal", on: api.queueTargetID)
            try await api.enqueueCodeBatch(repo: projectName, goal: taskGoal, files: batchFiles, highPriority: highPriority)
            goal = ""
            highPriority = false
            showQueue = true
            tab = .changes
            notice = "PC’en har taget imod opgaven. Du finder forslaget i kodekøen."
            await reload()
        } catch { AppDiagnostics.record(error); failure = pcBusyMessage(error) ?? "Opgaven kunne ikke sættes i kø. Tjek repo og filstier." }
    }

    private func clone(_ project: String) async {
        guard !busy, !project.isEmpty else { return }
        work = .cloning
        failure = nil
        notice = nil
        defer { work = nil }
        do {
            try await api.cloneCodeRepository(project)
            notice = "Projektkopien er klar til søgning på PC’en."
        } catch { AppDiagnostics.record(error); failure = pcBusyMessage(error) ?? "Repoet kunne ikke klones. Tjek navnet og PC’ens adgang til GitHub." }
    }

    private func removeCopy(_ project: String) async {
        guard !busy else { return }
        work = .removing
        failure = nil
        notice = nil
        defer { work = nil }
        do {
            let removed = try await api.removeLocalCodeRepository(project)
            if projectName.caseInsensitiveCompare(project) == .orderedSame { paths = "" }
            notice = removed ? "Den lokale projektkopi er slettet." : "Der ligger ingen lokal kopi af projektet."
        } catch {
            AppDiagnostics.record(error)
            failure = pcBusyMessage(error) ?? "Kopien kunne ikke slettes. Tjek PC’en og projektets kodejob, grene og rutiner."
        }
    }
}

struct GitHubBuildReport: Decodable {
    let text: String
    let url: URL

    static let fadedAIProject = "IamFaded90/sweatcaster-ios"

    static func requestedProject(in message: String) -> String? {
        let query = message.lowercased()
        guard !query.contains("/actions/runs/"), query.count <= 500,
              query.range(of: #"\b(build(?:et|en|s)?|bygningen|bygget|byggelog(?:gen)?|github actions)\b"#, options: .regularExpression) != nil,
              query.range(of: #"\b(fejl\w*|failed|fail|failure|failing|error)\b"#, options: .regularExpression) != nil,
              query.range(of: #"\b(hvorfor|why|tjek|check|undersøg|vis|show|læs|read|buildet|bygningen|byggeloggen)\b"#, options: .regularExpression) != nil
        else { return nil }
        if let link = message.range(of: #"(?i)https://github\.com/[a-z0-9-]+/[a-z0-9_.-]+"#, options: .regularExpression),
           let url = URL(string: String(message[link])) {
            return url.pathComponents.dropFirst().prefix(2).joined(separator: "/").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        if let slug = message.range(of: #"(?<![a-zA-Z0-9./-])[a-zA-Z0-9][a-zA-Z0-9-]{0,38}/[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,99}(?!/)"#, options: .regularExpression) {
            return String(message[slug]).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        return fadedAIProject
    }
}

private struct GitHubFailurePanel: View {
    let api: LiveAPI
    let repo: String
    @State private var loading = false
    @State private var report: GitHubBuildReport?
    @State private var failure: String?

    var body: some View {
        FadedSecondaryButton("Hvorfor fejlede buildet?", icon: "doc.text.magnifyingglass") {
            guard !loading, !repo.isEmpty else { return }
            loading = true
            Task {
                failure = nil
                report = nil
                defer { loading = false }
                do { report = try await api.failedBuild(in: repo) }
                catch { failure = AppErrorPresentation(error).title }
            }
        }
        .disabled(loading || repo.isEmpty)
        if loading { ProgressView("Læser GitHub Actions…").accessibilityAddTraits(.updatesFrequently) }
        if let failure { FadedDetailText(failure) }
        if let report {
            Text(report.text).textSelection(.enabled)
            Link("Se kørslen på GitHub", destination: report.url)
        }
    }
}

extension LiveAPI {
    func failedBuild(in repo: String) async throws -> GitHubBuildReport {
        let data = try JSONEncoder().encode(["repo": repo])
        let result: GitHubBuildReport = try await moduleJSON("github-build/failure", upload: data, timeout: 90)
        guard result.url.scheme == "https", result.url.host?.lowercased() == "github.com",
              result.url.user == nil, result.url.password == nil else { throw APIError.malformed }
        return result
    }
}

private extension LiveAPI {
    func removeLocalCodeRepository(_ repo: String) async throws -> Bool {
        struct Receipt: Decodable { let removed: Bool }
        let request = try JSONEncoder().encode(["repo": repo, "confirm_repo": repo])
        let receipt: Receipt = try await moduleJSON("code-repositories/removal", upload: request, timeout: 60)
        return receipt.removed
    }
}

private func batchStatus(_ status: String) -> String {
    switch status {
    case "queued": "I kø"
    case "running": "Arbejder"
    case "review": "Afventer godkendelse"
    case "applied": "Gemt på lokal gren"
    case "declined": "Intet forslag"
    case "rejected": "Afvist"
    default: "Jobbet stoppede"
    }
}

private func batchTone(_ status: String) -> FadedStatusTone {
    switch status {
    case "review": .warning
    case "applied": .success
    case "queued", "running", "declined", "rejected": .info
    default: .error
    }
}

/// Én linje i en diff med gamle/nye linjenumre og en tekstmarkør, så
/// tilføjet/fjernet kan skelnes uden farve alene (11B, Runde B).
struct FadedDiffLine: Identifiable {
    let id: Int
    enum Kind { case header, context, added, removed, note }
    let kind: Kind
    let oldNumber: Int?
    let newNumber: Int?
    let text: String
    var marker: String {
        switch kind {
        case .added: "Tilføjet"
        case .removed: "Fjernet"
        default: ""
        }
    }
}

enum FadedDiffParser {
    /// Beregner linjenumre ud fra @@-stykkerne i en almindelig unified diff.
    /// Linjer uden for et stykke (filhoveder m.m.) får ingen numre.
    static func lines(_ diff: String) -> [FadedDiffLine] {
        var result: [FadedDiffLine] = []
        var oldLine: Int?
        var newLine: Int?
        for (index, raw) in diff.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = String(raw)
            if line.hasPrefix("@@ ") {
                let fields = line.split(separator: " ")
                if fields.count >= 4, let oldStart = hunkStart(fields[1]), let newStart = hunkStart(fields[2]) {
                    oldLine = oldStart
                    newLine = newStart
                } else {
                    oldLine = nil
                    newLine = nil
                }
                result.append(.init(id: index, kind: .header, oldNumber: nil, newNumber: nil, text: line))
            } else if line.hasPrefix("+") && !line.hasPrefix("+++") {
                result.append(.init(id: index, kind: .added, oldNumber: nil, newNumber: newLine, text: line))
                if newLine != nil { newLine! += 1 }
            } else if line.hasPrefix("-") && !line.hasPrefix("---") {
                result.append(.init(id: index, kind: .removed, oldNumber: oldLine, newNumber: nil, text: line))
                if oldLine != nil { oldLine! += 1 }
            } else if line.hasPrefix("\\") {
                result.append(.init(id: index, kind: .note, oldNumber: nil, newNumber: nil, text: line))
            } else if line.hasPrefix(" ") || line.isEmpty {
                let isContext = oldLine != nil
                result.append(.init(id: index, kind: isContext ? .context : .header,
                                    oldNumber: isContext ? oldLine : nil,
                                    newNumber: isContext ? newLine : nil, text: line))
                if isContext { oldLine! += 1; newLine! += 1 }
            } else {
                result.append(.init(id: index, kind: .header, oldNumber: nil, newNumber: nil, text: line))
            }
        }
        return result
    }

    private static func hunkStart(_ field: Substring) -> Int? {
        guard let first = field.dropFirst().split(separator: ",").first, let value = Int(first), value >= 0 else { return nil }
        return value
    }
}

/// Diff-visning med linjenumre og tekstmarkører (11B). Erstatter ikke
/// FadedDiff andre steder; bruges, hvor linjenumre gør en reel forskel.
/// Ekstra friktion (Runde B, område 11): "Kun ændringer" skjuler
/// kontekstlinjer i lange filer, så man kan gennemgå uden at rulle
/// gennem uændret kode — uden ekstra menuer.
struct FadedNumberedDiff: View {
    let diff: String
    @State private var onlyChanges = false
    @Environment(\.fadedPalette) private var palette

    private func visibleLines(_ parsed: [FadedDiffLine]) -> [FadedDiffLine] {
        guard onlyChanges else { return parsed }
        // Med "Kun ændringer" beholdes tilføjede/fjernede linjer plus
        // filhovederne, så man stadig kan se, hvilken fil man er i.
        return parsed.filter { line in
            switch line.kind {
            case .added, .removed: true
            case .header: line.text.hasPrefix("diff ") || line.text.hasPrefix("--- ") || line.text.hasPrefix("+++ ")
            case .context, .note: false
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let parsed = FadedDiffParser.lines(diff)
            let lines = visibleLines(parsed)
            let added = parsed.lazy.filter { $0.kind == .added }.count
            let removed = parsed.lazy.filter { $0.kind == .removed }.count
            if palette.theme == .faded {
                HStack {
                    Label("+\(added)", systemImage: "plus.square.fill")
                        .foregroundStyle(FadedColors.green).accessibilityLabel("Tilføjet \(added) linjer")
                    Label("−\(removed)", systemImage: "minus.square.fill")
                        .foregroundStyle(FadedColors.coral).accessibilityLabel("Fjernet \(removed) linjer")
                }.font(.subheadline.bold()).monospacedDigit()
                Picker("Vis kode", selection: $onlyChanges) {
                    Text("Med sammenhæng").tag(false)
                    Text("Kun ændringer").tag(true)
                }.pickerStyle(.segmented)
            } else {
                Toggle("Kun ændringer", isOn: $onlyChanges).font(.footnote)
            }
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(lines) { line in
                        HStack(alignment: .top, spacing: 8) {
                            Text(line.oldNumber.map(String.init) ?? "")
                                .frame(width: 36, alignment: .trailing)
                            Text(line.newNumber.map(String.init) ?? "")
                                .frame(width: 36, alignment: .trailing)
                            Text(line.marker)
                                .frame(width: 52, alignment: .leading)
                                .fontWeight(.semibold)
                            Text(line.text.isEmpty ? " " : line.text)
                        }
                        .font(FadedTypography.code)
                        .padding(.vertical, palette.theme == .faded ? 3 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background((line.kind == .added ? FadedColors.green
                            : line.kind == .removed ? FadedColors.coral : Color.clear)
                            .opacity(palette.theme == .faded ? 0.16 : 0))
                        .foregroundStyle(line.kind == .added ? FadedColors.green
                            : line.kind == .removed ? FadedColors.coral : palette.secondary)
                        .textSelection(.enabled)
                    }
                }
                .padding(12)
            }
            .frame(minHeight: 100, maxHeight: 300)
            .background(FadedColors.terminal, in: RoundedRectangle(cornerRadius: FadedRadius.small))
            .overlay { RoundedRectangle(cornerRadius: FadedRadius.small).strokeBorder(FadedColors.border).allowsHitTesting(false) }
        }
    }
}

struct BatchProposalView: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    // UX S15: withAnimation skal respektere reduceret bevægelse som resten af appen.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    let api: LiveAPI
    let id: String
    let goal: String?
    let repo: String?
    @State private var detail: CodeBatchDetail?
    @State private var fileDiffs: [CodeBatchDiff] = []
    @State private var confirm = false
    @State private var confirmRejection = false
    @State private var busy = false
    @State private var reloading = false
    @State private var approvalNeedsReload = false
    @State private var failure: String?
    @State private var notice: String?

    init(api: LiveAPI, id: String, goal: String? = nil, repo: String? = nil) {
        self.api = api
        self.id = id
        self.goal = goal
        self.repo = repo
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: FadedSpacing.edge) {
                if let detail {
                    proposalSummary(detail, scrollProxy: proxy)
                    if let result = detail.result, detail.status == "review" || detail.status == "applied"
                        || !["queued", "running", "review", "applied", "declined", "rejected"].contains(detail.status) {
                        // 11F: også fejlede jobs viser resultat-/testkortet,
                        // så "batchResult" altid findes som rullemål ved fejl.
                        evidence(result, jobFailed: !["queued", "running", "review", "applied", "declined", "rejected"].contains(detail.status))
                    }
                }
                if detail == nil && failure == nil {
                    FadedCard(size: .compact) { LoadingSkeleton(label: "Henter forslaget…") }
                }
                if let failure {
                    RetryNotice(message: failure) { Task { await reload() } }.disabled(busy || reloading)
                }
                if let notice { FadedCard(size: .compact) { FadedDetailText(notice) } }
                if !fileDiffs.isEmpty {
                    FadedSectionLabel("Ændringer pr. fil")
                    ForEach(fileDiffs) { file in
                        FadedCard {
                            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                                if let path = file.path {
                                    Label { Text(verbatim: path) } icon: { Image(systemName: "doc.text") }
                                        .font(FadedTypography.code.weight(.semibold))
                                }
                                // 11B: linjenumre + tekstmarkører i stedet
                                // for kun farver (FadedDiff er urørt andre
                                // steder).
                                FadedNumberedDiff(diff: file.diff)
                            }
                        }
                        .id(file.id == fileDiffs.first?.id ? "batchFirstDiff" : "batchDiff-\(file.id)")
                    }
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        }
        .background { FadedBackground(variant: .terminal) }
        .foregroundStyle(palette.text)
        .navigationTitle("Gennemgå forslag")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Opdatér forslag", systemImage: "arrow.clockwise") { Task { await reload() } }
                    .disabled(busy || reloading)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if detail?.status == "review" { approvalBar }
        }
        .interactiveDismissDisabled(busy)
        .task { await reload() }
        .refreshable { await reload() }
        // 11D: Når appen kommer tilbage i forgrunden (fx efter tabt
        // forbindelse), hentes status for SAMME job-ID igen. Der startes
        // aldrig en ny kørsel herfra — reload() læser kun codeBatch(id).
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await reload() } }
        }
        .confirmationDialog("Gem ændringerne på PC’en?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Gem på en separat gren") { Task { await approve() } }
            Button("Annuller", role: .cancel) { }
        } message: {
            // 11C: selve godkendelsen viser de påvirkede filer ved navn,
            // ikke kun et antal, før brugeren bekræfter.
            if let changedPaths {
                Text("\(fileScope(changedPaths.count)): " + changedPaths.prefix(5).joined(separator: ", ")
                    + (changedPaths.count > 5 ? " …" : "")
                    + ". Forslaget gemmes på en separat gren i Agent Workspace på PC’en.")
            } else {
                Text("Forslaget gemmes på en separat gren i Agent Workspace på PC’en.")
            }
        }
        .confirmationDialog("Afvis kodeforslaget?", isPresented: $confirmRejection, titleVisibility: .visible) {
            Button("Afvis forslag", role: .destructive) { Task { await reject() } }
            Button("Annuller", role: .cancel) { }
        }
    }

    private var changedPaths: [String]? {
        let paths = fileDiffs.compactMap(\.path)
        guard !paths.isEmpty, paths.count == fileDiffs.count else { return nil }
        return Array(Set(paths)).sorted()
    }

    private func fileScope(_ count: Int) -> String {
        count == 1 ? "1 fil ændres" : "\(count) filer ændres"
    }

    private func proposalSummary(_ detail: CodeBatchDetail, scrollProxy: ScrollViewProxy) -> some View {
        let tone = batchTone(detail.status)
        // 11A/11F: et job regnes som fejlet, når statusen ikke er en af de
        // kendte gode/kørende tilstande — samme regel som batchStatus'
        // standardgren ("Jobbet stoppede"). Den fejlede del er PC'ens egen
        // reason-tekst; der findes intet tidsfelt i nyttelasten (se rapport).
        let jobFailed = !["queued", "running", "review", "applied", "declined", "rejected"].contains(detail.status)
        // S09/11F: knappen vises KUN ved reelt fejlet job med et reelt mål (diff eller batchResult).
        let hasFailureTarget = jobFailed && (!fileDiffs.isEmpty || detail.result != nil)
        return FadedCard(accent: tone.color(in: palette)) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedBadge(batchStatus(detail.status), tone: tone)
                if let updated = detail.updated {
                    Text("Opdateret " + Date(timeIntervalSince1970: updated).formatted(date: .abbreviated, time: .shortened)).font(.caption)
                }
                if let start = detail.started, let end = detail.finished, end >= start, end - start < 1e12 {
                    Text("Kørsel · \(Int(end - start)) sek.").font(.caption.monospacedDigit())
                }
                if let created = detail.created, let start = detail.started, start >= created, start - created < 1e12 {
                    Text("I kø · \(Int(start - created)) sek.").font(.caption.monospacedDigit())
                }
                // 11A + 11D: job-ID og aktuelt trin står altid øverst, så
                // man efter en genforbindelse kan se, at det er samme job.
                FadedDetailText("Job-ID \(id) · Trin nu: \(batchStatus(detail.status))")
                if hasFailureTarget {
                    // 11F: ét tryk ruller direkte til den fejlede del
                    // (PC'ens begrundelse og første diff nedenfor).
                    Button("Gå til fejlen", systemImage: "exclamationmark.triangle") {
                        let target = fileDiffs.isEmpty ? "batchResult" : "batchFirstDiff"
                        if reduceMotion || calmMotion { scrollProxy.scrollTo(target, anchor: .top) }
                        else { withAnimation { scrollProxy.scrollTo(target, anchor: .top) } }
                    }
                    .frame(minHeight: 44)
                }
                // Card 006: the report header names the job it belongs to.
                // Only data from the selected job is shown; links in this
                // screen come from that job's own detail payload.
                if let repo, !repo.isEmpty {
                    Text(verbatim: repo).font(FadedTypography.code).foregroundStyle(palette.secondary)
                }
                if let goal, !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    FadedSectionLabel(goal)
                }
                if detail.status == "queued" || detail.status == "running" {
                    FadedDetailText(detail.status == "queued" ? "Opgaven venter i kodekøen på PC’en." : "Code Bot forbereder forslaget på PC’en.")
                }
                if reloading {
                    ProgressView("Henter aktuel status…").accessibilityAddTraits(.updatesFrequently)
                }
                if let reason = detail.result?.reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if jobFailed { FadedSectionLabel("Fejlet del · besked fra PC’en") }
                    FadedDetailText(reason)
                }
                if let changedPaths {
                    Label(fileScope(changedPaths.count), systemImage: "doc.on.doc").font(FadedTypography.action)
                    ForEach(changedPaths.prefix(5), id: \.self) { path in
                        Text(verbatim: path).font(FadedTypography.code)
                    }
                    if changedPaths.count > 5 { FadedDetailText("Se resten under Ændringer pr. fil.") }
                } else if !fileDiffs.isEmpty {
                    FadedDetailText("Filnavne kunne ikke udledes. Gennemgå hele diffen nedenfor.")
                }
                if detail.status == "review" {
                    FadedDetailText("Ved godkendelse gemmes ændringerne på en separat lokal Git-gren på PC’en.")
                }
                if let branch = detail.result?.branch {
                    Label { Text(verbatim: branch).textSelection(.enabled) } icon: { Image(systemName: "point.topleft.down.to.point.bottomright.curvepath") }
                        .font(FadedTypography.code)
                        .accessibilityLabel("Lokal gren \(branch)")
                }
            }
        }
    }

    private func evidence(_ result: CodeBatchDetail.Proposal, jobFailed: Bool = false) -> some View {
        // 11F: resultat-/testkortet er rullemål ("batchResult") ved fejl uden diff; første linje fremhæves ved fejl.
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedSectionLabel("Kontroller på PC’en")
                if let checks = result.checks, !checks.isEmpty {
                    ForEach(Array(checks.enumerated()), id: \.offset) { entry in
                        Label { Text(verbatim: entry.element) } icon: { Image(systemName: "checkmark.circle") }
                            .font(.subheadline)
                            .fontWeight(jobFailed && entry.offset == 0 ? .bold : .regular)
                            .foregroundStyle(jobFailed && entry.offset == 0 ? palette.coral : palette.text)
                    }
                } else {
                    FadedDetailText("Der er ingen kørte kontroller i denne rapport.")
                }
                if let tests = result.tests, !tests.isEmpty {
                    Divider()
                    FadedSectionHeader("Foreslået testplan", detail: "Punkterne viser, hvad du kan teste.")
                    ForEach(Array(tests.enumerated()), id: \.offset) { entry in
                        Text(verbatim: entry.element).font(.subheadline)
                            .fontWeight(jobFailed && (result.checks?.isEmpty ?? true) && entry.offset == 0 ? .bold : .regular)
                            .foregroundStyle(jobFailed && (result.checks?.isEmpty ?? true) && entry.offset == 0 ? palette.coral : palette.text)
                    }
                }
            }
        }
        .id("batchResult")
    }

    private var approvalBlocker: String? {
        if busy { return "Venter på PC’ens bekræftelse…" }
        if reloading { return "Opdaterer forslagets status…" }
        if approvalNeedsReload { return "Opdatér forslaget, før du prøver igen." }
        if fileDiffs.isEmpty { return "PC’en har ikke sendt en diff, du kan gennemgå." }
        return nil
    }

    private var approvalBar: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if let approvalBlocker { FadedDetailText(approvalBlocker) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FadedSpacing.s) { approvalActions }
                VStack(spacing: FadedSpacing.s) { approvalActions }
            }
        }
        .padding(FadedSpacing.m)
        .fadedGlassSurface(radius: FadedRadius.card)
        .padding(.horizontal, FadedSpacing.edge).padding(.bottom, FadedSpacing.s)
    }

    @ViewBuilder private var approvalActions: some View {
        FadedSecondaryButton("Afvis forslag", icon: "xmark") { confirmRejection = true }.disabled(busy || reloading || approvalNeedsReload)
        FadedPrimaryButton("Gem på lokal gren", icon: "checkmark") { confirm = true }
            .disabled(approvalBlocker != nil)
    }

    private func reject() async {
        guard detail?.status == "review", !busy, !reloading, !approvalNeedsReload else { return }
        busy = true
        defer { busy = false }
        do {
            let rejected = try await api.rejectCodeBatch(id)
            guard rejected.id == id, rejected.status == "rejected" else { throw V2Failure.invalidResponse }
            detail = rejected
            fileDiffs = []
            notice = nil
        } catch {
            approvalNeedsReload = true
            notice = "PC’en kunne ikke bekræfte afvisningen. Opdatér for at se den aktuelle status."
        }
    }

    private func reload() async {
        guard !reloading else { return }
        reloading = true
        defer { reloading = false }
        do {
            let received = try await api.codeBatch(id)
            try Task.checkCancellation()
            guard received.id == id else { throw V2Failure.invalidResponse }
            detail = received
            fileDiffs = CodeBatchDiff.sections(received.result?.diff ?? "")
            approvalNeedsReload = false
            failure = nil
        } catch is CancellationError { return }
        catch {
            AppDiagnostics.record(error)
            failure = "Forslaget kunne ikke hentes. Tjek PC’en, og prøv igen."
        }
    }

    private func approve() async {
        guard detail?.status == "review", approvalBlocker == nil else { return }
        busy = true
        defer { busy = false }
        let authentication = LAContext()
        guard authentication.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            notice = "Slå Face ID eller Touch ID til for at godkende kodeforslaget."
            return
        }
        do {
            guard try await authentication.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                           localizedReason: "Gem kodeforslaget på en separat gren på din PC.") else { return }
            try Task.checkCancellation()
        } catch {
            notice = "Forslaget afventer stadig din godkendelse."
            return
        }
        approvalNeedsReload = true
        do {
            let applied = try await api.approveCodeBatch(id)
            await reload()
            if let branch = applied.branch { notice = "Ændringerne er gemt på \(branch)." }
        } catch {
            AppDiagnostics.record(error)
            notice = "PC’en kunne ikke bekræfte godkendelsen. Opdatér for at se den aktuelle status."
        }
    }
}

private struct CodeBatchDiff: Identifiable {
    let id: Int
    let path: String?
    let diff: String

    static func sections(_ diff: String) -> [Self] {
        guard !diff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let fallback = [Self(id: 0, path: nil, diff: diff)]
        let lines = diff.split(separator: "\n", omittingEmptySubsequences: false)
        var files: [(start: Int, path: String)] = []
        var oldRemaining = 0
        var newRemaining = 0
        for index in lines.indices {
            let line = lines[index]
            if oldRemaining > 0 || newRemaining > 0 {
                if line.first == " " || line.first == "-" { oldRemaining -= 1 }
                if line.first == " " || line.first == "+" { newRemaining -= 1 }
                guard oldRemaining >= 0, newRemaining >= 0 else { return fallback }
            } else if line.hasPrefix("@@ ") {
                let fields = line.split(separator: " ")
                guard fields.count >= 4, let old = lineCount(fields[1]), let new = lineCount(fields[2]) else { return fallback }
                oldRemaining = old
                newRemaining = new
            } else if line.hasPrefix("--- a/"), index + 1 < lines.count, lines[index + 1].hasPrefix("+++ b/") {
                files.append((index, String(lines[index + 1].dropFirst(6))))
            }
        }
        guard files.first?.start == 0, oldRemaining == 0, newRemaining == 0 else { return fallback }
        return files.enumerated().map { index, file in
            let end = index + 1 < files.count ? files[index + 1].start : lines.count
            return Self(id: file.start, path: file.path, diff: lines[file.start..<end].joined(separator: "\n"))
        }
    }

    private static func lineCount(_ field: Substring) -> Int? {
        let parts = field.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
        guard let start = parts.first.flatMap({ Int($0) }), start >= 0 else { return nil }
        if parts.count == 1 { return 1 }
        guard parts.count == 2, let count = Int(parts[1]), count >= 0 else { return nil }
        return count
    }
}
