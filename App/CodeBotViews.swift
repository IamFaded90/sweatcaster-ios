// Agent Workspace file selection, single-file proposals and human approval.
import Foundation
import SwiftUI

private struct CodeWorkspaceHero: View {
    let connected: Bool?
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if palette.theme == .faded, !type.isAccessibilitySize, let art = MusePlace.code.darkArtwork {
                MuseThumbnail(image: art, height: 116, radius: 16)
                    .overlay(alignment: .bottomLeading) {
                        Text("Kode og projekter").font(.title3.bold()).foregroundStyle(.white)
                            .padding(10).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
                            .padding(8)
                    }
            } else {
                MuseIllustratedHeader("Kode og\nprojekter", pose: .code)
            }
            if let connected {
                FadedBadge(connected ? "PC tilsluttet" : "PC offline", tone: connected ? .success : .info)
                if !connected { FadedDetailText("Lokale projekter og faner virker uden PC.") }
            }
        }
    }
}

struct CodeWorkspaceView: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass

    private struct FeatureDraft: Decodable {
        let feasible: Bool
        let reason: String
        let diff: String?
        let tests: [String]
    }
    private struct GeneratedProposal {
        let original: String?
        let revised: String
    }
    @MainActor private final class DraftStream {
        var text = ""
        var overflowed = false

        func append(_ part: String) {
            guard !overflowed else { return }
            if text.utf8.count + part.utf8.count > 64_000 {
                overflowed = true
                text = ""
            } else {
                text += part
            }
        }
    }
    private enum Autonomy: String, CaseIterable {
        case strict = "Strict"
        case guided = "Guided"
        case autonomous = "Autonomous"

        var explanation: String {
            switch self {
            case .strict: "Code Bot må kun forberede ændringer. Du godkender hver fil."
            case .guided: "Code Bot må planlægge flere trin. Hver filskrivning kræver stadig godkendelse."
            case .autonomous: "Code Bot må arbejde videre selv. Sikkerhedsgodkendelse før filskrivning er stadig aktiv."
            }
        }
    }

    let api: LiveAPI?
    let onBack: () -> Void
    var initialPath: String? = nil
    var pcConnected: Bool? = nil
    var onConnect: (() -> Void)? = nil
    @AppStorage(AppStorageKeys.codeAutonomy) private var autonomy = Autonomy.strict.rawValue
    @State private var files: [V2CodeWorkspace.File] = []
    @State private var selected = Set<String>()
    @State private var path = "notes/plan.md"
    @State private var content = ""
    @State private var proposal: V2CodeProposal?
    @State private var proposalTargetID: String?
    @State private var unverifiedApprovalID: String?
    @State private var loading = false
    @State private var workspaceLoaded = false
    @State private var fileListRequested = false
    @State private var workspaceError: String?
    @State private var contextError: String?
    @State private var workspaceRequest: UUID?
    @State private var workspaceScope: String?
    @State private var message: String?
    @State private var approval = false
    @State private var featureRequest = ""
    @State private var firstEditLine = "1"
    @State private var generatedProposal: GeneratedProposal?
    @State private var codeStatus = ""
    @State private var testPlan: [String] = []
    @State private var showFileDetails = false
    @State private var showBatchReview = false
    @State private var showRepair = false
    @State private var fileSearch = ""
    @State private var openedFile: String?
    @State private var fileToOpen: String?
    @State private var advancedExpanded = false
    @State private var customFeaturePath: String?

    var body: some View {
        GeometryReader { geometry in
            let useSplit = sizeClass == .regular && geometry.size.width >= 740
            workspaceLayout(useSplit: useSplit)
                .confirmationDialog("Hent fil fra PC’en?", isPresented: Binding(
                    get: { fileToOpen != nil }, set: { if !$0 { fileToOpen = nil } }
                ), titleVisibility: .visible, presenting: fileToOpen) { file in
                    Button("Hent og åbn") {
                        Task {
                            if await open(file), !useSplit { showFileDetails = true }
                        }
                    }
                    Button("Annuller", role: .cancel) { }
                } message: { file in
                    Text("Code Bot læser \(file) fra Agent Workspace på PC’en. Filen bliver først ændret, hvis du godkender et forslag.")
                }
        }
        .navigationBarBackButtonHidden(true)
        .task(id: api?.queueTargetID) {
            let scope = api?.queueTargetID
            if workspaceScope != scope {
                workspaceScope = scope
                files = []
                workspaceLoaded = false
                fileListRequested = false
                workspaceRequest = nil
                loading = false
                proposal = nil
                proposalTargetID = nil
                generatedProposal = nil
                testPlan = []
                approval = false
                content = ""
                path = "notes/plan.md"
                firstEditLine = "1"
                codeStatus = ""
                message = nil
                openedFile = nil
                showFileDetails = false
                showBatchReview = false
                showRepair = false
                fileSearch = ""
                fileToOpen = nil
                advancedExpanded = false
                customFeaturePath = nil
            }
            restoreContext()
            if api != nil, let initialPath { fileToOpen = initialPath }
        }
    }

    @ViewBuilder private func workspaceLayout(useSplit: Bool) -> some View {
        if useSplit {
            NavigationSplitView {
                fileNavigation(useSplit: true)
                    .navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 400)
            } detail: {
                workspaceDetail.navigationTitle("Arbejdsområde")
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack { fileNavigation(useSplit: false) }
                .sheet(isPresented: $showFileDetails) {
                    NavigationStack {
                        workspaceDetail.navigationTitle("Filændring")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Luk") { showFileDetails = false }.disabled(loading)
                                }
                            }
                    }
                    .interactiveDismissDisabled(loading)
                }
        }
    }

    private func fileNavigation(useSplit: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: FadedSpacing.edge) {
                if api != nil {
                    if !useSplit, let message { FadedToast(message, tone: .info) }
                    if let contextError { FadedToast(contextError, tone: .info) }
                    if !useSplit { openProposalCard }
                    if fileListRequested {
                        fileHeader
                        fileCards
                    } else {
                        workspaceHome(useSplit: useSplit)
                    }
                } else {
                    CodeWorkspaceHero(connected: false)
                    tabStudioLink
                    NavigationLink { CodeWorkshopView() } label: {
                        workspaceRow("Projekter på iPhone", detail: "Åbn dine lokale filer", icon: "folder")
                            .padding(.horizontal, FadedSpacing.m)
                            .fadedGlassSurface(radius: FadedRadius.card)
                    }.buttonStyle(.plain)
                    addOnsLink
                    if let onConnect {
                        FadedPrimaryButton("Åbn forbindelser", icon: "link", action: onConnect)
                    } else {
                        FadedDetailText("Du finder Forbindelser i menuen på Hjem.")
                    }
                }
            }
            .padding(FadedSpacing.edge).frame(maxWidth: 680).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background { FadedBackground(variant: .terminal) }
        .navigationTitle("Code Bot")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Tilbage", systemImage: "chevron.left", action: returnFromWorkspace)
                    .disabled(fileListRequested && loading && workspaceRequest == nil)
            }
        }
        .sheet(isPresented: $showBatchReview) {
            if let api { BatchReviewSheet(api: api).id(api.queueTargetID) }
        }
        .sheet(isPresented: $showRepair) {
            if let api { AgentRepairFlow(api: api).id(api.queueTargetID) }
        }
        .refreshable { if fileListRequested { await load() } }
    }

    @ViewBuilder private var openProposalCard: some View {
        if let proposal = currentProposal {
            FadedCard(accent: palette.cyan) {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    FadedSectionLabel("Åbent forslag")
                    Text(proposal.path).font(FadedTypography.code).foregroundStyle(palette.secondary)
                    if palette.theme == .faded, !proposal.diff.isEmpty {
                        FadedNumberedDiff(diff: proposal.diff)
                            .frame(maxHeight: 260).privacySensitive()
                    }
                    FadedPrimaryButton("Gennemgå ændringen", icon: "checklist") { showFileDetails = true }
                }
            }
        }
    }

    private func workspaceHome(useSplit: Bool) -> some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            CodeWorkspaceHero(connected: pcConnected)
            NavigationLink {
                CodeWorkshopView()
            } label: {
                workspaceRow("Projekter på iPhone", detail: "Åbn filer og faner", icon: "folder", art: .office)
                    .padding(.horizontal, FadedSpacing.m)
                    .fadedGlassSurface(radius: FadedRadius.card, border: palette.cyan.opacity(0.35))
            }
            .buttonStyle(.plain)
            if pcConnected == false, let onConnect {
                FadedSecondaryButton("Åbn forbindelser", icon: "link", action: onConnect)
            }
            if currentProposal == nil {
                tabStudioLink
            }
            FadedCard {
                VStack(alignment: .leading, spacing: 4) {
                    if currentProposal != nil {
                        tabStudioLink
                        Divider()
                    }
                    Button { showBatchReview = true } label: {
                        workspaceRow("Projekt og forslag", detail: "Flere filer og tidligere opgaver", icon: "folder", place: .code)
                    }.buttonStyle(.plain)
                    Divider()
                    Button { showRepair = true } label: {
                        workspaceRow("Fejlretning", detail: "Test og rettelser", icon: "wrench.and.screwdriver", place: .models)
                    }.buttonStyle(.plain)
                    Divider()
                    Button { Task { await load() } } label: {
                        workspaceRow("Filer på PC’en", detail: "Find og åbn en fil", icon: "doc.text", place: .pc)
                    }.buttonStyle(.plain)
                    Divider()
                    addOnsLink
                }
                .disabled(loading)
            }
            FadedSecondaryButton("Ny fil eller manuel ændring", icon: "square.and.pencil") {
                advancedExpanded = true
                if !useSplit { showFileDetails = true }
            }
            .disabled(loading || currentProposal != nil)
        }
    }

    private var tabStudioLink: some View {
        NavigationLink {
            CodeBotTabStudio(api: pcConnected == false ? nil : api)
        } label: {
            workspaceRow("Byg en fane", detail: "Prøv et udkast på iPhone", icon: "square.badge.plus", art: .sketch)
                .padding(.horizontal, FadedSpacing.m)
                .fadedGlassSurface(radius: FadedRadius.card, border: palette.cyan.opacity(0.35))
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    private var addOnsLink: some View {
        NavigationLink {
            CodeAddOnsView(api: api)
        } label: {
            workspaceRow("Tilføjelser", detail: "Dine sider og værktøjer", icon: "square.stack.3d.up", place: .studio)
        }
        .buttonStyle(.plain)
    }

    private func workspaceRow(_ title: String, detail: String, icon: String, art: MuseTool? = nil, place: MusePlace? = nil) -> some View {
        let photo = art?.artwork ?? (palette.theme == .faded ? place?.darkArtwork : place?.artwork) ?? MuseTool.office.artwork
        return HStack(spacing: FadedSpacing.m) {
            if let photo {
                photo.resizable().scaledToFill().frame(width: 62, height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 13)).accessibilityHidden(true)
            } else {
                Image(systemName: icon).foregroundStyle(palette.iris)
                    .frame(width: 44, height: 44).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(FadedTypography.action).foregroundStyle(palette.text)
                FadedDetailText(detail)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption.weight(.medium))
                .foregroundStyle(palette.secondary).accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private var fileHeader: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            FadedSectionLabel("Filer på PC’en")
            if !files.isEmpty {
                HStack(spacing: FadedSpacing.s) {
                    Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary).accessibilityHidden(true)
                    TextField("Søg i filnavne og stier", text: $fileSearch)
                        .textFieldStyle(.plain).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if !fileSearch.isEmpty {
                        Button("Ryd søgning", systemImage: "xmark.circle.fill") { fileSearch = "" }
                            .labelStyle(.iconOnly).buttonStyle(.plain).frame(width: 44, height: 44)
                    }
                }
                .padding(.leading, FadedSpacing.m).padding(.trailing, 4)
                .frame(minHeight: 48)
                .fadedGlassSurface(radius: FadedRadius.medium)
            }
        }
    }

    private func returnFromWorkspace() {
        guard fileListRequested else { onBack(); return }
        fileListRequested = false
        fileSearch = ""
        if workspaceRequest != nil {
            workspaceRequest = nil
            loading = false
        }
    }

    private var workspaceDetail: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FadedSpacing.section) {
                    if api == nil {
                        FadedEmptyState(icon: "desktopcomputer", title: "PC-forbindelse mangler",
                                        detail: "Gå til Hjem for at forbinde til din PC.",
                                        actionTitle: "Gå til Hjem", action: onBack)
                    } else {
                        if let proposal = currentProposal { proposalCard(proposal).id(proposal.change_id) }
                        if let message {
                            FadedCard(accent: palette.cyan) { Text(message).font(FadedTypography.body) }
                        }
                        if currentProposal == nil {
                            if let openedFile { readOnlyFileCard(openedFile) }
                            if featureTarget != nil {
                                featureCard
                            } else {
                                FadedSectionHeader("Vælg en fil for at fortsætte", detail: "Tryk på et filnavn og derefter Hent og åbn.")
                            }
                            DisclosureGroup(isExpanded: $advancedExpanded) {
                                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                                    manualCard
                                    autonomyCard
                                }
                                .padding(.top, FadedSpacing.s)
                            } label: { FadedSectionLabel("Avancerede indstillinger") }
                        }
                    }
                }
                .padding(FadedSpacing.edge).frame(maxWidth: 680).frame(maxWidth: .infinity)
            }
            .onChange(of: currentProposal?.change_id, initial: true) { _, id in
                if let id { proxy.scrollTo(id, anchor: .top) }
            }
            .safeAreaInset(edge: .bottom) {
                if let proposal = currentProposal {
                    workspaceApprovalBar(proposal)
                }
            }
        }
        .background(FadedBackground(variant: .terminal))
        .confirmationDialog("Skriv ændringen til PC’en?", isPresented: $approval, titleVisibility: .visible, presenting: currentProposal) { item in
            Button("Skriv filen på PC’en") { Task { await apply(item) } }
            Button("Annuller", role: .cancel) { }
        } message: { item in
            Text("Kun \(item.path) i Agent Workspace bliver ændret.")
        }
    }

    private var currentProposal: V2CodeProposal? {
        guard let api, proposalTargetID == api.queueTargetID else { return nil }
        return proposal
    }

    private var autonomyCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 8) {
                FadedSectionLabel("Autonomi")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { autonomyChoices }
                    VStack(alignment: .leading, spacing: 4) { autonomyChoices }
                }
                Text(Autonomy(rawValue: autonomy)?.explanation ?? Autonomy.strict.explanation)
                    .font(.callout).foregroundStyle(palette.secondary)
            }
        }
    }

    @ViewBuilder private var autonomyChoices: some View {
        ForEach(Autonomy.allCases, id: \.rawValue) { choice in
            FadedChip(choice.rawValue, accent: palette.lime, selected: autonomy == choice.rawValue) {
                autonomy = choice.rawValue
            }
        }
    }

    @ViewBuilder private var fileCards: some View {
        let query = fileSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let visibleFiles = query.isEmpty ? files : files.filter { $0.path.localizedStandardContains(query) }
        if let workspaceError {
            RetryNotice(message: workspaceError) { Task { await load() } }
        } else if !workspaceLoaded || workspaceRequest != nil {
            LoadingSkeleton(label: "Henter filer fra PC’en…")
        } else if files.isEmpty {
            FadedEmptyState(icon: "folder", title: "Ingen filer her endnu",
                            detail: "Tilføj en tekstfil i Agent Workspace på PC’en, og opdatér listen.",
                            actionTitle: "Opdatér filer") { Task { await load() } }
        } else if visibleFiles.isEmpty {
            FadedEmptyState(icon: "magnifyingglass", title: "Ingen matchende filer",
                            detail: "Søg på en del af filnavnet eller stien.",
                            actionTitle: "Ryd søgning") { fileSearch = "" }
        }
        ForEach(visibleFiles) { file in
            let isSelected = selected.contains(file.path)
            FadedCard(accent: openedFile == file.path ? palette.cyan : nil) {
                HStack(spacing: FadedSpacing.s) {
                    Button {
                        fileToOpen = file.path
                    } label: {
                        HStack {
                            Image(systemName: isSelected ? "bookmark.fill" : "doc.text")
                                .foregroundStyle(palette.secondary).accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text(file.path).font(FadedTypography.code)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                                    .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(palette.secondary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Åbn \(file.path)")
                    .contextMenu {
                        Button(isSelected ? "Fjern fra arbejdskontekst" : "Gem i arbejdskontekst",
                               systemImage: isSelected ? "bookmark.slash" : "bookmark") {
                            if isSelected { selected.remove(file.path) }
                            else { selected.insert(file.path) }
                            persistContext()
                        }
                    }
                }
            }
            .disabled(loading || currentProposal != nil)
        }
    }

    // Card 005: reading and editing stay separate. The opened file is shown
    // read-only here; changes only ever happen through an approved proposal.
    private func readOnlyFileCard(_ file: String) -> some View {
        FadedCard(accent: palette.cyan) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                HStack(spacing: FadedSpacing.s) {
                    FadedSectionLabel("Åben fil")
                    FadedBadge("Læsning", tone: .info)
                }
                Text(file).font(FadedTypography.code)
                ScrollView([.vertical, .horizontal]) {
                    Text(content).font(FadedTypography.code)
                        .foregroundStyle(palette.text)
                        .textSelection(.enabled)
                        .padding(FadedSpacing.s)
                }
                .frame(maxWidth: .infinity, maxHeight: 240, alignment: .topLeading)
                .background(palette.raised, in: .rect(cornerRadius: FadedRadius.small))
                .clipShape(.rect(cornerRadius: FadedRadius.small))
                FadedDetailText("Filen ændres ikke her. Ændringer kræver et forslag, du gennemgår og godkender.")
            }
        }
    }

    private var featureTarget: String? {
        let target = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, target == openedFile || target == customFeaturePath else { return nil }
        return target
    }

    private var featureBlocker: String? {
        if api == nil { return "Forbind til PC’en først." }
        if loading { return "Vent på PC’en." }
        if featureTarget == nil { return "Vælg en fil." }
        if featureRequest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Beskriv ændringen først." }
        return nil
    }

    private var featureCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Beskriv ændringen")
                if let featureTarget { Label(featureTarget, systemImage: "doc.text").font(FadedTypography.code) }
                FadedFieldLabel("Hvad skal ændres?")
                TextField("Fx: Gør fejlbeskeden nemmere at forstå", text: $featureRequest, axis: .vertical)
                    .lineLimit(2...6).textFieldStyle(.fadedTask).disabled(loading)
                    .accessibilityLabel("Beskriv ændringen")
                FadedPrimaryButton(loading ? "Forbereder forslag…" : "Lav et forslag", icon: "sparkles") {
                    Task { await generateFeature() }
                }.disabled(featureBlocker != nil)
                if let featureBlocker { Text(featureBlocker).font(.caption).foregroundStyle(palette.secondary) }
                if !codeStatus.isEmpty { Text(codeStatus).font(.caption).foregroundStyle(palette.secondary) }
            }
        }
    }

    private var manualCard: some View {
        FadedCard {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Relativ filsti", text: $path).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().textFieldStyle(.fadedTask).disabled(loading)
                    LabeledContent("Startlinje til AI-forslag") {
                        TextField("Startlinje", text: $firstEditLine).keyboardType(.numberPad)
                            .font(FadedTypography.number).multilineTextAlignment(.trailing).textFieldStyle(.fadedTask)
                            .disabled(loading)
                    }
                    FadedSecondaryButton("Brug filstien til AI-forslag") {
                        customFeaturePath = path.trimmingCharacters(in: .whitespacesAndNewlines)
                        advancedExpanded = false
                    }
                    .disabled(loading || path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    TextEditor(text: $content).font(FadedTypography.code).frame(minHeight: 180)
                        .scrollContentBackground(.hidden).padding(8).fadedInputSurface()
                        .accessibilityLabel("Nyt filindhold").disabled(loading)
                    FadedSecondaryButton("Forbered manuel ændring") { Task { await prepare() } }
                        .disabled(api == nil || loading || path.isEmpty)
                }.padding(.top, 10)
            } label: { FadedSectionLabel("Ret fil manuelt") }
        }
    }

    private func proposalCard(_ proposal: V2CodeProposal) -> some View {
        FadedCard(accent: palette.cyan) {
            VStack(alignment: .leading, spacing: 10) {
                FadedBadge("Afventer din godkendelse", tone: .warning)
                Label(proposal.path, systemImage: "folder")
                    .font(FadedTypography.code).textSelection(.enabled).privacySensitive()
                // 11B (Runde B): samme nummererede diff som i batch-
                // visningen — linjenumre og Tilføjet/Fjernet-markører,
                // så lange filer kan gennemgås uden at gætte linjer.
                FadedNumberedDiff(diff: proposal.diff).privacySensitive()
                if !testPlan.isEmpty {
                    MusePanel("Foreslået testplan", icon: "terminal") {
                        VStack(alignment: .leading, spacing: FadedSpacing.s) {
                            ForEach(Array(testPlan.enumerated()), id: \.offset) { item in
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(spacing: 0) {
                                        Circle().strokeBorder(palette.cyan, lineWidth: 2)
                                            .frame(width: 11, height: 11)
                                        if item.offset + 1 < testPlan.count {
                                            Rectangle().fill(palette.cyan.opacity(0.55)).frame(width: 2)
                                        }
                                    }.padding(.top, 4).accessibilityHidden(true)
                                    FadedDetailText("\(item.offset + 1). \(item.element)")
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }.padding(.top, FadedSpacing.s)
                    }.frame(minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    private func workspaceApprovalBar(_ proposal: V2CodeProposal) -> some View {
        VStack(spacing: FadedSpacing.s) {
            if loading { FadedDetailText("Vent på PC’en.") }
            else if unverifiedApprovalID == proposal.change_id {
                FadedDetailText("Hent filen igen for at se, om ændringen blev skrevet.")
                FadedSecondaryButton("Genindlæs filen fra PC’en", icon: "arrow.clockwise") {
                    Task { await reloadUnconfirmedProposal(proposal) }
                }
            }
            else { FadedDetailText("Ved godkendelse gemmes ændringen på din PC.") }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FadedSpacing.s) { workspaceApprovalActions(proposal) }
                VStack(spacing: FadedSpacing.s) { workspaceApprovalActions(proposal) }
            }.disabled(loading)
        }
        .padding(.horizontal, FadedSpacing.edge).padding(.vertical, FadedSpacing.s)
        .background(palette.background)
    }

    @ViewBuilder private func workspaceApprovalActions(_ proposal: V2CodeProposal) -> some View {
        FadedSecondaryButton("Afvis", role: .destructive) { Task { await reject(proposal) } }
        FadedPrimaryButton("Godkend ændring", icon: "checkmark") { approval = true }
            .disabled(unverifiedApprovalID == proposal.change_id)
    }

    private func reloadUnconfirmedProposal(_ item: V2CodeProposal) async {
        guard await open(item.path), currentProposal?.change_id == item.change_id else { return }
        proposal = nil
        proposalTargetID = nil
        generatedProposal = nil
        testPlan = []
        advancedExpanded = true
        message = "Filen er hentet. Se dens aktuelle indhold under Ret fil manuelt."
    }

    private func load() async {
        guard let api, !loading || workspaceRequest != nil else { return }
        fileListRequested = true
        let request = UUID()
        workspaceRequest = request
        workspaceError = nil
        loading = true
        defer {
            if workspaceRequest == request {
                workspaceRequest = nil
                loading = false
            }
        }
        do {
            let result = try await api.v2CodeWorkspace().files
            try Task.checkCancellation()
            guard workspaceRequest == request else { return }
            files = result
            workspaceLoaded = true
            // Card 005 control: a saved context selection from another project
            // must not follow. Keep only bookmarks that exist in this file list.
            let existing = Set(result.map(\.path))
            if !selected.isSubset(of: existing) {
                selected.formIntersection(existing)
                persistContext()
            }
        } catch {
            guard !Task.isCancelled, workspaceRequest == request else { return }
            AppDiagnostics.record(error)
            workspaceError = "Filerne kunne ikke hentes. Tjek forbindelsen, og prøv igen."
        }
    }

    private func reloadFiles(_ api: LiveAPI) async throws {
        guard fileListRequested else { return }
        let refreshed = try await api.v2CodeWorkspace().files
        if workspaceScope == api.queueTargetID { files = refreshed }
    }

    private func open(_ file: String) async -> Bool {
        guard let api, workspaceScope == api.queueTargetID, !loading else { return false }
        loading = true
        message = nil
        defer { if workspaceScope == api.queueTargetID { loading = false } }
        do {
            let found = try await api.v2CodeFile(path: file)
            try Task.checkCancellation()
            guard workspaceScope == api.queueTargetID else { return false }
            guard found.path == file else { throw V2Failure.invalidResponse }
            openedFile = found.path
            path = found.path
            content = found.content
            firstEditLine = "1"
            customFeaturePath = nil
            codeStatus = ""
            return true
        }
        catch {
            guard !Task.isCancelled else { return false }
            AppDiagnostics.record(error)
            if workspaceScope == api.queueTargetID { message = "Filen kunne ikke åbnes sikkert. Vælg den igen i fillisten." }
            return false
        }
    }

    private func prepare() async {
        guard let api, workspaceScope == api.queueTargetID, !loading else { return }
        let target = path
        proposal = nil
        proposalTargetID = nil
        generatedProposal = nil
        testPlan = []
        codeStatus = ""
        loading = true
        defer { if workspaceScope == api.queueTargetID { loading = false } }
        do {
            let prepared = try await api.v2CodeProposal(path: target, content: content)
            guard workspaceScope == api.queueTargetID else { return }
            guard prepared.requires_approval, prepared.path == target, !prepared.diff.isEmpty else { throw V2Failure.invalidResponse }
            proposal = prepared
            proposalTargetID = api.queueTargetID
            message = nil
        } catch {
            AppDiagnostics.record(error)
            if workspaceScope == api.queueTargetID { message = "Ændringen kunne ikke forberedes. Tjek filstien og prøv igen." }
        }
    }

    private func generateFeature() async {
        guard let api, workspaceScope == api.queueTargetID, !loading else { return }
        let brief = featureRequest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !brief.isEmpty, let target = featureTarget else { return }
        guard let firstLine = Int(firstEditLine.trimmingCharacters(in: .whitespacesAndNewlines)), firstLine > 0 else {
            codeStatus = "Indtast en gyldig startlinje."
            return
        }
        proposal = nil
        proposalTargetID = nil
        generatedProposal = nil
        testPlan = []
        loading = true; codeStatus = "Henter den aktuelle fil fra PC’en…"
        defer { if workspaceScope == api.queueTargetID { loading = false } }
        do {
            let original = try await workspaceSource(api, path: target)
            guard workspaceScope == api.queueTargetID else { return }
            if target == openedFile, original == nil { throw WorkspacePatch.Failure.stale }
            let source = original ?? ""
            let context = try WorkspacePatch.context(goal: brief, path: target, source: source, firstLine: firstLine)
            let request = try V2ChatRequest(message: context.prompt)
            codeStatus = context.lines.isEmpty ? "PC-modellen forbereder en ny fil…"
                : "PC-modellen gennemgår linje \(firstLine)–\(context.lines.upperBound)…"
            let stream = DraftStream()
            try await api.v2Chat(request) { event in
                await MainActor.run {
                    guard workspaceScope == api.queueTargetID else { return }
                    if event.type == .text { stream.append(event.content) }
                    if event.type == .tool_status { codeStatus = codeStatusText(event.content, api: api) }
                }
            }
            guard workspaceScope == api.queueTargetID else { return }
            guard !stream.overflowed else { throw WorkspacePatch.Failure.invalidDiff }
            let result = try JSONDecoder().decode(FeatureDraft.self, from: ModelJSON.payload(stream.text))
            guard result.feasible else {
                codeStatus = codeStatusText(result.reason, api: api)
                return
            }
            let plan = result.tests.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let diff = result.diff,
                  (1...6).contains(plan.count), plan.allSatisfy({ !$0.isEmpty && $0.count <= 300 })
            else { throw WorkspacePatch.Failure.invalidDiff }
            let revised = try WorkspacePatch.applying(diff, to: source, path: target, within: context.lines)
            try await checkSource(api, path: target, original: original)
            guard workspaceScope == api.queueTargetID else { return }
            let prepared = try await api.v2CodeProposal(path: target, content: revised)
            guard prepared.requires_approval, prepared.path == target, !prepared.diff.isEmpty else {
                throw V2Failure.invalidResponse
            }
            try await checkSource(api, path: target, original: original)
            guard workspaceScope == api.queueTargetID else { return }
            generatedProposal = GeneratedProposal(original: original, revised: revised)
            proposal = prepared
            proposalTargetID = api.queueTargetID
            testPlan = plan.map { codeStatusText($0, api: api) }
            codeStatus = "Forslaget er klar. Gennemgå diff og testplan."
        } catch {
            AppDiagnostics.record(error)
            guard workspaceScope == api.queueTargetID else { return }
            codeStatus = (error as? WorkspacePatch.Failure)?.message
                ?? pcBusyMessage(error) ?? "Code Bot kunne ikke forberede ændringen. Ingen fil blev skrevet."
        }
    }

    private func codeStatusText(_ text: String, api: LiveAPI) -> String {
        let safe = api.redactChat(text, complete: true).trimmingCharacters(in: .whitespacesAndNewlines)
        if safe.contains("Traceback (most recent call last)") { return "PC’en sendte en intern fejl." }
        return String(safe.prefix(300)).replacingOccurrences(of: #"(?i)(?:\b[A-Z]:[\\/]|\\\\)[^\r\n`\"<>]+"#,
                                                              with: "[filsti skjult]", options: .regularExpression)
    }

    private func workspaceSource(_ api: LiveAPI, path: String) async throws -> String? {
        do {
            let file = try await api.v2CodeFile(path: path)
            guard file.path == path else { throw WorkspacePatch.Failure.stale }
            return file.content
        } catch V2Failure.http(status: 404, code: _, message: _) {
            AppDiagnostics.record(V2Failure.http(status: 404, code: nil, message: nil))
            return nil
        }
    }

    private func checkSource(_ api: LiveAPI, path: String, original: String?) async throws {
        let current = try await workspaceSource(api, path: path)
        if let original, let current, original.utf8.elementsEqual(current.utf8) { return }
        guard original == nil && current == nil else { throw WorkspacePatch.Failure.stale }
    }

    private func reject(_ item: V2CodeProposal) async {
        guard let api, workspaceScope == api.queueTargetID, currentProposal?.change_id == item.change_id, !loading else { return }
        loading = true
        defer { if workspaceScope == api.queueTargetID { loading = false } }
        do {
            let result = try await api.v2ApplyCodeProposal(item.change_id, approved: false)
            guard workspaceScope == api.queueTargetID else { return }
            guard result.change_id == item.change_id, result.path == item.path else { throw V2Failure.invalidResponse }
            guard !result.applied else {
                message = "PC’en melder, at ændringen allerede er anvendt. Genindlæs filen."
                return
            }
            confirmRejection()
        } catch let V2Failure.http(status, code, explanation) where
            status == 409 && code == "NOT_READY" && explanation == "Ændringen blev ikke godkendt. Intet blev skrevet." {
            guard workspaceScope == api.queueTargetID else { return }
            confirmRejection()
        } catch {
            AppDiagnostics.record(error)
            guard workspaceScope == api.queueTargetID else { return }
            message = "PC’en bekræftede ikke afvisningen. Forslaget vises stadig."
        }
    }

    private func confirmRejection() {
        proposal = nil
        proposalTargetID = nil
        generatedProposal = nil
        testPlan = []
        codeStatus = ""
        message = "PC’en bekræftede, at forslaget er afvist."
    }

    private func apply(_ item: V2CodeProposal) async {
        guard let api, workspaceScope == api.queueTargetID, currentProposal?.change_id == item.change_id,
              unverifiedApprovalID != item.change_id, !loading else { return }
        loading = true
        defer { if workspaceScope == api.queueTargetID { loading = false } }
        do {
            if let generatedProposal {
                try await checkSource(api, path: item.path, original: generatedProposal.original)
            }
            guard workspaceScope == api.queueTargetID else { return }
            unverifiedApprovalID = item.change_id
            let result = try await api.v2ApplyCodeProposal(item.change_id, approved: true)
            guard workspaceScope == api.queueTargetID else { return }
            guard result.change_id == item.change_id, result.path == item.path else { throw V2Failure.invalidResponse }
            proposal = nil
            proposalTargetID = nil
            if result.applied, item.path == path, let generatedProposal { content = generatedProposal.revised }
            generatedProposal = nil
            codeStatus = ""
            message = result.applied ? "Ændringen er skrevet til \(result.path)." : "Intet blev ændret."
            try? await reloadFiles(api)
        } catch let failure as WorkspacePatch.Failure {
            AppDiagnostics.record(failure)
            guard workspaceScope == api.queueTargetID else { return }
            proposal = nil
            proposalTargetID = nil
            generatedProposal = nil
            message = failure.message
        } catch {
            AppDiagnostics.record(error)
            if workspaceScope == api.queueTargetID { message = "PC’en bekræftede ikke ændringen. Intet nyt forsøg blev sendt." }
        }
    }

    private func persistContext() {
        do {
            try MigratedAppData.shared.saveCodeContext(Array(selected).sorted())
            contextError = nil
        } catch { AppDiagnostics.record(error); contextError = "Filvalget kunne ikke gemmes." }
    }

    private func restoreContext() {
        selected = Set(MigratedAppData.shared.codeContext())
    }
}
