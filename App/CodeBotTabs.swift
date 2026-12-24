import Foundation
#if canImport(SwiftUI)
import Observation
import SwiftUI
import UniformTypeIdentifiers
#endif

struct CodeBotTabContent: Codable, Equatable, Sendable {
    let title: String
    let summary: String
    let html: String

    // Swift strings use canonical equivalence. JavaScript keys can differ even
    // when they render identically, so compare executable source literally.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title && lhs.summary == rhs.summary && lhs.html.utf8.elementsEqual(rhs.html.utf8)
    }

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


/// Keep one recovery copy beside the installed page, in the same atomic write.
/// Older arrays already contain id and page. Exports and backups still use CodeBotTab.
struct CodeBotInstalledTab: Codable, Equatable, Sendable {
    let id: UUID
    let page: CodeBotTabContent
    let previous: CodeBotTabContent?

    init(_ tab: CodeBotTab, replacing old: Self? = nil) {
        id = tab.id
        page = tab.page
        if let old, old.id == tab.id {
            previous = old.page == tab.page ? old.previous : old.page
        } else {
            previous = nil
        }
    }

    var current: CodeBotTab { CodeBotTab(id: id, page: page) }
    var recovery: CodeBotTab? { previous.map { CodeBotTab(id: id, page: $0) } }
}

/// A single bounded change range, including any unchanged content between edits.
/// Avoid quadratic diffing on generated miniapps whose entire HTML is on one line.
struct CodeBotTabComparison {
    let original: CodeBotTabContent
    let proposal: CodeBotTabContent
    let before: String
    let after: String
    let firstLine: Int

    init(_ original: CodeBotTabContent, _ proposal: CodeBotTabContent) {
        self.original = original
        self.proposal = proposal
        let lhs = Array(original.html)
        let rhs = Array(proposal.html)
        let limit = min(lhs.count, rhs.count)
        var prefix = 0
        var suffix = 0
        var line = 1
        while prefix < limit && lhs[prefix].unicodeScalars.elementsEqual(rhs[prefix].unicodeScalars) {
            if lhs[prefix].isNewline { line += 1 }
            prefix += 1
        }
        while suffix < limit - prefix &&
            lhs[lhs.count - suffix - 1].unicodeScalars.elementsEqual(rhs[rhs.count - suffix - 1].unicodeScalars) {
            suffix += 1
        }
        firstLine = line
        before = String(lhs[prefix..<(lhs.count - suffix)])
        after = String(rhs[prefix..<(rhs.count - suffix)])
    }

    var summary: String {
        var fields: [String] = []
        if original.title != proposal.title { fields.append("titel") }
        if original.summary != proposal.summary { fields.append("beskrivelse") }
        if !before.isEmpty || !after.isEmpty { fields.append("kode") }
        return fields.isEmpty ? "Ingen ændringer" : "Ændret · " + fields.joined(separator: ", ")
    }
}

enum CodeBotMiniAppPackage {
    static let maximumBytes = 320_000
    private static let format = "fadedai-miniapp"
    private static let version = 1

    private struct Envelope: Codable {
        let format: String
        let version: Int
        let page: CodeBotTabContent
    }

    enum Failure: LocalizedError {
        case invalid, unsupportedVersion, tooLarge
        var errorDescription: String? {
            switch self {
            case .invalid: "Filen er ikke en gyldig FadedAI-miniapp."
            case .unsupportedVersion: "Denne miniapp er gemt i et format, som appen ikke understøtter endnu."
            case .tooLarge: "Miniapp-filen er for stor."
            }
        }
    }

    static func export(_ page: CodeBotTabContent) throws -> Data {
        guard valid(page) else { throw Failure.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(Envelope(format: format, version: version, page: page))
        guard bytes.count <= maximumBytes else { throw Failure.tooLarge }
        return bytes
    }

    static func importTab(_ bytes: Data) throws -> CodeBotTab {
        guard bytes.count <= maximumBytes else { throw Failure.tooLarge }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: bytes), envelope.format == format,
              valid(envelope.page) else { throw Failure.invalid }
        guard envelope.version == version else { throw Failure.unsupportedVersion }
        return CodeBotTab(id: UUID(), page: envelope.page)
    }

    fileprivate static func valid(_ page: CodeBotTabContent) -> Bool {
        page.isValid && !page.html.contains("\0") && !page.title.contains("\0") && !page.summary.contains("\0")
    }
}

