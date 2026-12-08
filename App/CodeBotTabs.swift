import Foundation
import Observation
import SwiftUI

struct CodeBotTabContent: Codable, Equatable, Sendable {
    let title: String
    let summary: String
    let html: String

    var isValid: Bool {
        (1...48).contains(title.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count)
            && (1...400).contains(summary.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count)
            && (1...49_152).contains(html.utf8.count)
            && html.range(of: "<body", options: .caseInsensitive) != nil
    }
}

struct CodeBotTab: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let page: CodeBotTabContent
    var wheelID: String { "code-tab:" + id.uuidString.lowercased() }
}

@MainActor @Observable final class CodeBotTabLibrary {
    static let shared = CodeBotTabLibrary()
    static let maximumTabs = 24
    private let store: LocalFileStore
    private let file: URL
    private let draftFile: URL
    private(set) var tabs: [CodeBotTab] = []
    private(set) var draft: CodeBotTab?
    private(set) var loadFailed = false

    enum Failure: LocalizedError {
        case invalid, full, unreadable, versionChanged

        var errorDescription: String? {
            switch self {
            case .invalid: "Udkastet kunne ikke læses som en fane. Prøv at bygge det igen."
            case .full: "Du har 24 gemte faner. Fjern en, før du tilføjer en ny."
            case .unreadable: "Fanelisten kunne ikke læses. Prøv at indlæse den igen."
            case .versionChanged: "Fanen blev ændret, mens du prøvede udkastet. Åbn forhåndsvisningen igen for at gemme."
            }
        }
    }

    init(root: URL = .applicationSupportDirectory.appending(path: "FadedAI", directoryHint: .isDirectory)) {
        store = LocalFileStore(root: root, maximumBytes: 8_000_000)
        file = root.appending(path: "code-bot-tabs.json")
        draftFile = root.appending(path: "code-bot-draft.json")
        reload()
    }

    func reload() {
        do {
            let saved = try store.read([CodeBotTab].self, from: file)
            guard Self.valid(saved) else { throw Failure.unreadable }
            tabs = saved
            loadFailed = false
        } catch let error where LocalFileStore.isMissing(error) {
            tabs = []
            loadFailed = false
        } catch {
            AppDiagnostics.record(error)
            loadFailed = true
        }
        do {
            let saved = try store.read(CodeBotTab.self, from: draftFile)
            guard saved.page.isValid else { throw Failure.invalid }
            draft = tabs.contains(saved) ? nil : saved
        } catch let error where LocalFileStore.isMissing(error) {
            draft = nil
        } catch {
            AppDiagnostics.record(error)
        }
    }

    func keepDraft(_ tab: CodeBotTab) throws {
        guard tab.page.isValid else { throw Failure.invalid }
        draft = tab
        try store.write(tab, to: draftFile)
    }

    func install(_ tab: CodeBotTab, replacing expected: CodeBotTab?) throws {
        guard !loadFailed else { throw Failure.unreadable }
        guard tab.page.isValid else { throw Failure.invalid }
        guard tabs.first(where: { $0.id == tab.id }) == expected else { throw Failure.versionChanged }
        var updated = tabs
        if let index = updated.firstIndex(where: { $0.id == tab.id }) {
            updated[index] = tab
        } else {
            guard updated.count < Self.maximumTabs else { throw Failure.full }
            updated.insert(tab, at: 0)
        }
        try write(updated)
        if draft == tab {
            draft = nil
            do { try store.delete(draftFile) }
            catch { AppDiagnostics.record(error) }
        }
    }

    func remove(_ id: UUID) throws {
        guard !loadFailed else { throw Failure.unreadable }
        try write(tabs.filter { $0.id != id })
    }

    func discardDraft(_ tab: CodeBotTab) throws {
        guard draft == tab else { return }
        try store.delete(draftFile)
        draft = nil
    }

    func reloadAfterReset() {
        CodeBotTabWork.shared.reset()
        reload()
    }

    static func valid(_ saved: [CodeBotTab]) -> Bool {
        saved.count <= maximumTabs && saved.allSatisfy { $0.page.isValid }
            && Set(saved.map(\.id)).count == saved.count
    }

    func tabsForBackup() throws -> [CodeBotTab] {
        guard !loadFailed else { throw Failure.unreadable }
        return tabs
    }

    func restoreSavedTabs(_ saved: [CodeBotTab]) throws {
        guard !loadFailed else { throw Failure.unreadable }
        guard Self.valid(saved) else { throw Failure.invalid }
        try write(saved)
    }