struct CodeBotTabDraftRequest: Encodable, Sendable {
    let brief: String
    let previous_html: String?

    static let localRevisionLimit = 8_000

    static let localInstructions = """
    Byg en lille berøringsvenlig FadedAI-miniapp. Svar kun med ét gyldigt JSON-objekt i én linje: {"title":"...","summary":"...","html":"<body>...</body>"}. Giv HTML som en kort linje, højst 2.200 tegn. Brug enkelte citationstegn i HTML-attributter og JavaScript-strenge. Hvis du behøver dobbelte citationstegn eller linjeskift i en JSON-streng, så JSON-escape dem. Stop straks efter objektets afsluttende }, uden komma. Hold CSS kort og al kode i dokumentet. Når en formular skal regne, konvertér først feltværdierne fra tekst til tal. Ingen netværk, eksterne ressourcer, popups, automatisk afspilning eller værktøjskald. Brug dansk, medmindre brugeren beder om et andet sprog. previous_html er kun eksisterende kode til gennemsyn. Ved revision skal du bevare de funktioner, brugeren ikke bad om at ændre.
    """

    private static let maximumResponseBytes = 30_000

    static func localDraft(_ output: String) throws -> CodeBotTabContent {
        guard output.utf8.count <= maximumResponseBytes else { throw CodeBotMiniAppPackage.Failure.tooLarge }
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        var json = jsonBody(text)
        if let end = json.lastIndex(where: { !$0.isWhitespace }), json[end] == "," {
            json = json[..<end]
        }
        let decoder = JSONDecoder()
        let page: CodeBotTabContent?
        if let native = try? decoder.decode(CodeBotTabContent.self, from: Data(json.utf8)) {
            page = native
        } else if let repaired = escapeStringControls(json), repaired.utf8.count <= maximumResponseBytes {
            page = try? decoder.decode(CodeBotTabContent.self, from: Data(repaired.utf8))
        } else {
            page = nil
        }
        guard let page, CodeBotMiniAppPackage.valid(page),
              page.html.range(of: "</body>", options: .caseInsensitive) != nil else { throw CodeBotMiniAppPackage.Failure.invalid }
        return page
    }

    private static func jsonBody(_ text: String) -> Substring {
        let fence = "```"
        guard let opening = text.firstIndex(where: \.isNewline), let closing = text.lastIndex(where: \.isNewline),
              opening < closing, text[..<opening].lowercased() == fence + "json",
              text[text.index(after: closing)...] == Substring(fence) else { return text[...] }
        return text[text.index(after: opening)..<closing]
    }

    // Some small models put raw line breaks inside a JSON string. Preserve their bytes as JSON escapes;
    // leave the rest of the response unchanged so truncated or ambiguous output still fails decoding.
    private static func escapeStringControls(_ json: Substring) -> String? {
        var repaired = ""
        repaired.reserveCapacity(json.utf8.count)
        var inString = false
        var escaped = false
        var changed = false
        for scalar in json.unicodeScalars {
            if inString, scalar.value < 0x20 {
                if escaped { repaired.append("\\") }
                repaired.append(String(format: "\\u%04x", scalar.value))
                escaped = false
                changed = true
                continue
            }
            repaired.unicodeScalars.append(scalar)
            if escaped {
                escaped = false
            } else if inString, scalar == "\\" {
                escaped = true
            } else if scalar == "\"" {
                inString.toggle()
            }
        }
        return changed ? repaired : nil
    }

}


#if canImport(SwiftUI)
@MainActor @Observable final class CodeBotTabLibrary {
    static let shared = CodeBotTabLibrary()
    static let maximumTabs = 24
    private let store: LocalFileStore
    private let file: URL
    private let draftFile: URL
    private var installed: [CodeBotInstalledTab] = []
    var tabs: [CodeBotTab] { installed.map(\.current) }
    func previous(for tab: CodeBotTab) -> CodeBotTab? {
        guard !loadFailed else { return nil }
        return installed.first(where: { $0.current == tab })?.recovery
    }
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
            let saved = try store.read([CodeBotInstalledTab].self, from: file)
            guard Self.valid(saved.map(\.current)), saved.allSatisfy({ $0.previous?.isValid != false }) else {
                throw Failure.unreadable
            }
            installed = saved
            loadFailed = false
        } catch let error where LocalFileStore.isMissing(error) {
            installed = []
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
        var updated = installed
        if let index = updated.firstIndex(where: { $0.id == tab.id }) {
            updated[index] = CodeBotInstalledTab(tab, replacing: updated[index])
        } else {
            guard updated.count < Self.maximumTabs else { throw Failure.full }
            updated.insert(CodeBotInstalledTab(tab), at: 0)
        }
        try write(updated)
        if draft == tab {
            draft = nil
            do { try store.delete(draftFile) }
            catch { AppDiagnostics.record(error) }
        }
    }

    func remove(_ id: UUID, expected: CodeBotTab? = nil) throws {
        guard !loadFailed else { throw Failure.unreadable }
        if let expected, installed.first(where: { $0.id == id })?.current != expected { throw Failure.versionChanged }
        try write(installed.filter { $0.id != id })
    }

    func forgetPrevious(_ recovery: CodeBotTab, for tab: CodeBotTab) throws {
        guard !loadFailed, let index = installed.firstIndex(where: { $0.current == tab && $0.recovery == recovery }) else {
            throw Failure.versionChanged
        }
        var updated = installed
        updated[index] = CodeBotInstalledTab(tab)
        try write(updated)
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
        try write(saved.map { CodeBotInstalledTab($0) })
    }

    private func write(_ updated: [CodeBotInstalledTab]) throws {
        try store.write(updated, to: file)
        installed = updated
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
    private var progress: String?

    var cleanBrief: String { brief.trimmingCharacters(in: .whitespacesAndNewlines) }
    var briefLength: Int { cleanBrief.unicodeScalars.count }
    var canStart: Bool { !working && (1...1_200).contains(briefLength) }

    enum Engine {
        case pc(LiveAPI)
        case phone(String)

        var title: String {
            switch self {
            case .pc: "PC"
            case .phone: "iPhone"
            }
        }
    }

    var progressTitle: String {
        progress ?? "Code Bot bygger fanen…"
    }

    func generate(using engine: Engine) {
        guard canStart else { return }
        let base = revisionBase
        if case .phone = engine, (base?.page.html.utf8.count ?? 0) > CodeBotTabDraftRequest.localRevisionLimit {
            notice = "Fanen er for stor til en samlet revision på iPhone. Ret en del i projektkopien, eller byg en ny version på PC."
            return
        }
        let id = UUID()
        let tabID = base?.id ?? UUID()
        let input = CodeBotTabDraftRequest(brief: cleanBrief, previous_html: base?.page.html)
        progress = base.map { "Bygger en ny version af \($0.page.title)…" } ?? "Code Bot bygger fanen på \(engine.title)…"
        requestID = id
        notice = nil
        task = Task {
            defer {
                if requestID == id { requestID = nil; task = nil; progress = nil }
            }
            do {
                let bytes = try JSONEncoder().encode(input)
                let page: CodeBotTabContent
                switch engine {
                case let .pc(api):
                    page = try await api.moduleJSON("code-tabs/draft", upload: bytes, timeout: 210, maximumBytes: 310_000)
                case let .phone(model):
                    var response = ""
                    try await PhoneModels.reply(modelID: model, prompt: String(decoding: bytes, as: UTF8.self),
                                                instructions: CodeBotTabDraftRequest.localInstructions, taskMode: true) {
                        response = $0
                    }
                    page = try CodeBotTabDraftRequest.localDraft(response)
                }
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
                switch engine {
                case .pc:
                    notice = (error as? CodeBotTabLibrary.Failure)?.errorDescription
                        ?? "Udkastet kunne ikke bygges. Tjek PC-forbindelsen, eller prøv en kortere beskrivelse."
                case let .phone(model):
                    if error is CodeBotMiniAppPackage.Failure {
                        notice = "Den lokale model gav ikke et færdigt udkast. Prøv at beskrive én enkel funktion."
                    } else {
                        notice = PhoneModels.replyFailureMessage(error, modelID: model)
                    }
                }
            }
        }
    }


    func stop() {
        requestID = nil
        task?.cancel()
        task = nil
        progress = nil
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
    @State private var forgetting: CodeBotTabPresentation?
    @State private var importing = false
    @State private var exporting = false
    @State private var exportDocument: CodeBotMiniAppDocument?
    @State private var preferPhone = false
    @AppStorage(PhoneModels.selectionKey) private var selectedLocalModel = "apple"

    init(api: LiveAPI?) {
        self.api = api
        _preferPhone = State(initialValue: api == nil)
    }

    private var localModel: String? {
        if PhoneModels.isReady(selectedLocalModel) { return PhoneModels.selectionID(for: selectedLocalModel) }
        return PhoneModels.textOptions.first { PhoneModels.isReady($0.id) }?.id
    }

    private var buildsOnPhone: Bool { preferPhone || api == nil }

    private var engine: CodeBotTabWork.Engine? {
        if buildsOnPhone { return localModel.map { .phone($0) } }
        return api.map { .pc($0) }
    }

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
                if item.isRecovery {
                    guard let current = item.savedVersion, library.previous(for: current) == item.tab else {
                        throw CodeBotTabLibrary.Failure.versionChanged
                    }
                }
                try library.install(item.tab, replacing: item.savedVersion)
                if work.revisionBase == item.savedVersion { work.revisionBase = nil }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], onCompletion: importMiniApp)
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .json,
                      defaultFilename: "FadedAI-miniapp") { result in
            if case let .failure(error) = result, (error as? CocoaError)?.code != .userCancelled {
                AppDiagnostics.record(error)
                work.notice = "Miniappen kunne ikke eksporteres. Prøv igen."
            }
            exportDocument = nil
        }
        .confirmationDialog("Fjern fanen?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing) { tab in
                Button("Fjern fra iPhone", role: .destructive) { remove(tab) }
                Button("Annuller", role: .cancel) {}
            } message: { tab in
                Text("\(tab.page.title) og en eventuel tidligere version fjernes fra iPhone. Separate udkast og filer i Filer bevares.")
            }
        .confirmationDialog("Slet den forrige version?", isPresented: Binding(
            get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
            titleVisibility: .visible, presenting: forgetting) { item in
                Button("Slet forrige version", role: .destructive) {
                    guard let current = item.savedVersion else { return }
                    do {
                        try library.forgetPrevious(item.tab, for: current)
                        work.notice = "Den forrige version er slettet."
                    } catch {
                        work.notice = "Den forrige version kunne ikke slettes. Åbn fanen igen."
                    }
                }
                Button("Annuller", role: .cancel) {}
            } message: { item in
                Text("Den aktuelle fane bevares. Udgaven “\(item.tab.page.title)” kan derefter ikke gendannes.")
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
                                       detail: "Byg ud fra din beskrivelse, og prøv fanen på iPhone, før du gemmer den.")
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
                    if api != nil {
                        Menu {
                            Button("PC", systemImage: "desktopcomputer") { preferPhone = false }
                            Button("iPhone", systemImage: "iphone") { preferPhone = true }
                        } label: {
                            Label(buildsOnPhone ? "Byg på iPhone" : "Byg på PC",
                                  systemImage: buildsOnPhone ? "iphone" : "desktopcomputer")
                        }
                        .accessibilityHint("Vælg hvor udkastet skal bygges.")
                    }
                    if buildsOnPhone {
                        if let localModel {
                            FadedDetailText("Lokal model · \(PhoneModels.textModelName(localModel))")
                        } else {
                            FadedDetailText("Vælg eller hent en lokal chatmodel i Indstillinger for at bygge på iPhone.")
                        }
                    }
                    FadedPrimaryButton(work.revisionBase == nil ? "Byg udkast" : "Byg ny version", icon: "hammer") {
                        guard let engine else { return }
                        editing = false
                        work.generate(using: engine)
                    }.disabled(engine == nil || !work.canStart)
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
            .disabled(work.working || (api == nil && localModel == nil))
        Menu("Udkastvalg", systemImage: "ellipsis") {
            Button("Eksportér miniapp", systemImage: "square.and.arrow.up") { exportMiniApp(tab) }
            Button("Kassér udkast", systemImage: "trash", role: .destructive) { discarding = tab }
        }
        .frame(minWidth: 44, minHeight: 44)
        .disabled(work.working)
    }

    @ViewBuilder private var savedTabs: some View {
        FadedSectionLabel("Mine faner")
        FadedSecondaryButton("Importér miniapp", icon: "square.and.arrow.down") { importing = true }
            .disabled(work.working)
        if library.loadFailed {
            RetryNotice(message: "Fanelisten kunne ikke indlæses.") { library.reload() }
        } else if library.tabs.isEmpty {
            FadedDetailText("Faner, du tilføjer, vises her og i fanehjulet.")
        }
        ForEach(library.tabs) { tab in
            FadedCard {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    FadedSectionHeader(tab.page.title, detail: tab.page.summary)
                    if let prior = library.previous(for: tab) {
                        Button {
                            editing = false
                            preview = .init(tab: prior, allowsInstall: true, savedVersion: tab, isRecovery: true)
                        } label: {
                            Label("Se eller gendan forrige version", systemImage: "clock.arrow.circlepath")
                                .font(.subheadline.bold()).frame(minHeight: 44)
                        }.disabled(work.working)
                    }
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
            Button("Byg ny version", systemImage: "pencil") { revise(tab) }.disabled(api == nil && localModel == nil)
            Button("Eksportér miniapp", systemImage: "square.and.arrow.up") { exportMiniApp(tab) }
            if let prior = library.previous(for: tab) {
                Button("Slet forrige version", systemImage: "trash", role: .destructive) {
                    forgetting = .init(tab: prior, allowsInstall: false, savedVersion: tab)
                }
            }
            Button("Fjern fane", systemImage: "trash", role: .destructive) { removing = tab }
        }
        .frame(minHeight: 44)
        .disabled(work.working)
    }

    private func importMiniApp(_ selection: Result<URL, Error>) {
        do {
            let url = try selection.get()
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            let bytes = try LocalFileStore.readBytes(from: url, maximumBytes: CodeBotMiniAppPackage.maximumBytes)
            let tab = try CodeBotMiniAppPackage.importTab(bytes)
            editing = false
            preview = .init(tab: tab, allowsInstall: true, isImported: true)
            work.notice = nil
        } catch LocalFileStore.Failure.tooLarge {
            work.notice = CodeBotMiniAppPackage.Failure.tooLarge.errorDescription
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            AppDiagnostics.record(error)
            work.notice = (error as? CodeBotMiniAppPackage.Failure)?.errorDescription
                ?? "Miniappen kunne ikke læses. Vælg en FadedAI-eksport fra Filer."
        }
    }

    private func exportMiniApp(_ tab: CodeBotTab) {
        do {
            exportDocument = CodeBotMiniAppDocument(data: try CodeBotMiniAppPackage.export(tab.page))
            exporting = true
        } catch {
            AppDiagnostics.record(error)
            work.notice = "Miniappen kunne ikke klargøres til eksport."
        }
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
            try library.remove(tab.id, expected: tab)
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

private struct CodeBotMiniAppDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, data.count <= CodeBotMiniAppPackage.maximumBytes else {
            throw CodeBotMiniAppPackage.Failure.invalid
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct CodeBotTabPresentation: Identifiable {
    let id = UUID()
    let tab: CodeBotTab
    let allowsInstall: Bool
    var savedVersion: CodeBotTab? = nil
    var isImported = false
    var isRecovery = false
}

@MainActor private struct CodeBotChangeReview: View {
    let comparison: CodeBotTabComparison
    let isRecovery: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    private var target: String { isRecovery ? "Forrige version" : "Forslag" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.m) {
                    Text(comparison.summary).font(.headline)
                    NavigationLink {
                        CodeBotTabBrowser(html: comparison.original.html, onReadyChanged: { _ in })
                            .musePageSurface()
                            .navigationTitle("Nuværende fane")
                    } label: {
                        Label("Prøv den nuværende fane", systemImage: "play.rectangle")
                            .frame(minHeight: 44)
                    }
                    details("Nuværende", page: comparison.original)
                    details(target, page: comparison.proposal)
                    if !comparison.before.isEmpty || !comparison.after.isEmpty {
                        Text("Kode fra linje \(comparison.firstLine)").font(.headline)
                        FadedDetailText("Fra første til sidste ændring. Der kan også være uændret kode imellem.")
                        code("Nuværende", text: comparison.before)
                        code(target, text: comparison.after)
                    }
                    DisclosureGroup("Hele koden") {
                        code("Nuværende", text: comparison.original.html)
                        code(target, text: comparison.proposal.html)
                    }
                }
                .padding(FadedSpacing.edge)
                .frame(maxWidth: 620, alignment: .leading)
            }
            .foregroundStyle(palette.text)
            .background { FadedBackground(variant: .terminal) }
            .navigationTitle("Sammenlign")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Færdig") { dismiss() } } }
        }
    }

    private func details(_ title: String, page: CodeBotTabContent) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.caption.bold()).foregroundStyle(palette.secondary)
                Text(verbatim: page.title).font(.headline)
                Text(verbatim: page.summary).font(.subheadline)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func code(_ label: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.bold())
            if text.isEmpty {
                FadedDetailText("Tomt felt")
            } else {
                Text(verbatim: text).font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).background(palette.raised, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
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
    @State private var started = false
    @State private var reviewing = false
    @State private var pane = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if presentation.isImported && !started {
                    FadedEmptyState(icon: "app.badge.checkmark", title: presentation.tab.page.title,
                                    detail: "Miniappen kan indeholde interaktiv kode. Åbn forhåndsvisningen, hvis du vil prøve den offline.",
                                    actionTitle: "Prøv miniappen") { started = true }
                        .padding(FadedSpacing.edge)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Label(presentation.tab.page.title, systemImage: "folder")
                        .font(.title2.bold()).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, FadedSpacing.edge)
                    Picker("Faneindhold", selection: $pane) {
                        Text("Visning").tag(0)
                        Text("Ændringer").tag(1)
                        Text("Filer").tag(2)
                    }.pickerStyle(.segmented).padding(FadedSpacing.edge)
                    ZStack {
                        CodeBotTabBrowser(html: presentation.tab.page.html, onReadyChanged: { ready = $0 })
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(pane == 0 ? 1 : 0).allowsHitTesting(pane == 0).accessibilityHidden(pane != 0)
                        if pane != 0 {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 14) {
                                    if pane == 1 {
                                        Label(saved ? "Gemt" : "Kun en forhåndsvisning", systemImage: "square.stack").font(.headline)
                                        if presentation.savedVersion != nil && !saved {
                                            FadedPrimaryButton("Sammenlign versioner", icon: "rectangle.split.2x1") { reviewing = true }
                                        } else {
                                            Text(presentation.tab.page.title)
                                            if !saved { FadedDetailText("Ny fane · Ingen tidligere version at sammenligne med.") }
                                        }
                                    } else {
                                        Label("index.html · \(presentation.tab.page.html.utf8.count) bytes", systemImage: "doc.text")
                                        Text(verbatim: String(presentation.tab.page.html.prefix(12000)))
                                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                        if presentation.tab.page.html.count > 12000 { Text("Viser de første 12.000 tegn.") }
                                    }
                                }.padding().frame(maxWidth: .infinity, alignment: .leading).fadedGlassSurface(radius: 18)
                            }.padding(.horizontal)
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 18)).padding(.horizontal, 12)
                    if presentation.allowsInstall { installBar }
                }
            }
            .background { FadedBackground(variant: .terminal) }
            .navigationTitle("Code Bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
            .sheet(isPresented: $reviewing) {
                if let original = presentation.savedVersion {
                    CodeBotChangeReview(comparison: .init(original.page, presentation.tab.page),
                                        isRecovery: presentation.isRecovery)
                }
            }
            .confirmationDialog(presentation.isRecovery ? "Gendan den forrige version?" : "Gem i fanehjulet?",
                                isPresented: $saving, titleVisibility: .visible) {
                Button(presentation.isRecovery ? "Gendan" : "Gem fanen") { save() }.disabled(!ready)
                Button("Annuller", role: .cancel) {}
            } message: {
                Text(presentation.savedVersion == nil
                    ? "Denne version gemmes på iPhone og kan åbnes uden PC."
                    : "Den nuværende version bliver din eneste gendannelseskopi på denne iPhone. Den følger ikke med ved eksport eller backup.")
            }
        }
    }

    private var installBar: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if let result { FadedDetailText(result).accessibilityAddTraits(.updatesFrequently) }
            if saved {
                FadedSecondaryButton("Færdig", icon: "checkmark") { dismiss() }
            } else {
                if presentation.savedVersion == presentation.tab {
                    FadedDetailText("Fanen er allerede gemt i denne version.")
                } else {
                    if presentation.savedVersion != nil {
                        Button { reviewing = true } label: {
                            HStack {
                                Label("Gennemse ændringer", systemImage: "arrow.triangle.branch")
                                Spacer()
                                Image(systemName: "chevron.right")
                            }.padding(12).fadedGlassSurface(radius: 16)
                        }.buttonStyle(.plain)
                    }
                    FadedDetailText("Kun en forhåndsvisning · Gemmes først, når du bekræfter.")
                    FadedPrimaryButton(presentation.isRecovery ? "Gendan forrige version" : "Godkend fane",
                                       icon: presentation.isRecovery ? "clock.arrow.circlepath" : "square.grid.2x2") { saving = true }
                        .disabled(!ready)
                }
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
            result = presentation.isRecovery ? "Den forrige version er gendannet i hjulet."
                : "Fanen er gemt. Du finder den i hjulet og under Alle faner."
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

#endif