    private func write(_ updated: [CodeBotTab]) throws {
        try store.write(updated, to: file)
        tabs = updated
    }
}

@MainActor @Observable private final class CodeBotTabWork {
    static let shared = CodeBotTabWork()

    var brief = ""
    var revisionBase: CodeBotTab?
    var notice: String?
    private var task: Task<Void, Never>?
    var working: Bool { task != nil }
    private var requestID: UUID?
    private var title: String?

    var cleanBrief: String { brief.trimmingCharacters(in: .whitespacesAndNewlines) }
    var briefLength: Int { cleanBrief.unicodeScalars.count }
    var canStart: Bool { !working && (1...1_200).contains(briefLength) }
    var progressTitle: String {
        title.map { "Bygger en ny version af \($0)…" } ?? "Code Bot bygger fanen på PC’en…"
    }

    func generate(api: LiveAPI) {
        guard canStart else { return }
        struct Request: Encodable {
            let brief: String
            let previous_html: String?
        }
        let id = UUID()
        let tabID = revisionBase?.id ?? UUID()
        let input = Request(brief: cleanBrief, previous_html: revisionBase?.page.html)
        title = revisionBase?.page.title
        requestID = id
        notice = nil
        task = Task {
            defer {
                if requestID == id { requestID = nil; task = nil; title = nil }
            }
            do {
                let page: CodeBotTabContent = try await api.moduleJSON("code-tabs/draft",
                    upload: JSONEncoder().encode(input), timeout: 210, maximumBytes: 310_000)
                try Task.checkCancellation()
                guard requestID == id else { return }
                guard page.isValid else { throw CodeBotTabLibrary.Failure.invalid }
                do {
                    try CodeBotTabLibrary.shared.keepDraft(CodeBotTab(id: tabID, page: page))
                } catch {
                    AppDiagnostics.record(error)
                    notice = "Udkastet kan prøves nu. iPhone kunne ikke gemme det til senere."
                }
                brief = ""
                revisionBase = nil
            } catch is CancellationError {
                return
            } catch let APIError.http(status, _) where status == 404 {
                if requestID == id { notice = "Opdatér FadedAI på din PC for at bruge Fanebygger." }
            } catch let APIError.http(status, problem) {
                guard requestID == id else { return }
                notice = problem?.message ?? (status == 503 ? "PC’en er optaget. Prøv igen om lidt."
                    : "PC’en kunne ikke bygge fanen. Prøv igen.")
            } catch {
                guard requestID == id else { return }
                AppDiagnostics.record(error)
                notice = (error as? CodeBotTabLibrary.Failure)?.errorDescription
                    ?? "Udkastet kunne ikke bygges. Tjek PC-forbindelsen, eller prøv en kortere beskrivelse."
            }
        }
    }

    func stop() {
        requestID = nil
        task?.cancel()
        task = nil
        title = nil
    }

    func reset() {
        stop()
        brief = ""
        revisionBase = nil
        notice = nil
    }
}

@MainActor struct CodeBotTabStudio: View {
    let api: LiveAPI?
    @Environment(\.fadedPalette) private var palette
    @FocusState private var editing: Bool
    @State private var library = CodeBotTabLibrary.shared
    @State private var work = CodeBotTabWork.shared
    @State private var preview: CodeBotTabPresentation?
    @State private var removing: CodeBotTab?
    @State private var discarding: CodeBotTab?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.l) {
                    if let notice = work.notice { FadedDetailText(notice) }
                    if let draft = library.draft { draftCard(draft).id("code-tab-draft") }
                    builder.id("code-tab-brief")
                    savedTabs
                }
                .padding(FadedSpacing.edge)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: work.revisionBase?.id) { _, id in
                if id != nil { reader.scrollTo("code-tab-brief", anchor: .top) }
            }
            .onChange(of: library.draft) { _, draft in
                if draft != nil { reader.scrollTo("code-tab-draft", anchor: .top) }
            }
        }
        .background { FadedBackground(variant: .terminal) }
        .navigationTitle("Byg en fane")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $preview) { item in
            CodeBotTabPreview(presentation: item) {
                try library.install(item.tab, replacing: item.savedVersion)
            }
        }
        .confirmationDialog("Fjern fanen?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing) { tab in
                Button("Fjern fra iPhone", role: .destructive) { remove(tab) }
                Button("Annuller", role: .cancel) {}
            } message: { tab in
                Text("\(tab.page.title) fjernes fra fanehjulet og fra listen her.")
            }
        .confirmationDialog("Kassér udkastet?", isPresented: Binding(
            get: { discarding != nil }, set: { if !$0 { discarding = nil } }),
            titleVisibility: .visible, presenting: discarding) { tab in
                Button("Kassér udkast", role: .destructive) { discardDraft(tab) }
                Button("Annuller", role: .cancel) {}
            }
    }

    private var builder: some View {
        @Bindable var form = work
        return FadedCard(size: .hero) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                if let revisionBase = work.revisionBase {
                    FadedSectionHeader("Ret \(revisionBase.page.title)", detail: "Beskriv, hvad du vil ændre i næste version.")
                    FadedSecondaryButton("Byg i stedet en ny fane", icon: "plus") {
                        work.revisionBase = nil
                        work.brief = ""
                    }.disabled(work.working)
                } else {
                    FadedSectionHeader("Hvad skal fanen kunne?",
                                       detail: "PC’en bygger ud fra din beskrivelse. Du prøver fanen på iPhone, før du gemmer den.")
                }
                TextField(work.revisionBase == nil ? "Fx sammenlign to lydfiler" : "Fx tilføj en knap til at skifte spor",
                          text: $form.brief, axis: .vertical)
                    .lineLimit(3...7)
                    .textFieldStyle(.fadedTask)
                    .focused($editing)
                    .accessibilityLabel("Beskrivelse af fanen")
                    .disabled(work.working)
                if work.briefLength >= 1_000 {
                    FadedDetailText("Beskrivelsen må fylde op til 1.200 tegn.")
                }
                if work.working {
                    ProgressView(work.progressTitle)
                        .accessibilityAddTraits(.updatesFrequently)
                    FadedDetailText("Du kan skifte fane og vende tilbage til udkastet.")
                    FadedSecondaryButton("Stop med at vente", icon: "stop.circle") {
                        work.stop()
                        work.notice = "Ventningen er stoppet. Du kan prøve igen."
                    }
                } else {
                    FadedPrimaryButton(work.revisionBase == nil ? "Byg udkast" : "Byg ny version", icon: "hammer") {
                        guard let api else { return }
                        editing = false
                        work.generate(api: api)
                    }.disabled(api == nil || !work.canStart)
                    if api == nil { FadedDetailText("Forbind din PC for at bygge eller ændre en fane.") }
                }
            }
        }
    }

    private func draftCard(_ tab: CodeBotTab) -> some View {
        FadedCard(accent: palette.cyan) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedSectionHeader(tab.page.title, detail: tab.page.summary)
                FadedPrimaryButton("Prøv fanen på iPhone", icon: "play.rectangle") {
                    editing = false
                    preview = .init(tab: tab, allowsInstall: true,
                                    savedVersion: library.tabs.first { $0.id == tab.id })
                }
                ViewThatFits(in: .horizontal) {

                    HStack { draftActions(tab) }
                    VStack(alignment: .leading, spacing: FadedSpacing.s) { draftActions(tab) }
                }
            }
        }
    }

    private func tabCopyLink(_ tab: CodeBotTab) -> some View {
        NavigationLink {
            CodeWorkshopView(copiedTab: tab)
        } label: {
            Label("Åbn projektkopi på iPhone", systemImage: "doc.on.doc")
        }
        .accessibilityHint("Åbner en separat kopi, som ikke ændrer fanen i hjulet.")
    }

    @ViewBuilder private func draftActions(_ tab: CodeBotTab) -> some View {
        tabCopyLink(tab)
        FadedSecondaryButton("Beskriv en ændring", icon: "pencil") { revise(tab) }
            .disabled(work.working || api == nil)
        Menu("Udkastvalg", systemImage: "ellipsis") {
            Button("Kassér udkast", systemImage: "trash", role: .destructive) { discarding = tab }
        }
        .frame(minWidth: 44, minHeight: 44)
        .disabled(work.working)
    }

    @ViewBuilder private var savedTabs: some View {
        FadedSectionLabel("Mine faner")
        if library.loadFailed {
            RetryNotice(message: "Fanelisten kunne ikke indlæses.") { library.reload() }
        } else if library.tabs.isEmpty {
            FadedDetailText("Faner, du tilføjer, vises her og i fanehjulet.")
        }
        ForEach(library.tabs) { tab in
            FadedCard {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    FadedSectionHeader(tab.page.title, detail: tab.page.summary)
                    ViewThatFits(in: .horizontal) {

                        HStack(spacing: FadedSpacing.s) { savedActions(tab) }
                        VStack(alignment: .leading, spacing: FadedSpacing.s) { savedActions(tab) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func savedActions(_ tab: CodeBotTab) -> some View {
        tabCopyLink(tab)
        FadedSecondaryButton("Forhåndsvisning", icon: "eye") {
            editing = false
            preview = .init(tab: tab, allowsInstall: false)
        }
        Menu("Fanevalg", systemImage: "ellipsis") {
            Button("Byg ny version", systemImage: "pencil") { revise(tab) }.disabled(api == nil)
            Button("Fjern fane", systemImage: "trash", role: .destructive) { removing = tab }
        }
        .frame(minHeight: 44)
        .disabled(work.working)
    }

    private func revise(_ tab: CodeBotTab) {
        guard !work.working else { return }
        work.revisionBase = tab
        work.brief = ""
        work.notice = nil
        editing = true
    }

    private func remove(_ tab: CodeBotTab) {
        do {
            try library.remove(tab.id)
            if work.revisionBase?.id == tab.id { work.revisionBase = nil }
            work.notice = "Fanen er fjernet fra hjulet."
        } catch {
            AppDiagnostics.record(error)
            work.notice = "Fanen kunne ikke fjernes. Prøv igen."
        }
    }

    private func discardDraft(_ tab: CodeBotTab) {
        do {
            try library.discardDraft(tab)
            if work.revisionBase == tab { work.revisionBase = nil }
            work.notice = nil
        } catch {
            AppDiagnostics.record(error)
            work.notice = "Udkastet kunne ikke kasseres. Prøv igen."
        }
    }
}

private struct CodeBotTabPresentation: Identifiable {
    let id = UUID()
    let tab: CodeBotTab
    let allowsInstall: Bool
    var savedVersion: CodeBotTab? = nil
}

@MainActor private struct CodeBotTabPreview: View {
    let presentation: CodeBotTabPresentation
    let install: () throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @State private var ready = false
    @State private var saving = false
    @State private var result: String?
    @State private var saved = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                FadedDetailText("Prøv knapperne og vælg eventuelt en fil. Fanen kører lokalt på iPhone.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(FadedSpacing.edge)
                CodeBotTabBrowser(html: presentation.tab.page.html, onReadyChanged: { ready = $0 })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if presentation.allowsInstall { installBar }
            }
            .background { FadedBackground(variant: .terminal) }
            .navigationTitle(presentation.tab.page.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
            .confirmationDialog("Gem i fanehjulet?", isPresented: $saving, titleVisibility: .visible) {
                Button("Gem fanen") { save() }.disabled(!ready)
                Button("Annuller", role: .cancel) {}
            } message: {
                Text(presentation.savedVersion == nil
                    ? "Denne version gemmes på iPhone og kan åbnes uden PC."
                    : "Denne version erstatter den, der ligger i fanehjulet.")
            }
        }
    }

    private var installBar: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if let result { FadedDetailText(result).accessibilityAddTraits(.updatesFrequently) }
            if saved {
                FadedSecondaryButton("Færdig", icon: "checkmark") { dismiss() }
            } else {
                FadedPrimaryButton("Gem i fanehjulet", icon: "square.grid.2x2") { saving = true }
                    .disabled(!ready)
            }
        }
        .padding(FadedSpacing.edge)
        .background(palette.background)
    }

    private func save() {
        guard ready, !saved else { return }
        do {
            try install()
            saved = true
            result = "Fanen er gemt. Du finder den i hjulet og under Alle faner."
        } catch {
            AppDiagnostics.record(error)
            result = (error as? CodeBotTabLibrary.Failure)?.errorDescription
                ?? "Fanen kunne ikke gemmes på iPhone. Prøv igen."
        }
    }
}

@MainActor struct CodeBotSavedTabScreen: View {
    let tab: CodeBotTab
    let onBack: () -> Void

    var body: some View {
        NavigationStack {
            CodeBotTabBrowser(html: tab.page.html)
                .id(tab.page.html)
                .background { FadedBackground(variant: .terminal) }
                .navigationTitle(tab.page.title)
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(true)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Tilbage", systemImage: "chevron.left", action: onBack)
                    }
                }
        }
        .navigationBarBackButtonHidden(true)
    }
}
