import Foundation
import SwiftUI

enum PCModelSelection {
    static let adultRoleplayLabel = "18+ rollespil"

    static func isAdultRoleplayModel(_ id: String?) -> Bool {
        id == "dolphin3-8b"
    }

    static func key(for api: LiveAPI?) -> String {
        AppStorageKeys.pcModel(api?.queueTargetID)
    }

    static func saved(for api: LiveAPI?, defaults: UserDefaults = .standard) -> String? {
        guard api != nil, let value = defaults.string(forKey: key(for: api)), !value.isEmpty else { return nil }
        return value
    }

    static func set(_ id: String, for api: LiveAPI?, defaults: UserDefaults = .standard) {
        guard api != nil else { return }
        if id.isEmpty { defaults.removeObject(forKey: key(for: api)) }
        else { defaults.set(id, forKey: key(for: api)) }
    }

    static func usable(_ entry: V2Models.Entry) -> Bool {
        FadedModelRegistry.supportsPCText(available: entry.available, capabilities: entry.capabilities,
                                           requiresImage: entry.requiresImageForChat)
    }

    static func preferredVision(in catalog: V2Models) -> V2Models.Entry? {
        let models = installed(in: catalog).filter(\.supportsImageChat)
        return models.first { $0.id == "qwen3-vl-4b" } ?? models.first(where: \.loaded) ?? models.first
    }

    static func installed(in catalog: V2Models) -> [V2Models.Entry] {
        var seen = Set<String>()
        return catalog.models.filter { $0.available && !$0.id.isEmpty && seen.insert($0.id).inserted }
    }

    static func advertised(in catalog: V2Models) -> [V2Models.Entry] {
        let available = Dictionary(uniqueKeysWithValues: installed(in: catalog).map { ($0.id, $0) })
        var seen = Set<String>()
        return catalog.models.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }.map { available[$0.id] ?? $0 }
    }

    static func textModel(in catalog: V2Models, preferredID: String?) -> V2Models.Entry? {
        let models = installed(in: catalog).filter(usable)
        return models.first { $0.id == preferredID }
            ?? models.first { $0.id == catalog.default_model_id }
            ?? models.first { $0.loaded }
            ?? models.first
    }
}

struct PCModelsView: View {
    let api: LiveAPI?
    private let onChoose: ((V2Models.Entry) -> Void)?
    @Environment(\.fadedPalette) private var palette
    @AppStorage private var selected: String
    @State private var catalog: V2Models?
    @State private var notice: String?
    @State private var loadedTargetID: String?
    @State private var requestID: UUID?
    @State private var filter = ""
    @State private var expandedModels = Set<String>()

    init(api: LiveAPI?, onChoose: ((V2Models.Entry) -> Void)? = nil) {
        self.api = api
        self.onChoose = onChoose
        _selected = AppStorage(wrappedValue: "", PCModelSelection.key(for: api))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: FadedSpacing.m) {
                if onChoose == nil {
                    MuseIllustratedHeader("Modeller\npå din PC", pose: .models)
                }
                if api != nil {
                    FadedDetailText("Vælg en model til PC-chat. PC’en indlæser den, når du sender en besked.")
                }
                modelContent
            }
            .padding(FadedSpacing.edge).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .navigationTitle("PC-modeller")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Opdatér modeller", systemImage: "arrow.clockwise") { Task { await refresh() } }
                .disabled(api == nil || requestID != nil)
        }
        .task(id: api?.queueTargetID) {
            filter = ""; expandedModels.removeAll()
            await refresh()
        }
        .refreshable { await refresh() }
    }

    @ViewBuilder private var modelContent: some View {
        if api == nil {
            FadedEmptyState(icon: "desktopcomputer", title: "Ingen PC-forbindelse",
                            detail: "Gå tilbage til Indstillinger, og forbind til PC’en for at se dens modeller.")
        } else if loadedTargetID != api?.queueTargetID {
            catalogLoading
        } else if let notice {
            FadedCard(accent: palette.coral) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(notice)
                    FadedSecondaryButton("Prøv igen", icon: "arrow.clockwise") { Task { await refresh() } }
                }
            }
        } else if let catalog, PCModelSelection.advertised(in: catalog).isEmpty {
            FadedEmptyState(icon: "cpu", title: "Ingen modeller i PC-kataloget",
                            detail: "PC’en sendte et tomt modelkatalog. Kontrollér Ollama på PC’en, og opdatér listen.",
                            actionTitle: "Opdatér modeller") { Task { await refresh() } }
        } else if let catalog {
            let models = PCModelSelection.advertised(in: catalog)
            let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
            let shown = models.filter {
                query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)
            }
            let ready = shown.filter(PCModelSelection.usable)
            let other = shown.filter { $0.available && !PCModelSelection.usable($0) }
            let missing = shown.filter { !$0.available }
            if onChoose == nil {
                catalogSummary(total: models.count, installed: models.filter { $0.available }.count,
                               loaded: models.filter { $0.available && $0.loaded }.count)
            }
            if models.count > 3 || !filter.isEmpty {
                HStack {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true)
                    TextField("Find en model", text: $filter).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if !filter.isEmpty {
                        Button("Ryd søgning", systemImage: "xmark.circle.fill") { filter = "" }
                            .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }
                }.padding(.horizontal, 12).frame(minHeight: 48).fadedGlassSurface(radius: 16)
            }
            if shown.isEmpty { FadedDetailText("Ingen modeller matcher søgningen.") }
            if !selected.isEmpty && !catalog.models.contains(where: { $0.id == selected && PCModelSelection.usable($0) }) {
                Text("Den tidligere valgte model er utilgængelig. Vælg en installeret chatmodel, hvis der er en klar.")
                    .font(.footnote).foregroundStyle(palette.secondary)
            }
            if !ready.isEmpty {
                FadedSectionLabel("Klar til PC-chat · \(ready.count)")
                ForEach(ready) { model in
                    modelCard(model, standard: model.id == catalog.default_model_id)
                }
            } else if query.isEmpty {
                FadedDetailText("Der er endnu ingen installerede tekstmodeller til PC-chat.")
            }
            if !missing.isEmpty {
                FadedSectionLabel("Kan hentes på PC’en")
                FadedDetailText("Åbn FadedAI – Hent modeller på PC’en. Opdatér derefter listen her.")
                ForEach(missing) { model in
                    modelCard(model, standard: model.id == catalog.default_model_id)
                }
            }
            if !other.isEmpty {
                FadedSectionLabel("Til andre opgaver")
                ForEach(other) { model in
                    modelCard(model, standard: model.id == catalog.default_model_id)
                }
            }
        } else {
            catalogLoading
        }
    }

    private func catalogSummary(total: Int, installed: Int, loaded: Int) -> some View {
        FadedCard(size: .compact) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                Label("Installeret på PC’en", systemImage: "desktopcomputer").font(.headline)
                Text("\(installed) af \(total) modeller · \(loaded) indlæst")
                    .font(.subheadline.monospacedDigit())
                ProgressView(value: Double(installed), total: Double(total))
                    .tint(palette.isNormal ? palette.actionFill : palette.iris)
                    .accessibilityLabel("Installerede modeller")
                FadedDetailText("Størrelsen viser plads på disken. Behovet for grafikhukommelse afhænger også af samtalens længde og andre åbne programmer.")
            }
        }
    }

    private var catalogLoading: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            FadedDetailText("Henter modeller fra PC’en…")
            ForEach(0..<3, id: \.self) { _ in
                FadedCard(size: .compact) {
                    VStack(alignment: .leading, spacing: FadedSpacing.s) {
                        Capsule().fill(palette.secondary.opacity(0.24)).frame(width: 144, height: 12)
                        Capsule().fill(palette.secondary.opacity(0.16)).frame(width: 84, height: 10)
                        RoundedRectangle(cornerRadius: FadedRadius.small)
                            .fill(palette.secondary.opacity(0.12)).frame(maxWidth: 280).frame(height: 10)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.accessibilityHidden(true)
            }
        }
    }

    private func modelCard(_ model: V2Models.Entry, standard: Bool) -> some View {
        let usable = PCModelSelection.usable(model)
        let chosen = usable && selected == model.id
        let profile = modelProfile(model.id)
        return FadedCard(size: .compact, accent: chosen ? palette.iris : model.loaded && model.available ? palette.green : nil) {
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text(model.label).font(.headline)
                } icon: {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "cpu").foregroundStyle(palette.iris)
                }.accessibilityAddTraits(.isHeader)
                if PCModelSelection.isAdultRoleplayModel(model.id) {
                    FadedBadge(PCModelSelection.adultRoleplayLabel, tone: .info)
                }
                if model.available {
                    FadedBadge(usable ? (model.loaded ? "Indlæst på PC" : "Klar til chat") : "Installeret på PC",
                               tone: usable ? .success : .info)
                } else {
                    FadedBadge("Skal hentes på PC", tone: .warning)
                }
                if let bytes = model.size_bytes, bytes > 0 {
                    FadedDetailText("På disk: \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                } else if !model.available, let profile {
                    FadedDetailText("Ca. \(profile.downloadSize) at hente")
                }
                Button(expandedModels.contains(model.id) ? "Skjul detaljer" : "Om modellen",
                       systemImage: expandedModels.contains(model.id) ? "chevron.up" : "chevron.down") {
                    if !expandedModels.insert(model.id).inserted { expandedModels.remove(model.id) }
                }.frame(minHeight: 44)
                if expandedModels.contains(model.id) {
                    FadedDetailText(profile?.detail ?? modelDetail(model))
                    if !model.available, let profile {
                        FadedDetailText("Hent modellen på PC’en, og opdatér derefter listen.")
                        Text("ollama pull \(profile.tag)")
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    if let profile, let modelCardURL = URL(string: "https://huggingface.co/" + profile.modelCardPath) {
                        Link(destination: modelCardURL) {
                            Label("Læs om modellen", systemImage: "arrow.up.right")
                        }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Læs om \(model.label) på Hugging Face")
                    }
                }
                if standard { Text("Standard på PC’en").font(.caption).foregroundStyle(palette.secondary) }
                if chosen {
                    Label("Foretrukken til PC-chat", systemImage: "checkmark.circle.fill").font(.subheadline)
                }
                if usable && (!chosen || onChoose != nil) {
                    FadedSecondaryButton(onChoose == nil ? "Vælg til chat" : "Brug i chat", icon: "bubble.left") {
                        selected = model.id
                        onChoose?(model)
                    }
                        .disabled(requestID != nil)
                        .accessibilityLabel("Vælg \(model.label) til chat")
                }
            }
        }
    }

    private func modelProfile(_ id: String) -> (tag: String, downloadSize: String, detail: String, modelCardPath: String)? {
        switch id {
        case Qwen35HauhauCS.pcID:
            (Qwen35HauhauCS.tag, "5,63 GB",
             "Qwen3.5-9B-Uncensored · HauhauCS-Aggressive · Q4_K_M. Lokal chat, tekster og agentopgaver. Kan vælges uden at ændre de andre modeller.",
             Qwen35HauhauCS.repository)
        case "qwen35-4b":
            ("qwen3.5:4b", "3,3–4,0 GB",
             "Start her til hverdagschat på RTX 3070. God til spørgsmål, forklaringer og almindelige tekstopgaver.",
             "Qwen/Qwen3.5-4B")
        case "qwen35-9b":
            ("qwen3.5:9b", "6,6–7,6 GB",
             "Til længere forklaringer og opgaver med flere trin. Den har mindre plads til lange samtaler på RTX 3070 end de lettere modeller.",
             "Qwen/Qwen3.5-9B")
        case "qwen25-coder-7b":
            ("qwen2.5-coder:7b", "4,7 GB", "Til kode, fejlfinding og forslag til ændringer. Det er den specialiserede kodemodel.",
             "Qwen/Qwen2.5-Coder-7B-Instruct-GGUF")
        case "dolphin3-8b":
            ("dolphin3:8b", "4,9 GB", "Dolphin 3.0 med Llama 3.1 8B. Til lokal chat, tekst, kode og agentopgaver på PC’en.",
             "dphn/Dolphin3.0-Llama3.1-8B")
        case "qwen25-7b":
            ("qwen2.5:7b", "4,7 GB", "Til hverdagschat, dansk tekst og korte opgaver.",
             "Qwen/Qwen2.5-7B-Instruct")
        case "llama31-8b":
            ("llama3.1:8b", "4,9 GB", "Til idéudvikling, kreativ skrivning og almindelig chat.", "meta-llama/Llama-3.1-8B-Instruct")
        case "moondream-18":
            ("moondream:1.8b", "1,7 GB", "Til at beskrive og analysere billeder på PC’en.", "vikhyatk/moondream2")
        case "qwen3-vl-4b":
            ("qwen3-vl:4b", "3,3 GB", "Læser billeder og skærmtekst for dine agenter på PC’en.", "Qwen/Qwen3-VL-4B-Instruct")
        default: nil
        }
    }

    private func modelDetail(_ model: V2Models.Entry) -> String {
        if !model.available { return "Kontrollér modellens installation på PC’en." }
        if model.supportsImageChat {
            return PCModelSelection.usable(model) ? "Til tekstchat og billedanalyse." : "Brug modellen via Analysér billede i chatten."
        }
        if !PCModelSelection.usable(model) { return "PC’en tilbyder denne model til andre opgaver end tekstchat." }
        if model.capabilities.contains(where: { $0 == "code" || $0 == "coding" }) { return "Til tekstchat og kode." }
        if model.capabilities.contains("long_context") { return "Til tekstchat med længere kontekst." }
        return "Til tekstchat på PC’en."
    }

    private func refresh() async {
        guard let api else { return }
        let id = UUID()
        requestID = id
        notice = nil
        defer { if requestID == id { requestID = nil } }
        do {
            let result = try await api.v2Models()
            try Task.checkCancellation()
            guard requestID == id else { return }
            loadedTargetID = api.queueTargetID
            catalog = result
        } catch is CancellationError {
            return
        } catch {
            AppDiagnostics.record(error)
            guard !Task.isCancelled, requestID == id else { return }
            loadedTargetID = api.queueTargetID
            catalog = nil
            if let failure = error as? V2Failure, case .http(status: 401, code: _, message: _) = failure {
                notice = "PC’en afviste tokenet. Kontrollér forbindelsen i Indstillinger."
            } else if case .http(let status, _, _)? = error as? V2Failure, [404, 405, 501].contains(status) {
                notice = "PC-serveren tilbyder endnu ingen modeloversigt."
            } else {
                notice = pcBusyMessage(error) ?? "PC’ens modeller kunne ikke hentes. Kontrollér forbindelsen, og prøv igen."
            }
        }
    }
}

// Searchable model groups with Alwurts' Model Selector icon pattern.
struct ChatModelOption: Identifiable {
    let source: ChatView.ReplySource
    let modelID: String?
    let title: String

    var id: String { "\(source.rawValue):\(modelID ?? "")" }
    var isAdultRoleplay: Bool { source == .pc && PCModelSelection.isAdultRoleplayModel(modelID) }
    var detail: String? { source == .nvidia ? modelID.flatMap(NvidiaCloud.modelDetail) : nil }

    var providerTitle: String {
        switch source {
        case .anthropic: "Anthropic · Claude"
        case .grok: "xAI · Grok"
        default: source.rawValue
        }
    }

    func matches(_ query: String) -> Bool {
        var terms = [title, providerTitle, source.rawValue, modelID ?? "", detail ?? ""]
        if isAdultRoleplay { terms.append(PCModelSelection.adultRoleplayLabel) }
        let key = terms.joined(separator: " ")
        return query.prefix(120).split(whereSeparator: \.isWhitespace)
            .allSatisfy { key.localizedStandardContains(String($0)) }
    }
}

struct ChatModelSelectionButton: View {
    private enum Setup { case phone, pc, cloud }

    @Environment(\.fadedPalette) private var palette
    @Binding var showing: Bool
    @Binding var effort: ChatEffort
    @State private var query = ""
    @State private var setupAfterDismiss: Setup?
    let location: ChatComputeLocation
    let title: String
    let source: ChatView.ReplySource
    let selectedModelID: String?
    let options: [ChatModelOption]
    let blocked: Bool
    let automatic: Bool
    let pcEntries: [V2Models.Entry]
    let pcScope: String
    let pcHint: String?
    let pcSetupTitle: String
    let onOpen: () -> Void
    let onChoose: (ChatModelOption) -> Void
    let onAuto: () -> Void
    let onPhoneSetup: () -> Void
    let onPCSetup: (() -> Void)?
    let onCloudSetup: () -> Void

    // The cloud route has a fallback provider even before a user picks a
    // model. Display a provider only for an exact match in the active catalog.
    private var selectedOption: ChatModelOption? {
        options.first { $0.source == source && $0.modelID == selectedModelID }
    }

    private var heading: String {
        if location == .cloud { return selectedOption?.providerTitle ?? location.rawValue }
        return automatic ? location.rawValue + " · Auto" : location.rawValue
    }

    private var modelName: String {
        selectedOption?.title ?? (automatic ? "Automatisk valg" : title)
    }

    var body: some View {
        Button {
            onOpen()
            showing = true
        } label: {
            HStack(spacing: FadedSpacing.xs) {
                Image(systemName: palette.theme == .faded ? "sparkles" : (automatic ? "brain.head.profile" : source.icon))
                    .foregroundStyle(palette.theme == .faded ? palette.cyan : palette.text)
                VStack(alignment: .leading, spacing: 1) {
                    if palette.theme != .faded || location == .cloud && selectedOption != nil {
                        Text(heading).font(.caption2.weight(.medium)).foregroundStyle(palette.secondary)
                    }
                    Text(modelName).truncationMode(.middle)
                }
                .lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.caption.bold())
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityLabel("Model og svarniveau")
        .accessibilityValue(heading + " · " + modelName + " · Svarniveau " + ChatResponseDepthButton.choiceTitle(effort))
        .accessibilityHint("Åbn for at se eller ændre valget til næste besked.")
        .onChange(of: showing) { if showing { query = "" } }
        .sheet(isPresented: $showing, onDismiss: finishSetup) { selectionSheet }
    }

    private var selectionSheet: some View {
        let results = options.filter { $0.matches(query) }
        return NavigationStack {
            List {
                if query.isEmpty { currentSelection }
                if location != .cloud && query.isEmpty {
                    Button {
                        onAuto()
                        showing = false
                    } label: {
                        HStack {
                            Label("Auto", systemImage: "brain.head.profile")
                            Spacer()
                            if automatic { Image(systemName: "checkmark") }
                        }
                    }
                    .accessibilityAddTraits(automatic ? .isSelected : [])
                    .listRowBackground(palette.card)
                }
                if location == .pc, let pcHint { FadedDetailText(pcHint).listRowBackground(palette.card) }
                if results.isEmpty {
                    if !query.isEmpty {
                        Button("Ingen modeller matcher · Ryd søgning") { query = "" }
                    } else if location == .cloud {
                        Text("Tilføj en cloudtjeneste for at vælge en model.").foregroundStyle(palette.secondary)
                    } else if location == .phone {
                        Text("Der er ingen lokale chatmodeller klar på iPhone.").foregroundStyle(palette.secondary)
                    }
                }
                ForEach(ChatView.ReplySource.allCases, id: \.self) { provider in
                    let rows = results.filter { $0.source == provider }
                    if let first = rows.first {
                        Section(location == .cloud ? first.providerTitle : "Klar på " + location.rawValue) {
                            if provider == .pc {
                                OllamaRows(entries: pcEntries.filter { entry in rows.contains { $0.modelID == entry.id } },
                                           scope: pcScope, selected: automatic ? nil : selectedModelID) { entry in
                                    guard let row = rows.first(where: { $0.modelID == entry.id }) else { return }
                                    onChoose(row)
                                    showing = false
                                }.disabled(blocked)
                            } else {
                                ForEach(rows) { row in optionRow(row) }
                            }
                        }
                    }
                }
                if query.isEmpty {
                    if location == .cloud, !options.isEmpty {
                        Text("Den valgte udbyder modtager din næste besked og relevant samtalehistorik, når du sender.")
                            .font(.footnote).foregroundStyle(palette.secondary)
                    }
                    setupAction
                }
            }
            .scrollContentBackground(.hidden)
            .foregroundStyle(palette.text)
            .background { FadedBackground() }
            .navigationTitle(location.rawValue + " · Modeller")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: location == .cloud ? "Søg udbyder eller model" : "Søg modeller")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { showing = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var currentSelection: some View {
        Section {
            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                Label(heading, systemImage: automatic ? "brain.head.profile" : source.icon)
                    .font(.subheadline.weight(.medium)).foregroundStyle(palette.secondary)
                Text(modelName).font(.headline)
                if let id = selectedOption?.modelID, !id.isEmpty, id != modelName {
                    Text(verbatim: id).font(.caption.monospaced()).foregroundStyle(palette.secondary)
                        .textSelection(.enabled)
                }
                if automatic, selectedOption != nil {
                    FadedDetailText("Auto kan vælge en anden model, når du ændrer beskeden.")
                }
            }
            .lineLimit(nil)
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                Text("Svarniveau").font(.subheadline.weight(.semibold))
                // Samme dybdeknap som i composeren og værktøjspanelet: ét
                // navnesæt (Øko/Auto/Dyb), samme ChatEffort-binding, og en
                // gemt værdi uden for de tre vises ærligt med sit eget navn.
                ChatResponseDepthButton(effort: $effort).disabled(blocked)
                FadedDetailText(effort.hint)
            }
            .lineLimit(nil)
        } header: {
            Text("Næste besked")
        } footer: {
            Text("Svarniveauet ændrer ikke dine tilladelser til værktøjer.").foregroundStyle(palette.secondary)
        }.listRowBackground(palette.card)
    }

    private func optionRow(_ row: ChatModelOption) -> some View {
        let selected = !automatic && row.source == source && row.modelID == selectedModelID
        return Button {
            onChoose(row)
            showing = false
        } label: {
            HStack(spacing: FadedSpacing.m) {
                Image(systemName: row.source.icon).foregroundStyle(palette.cyan)
                VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                    Text(row.title).font(FadedTypography.action)
                    if let detail = row.detail { FadedDetailText(detail) }
                    if row.isAdultRoleplay { FadedBadge(PCModelSelection.adultRoleplayLabel, tone: .info) }
                }
                Spacer()
                if selected { Image(systemName: "checkmark") }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .listRowBackground(palette.card)
    }

    @ViewBuilder private var setupAction: some View {
        switch location {
        case .phone:
            setupButton("Administrer iPhone-modeller", icon: "iphone", target: .phone)
        case .pc:
            if onPCSetup != nil { setupButton(pcSetupTitle, icon: "desktopcomputer", target: .pc) }
        case .cloud:
            setupButton("Administrer tjenester", icon: "key", target: .cloud)
        }
    }

    private func setupButton(_ label: String, icon: String, target: Setup) -> some View {
        Button(label, systemImage: icon) {
            setupAfterDismiss = target
            showing = false
        }.frame(minHeight: 44).listRowBackground(palette.card)
    }

    private func finishSetup() {
        guard let setupAfterDismiss else { return }
        self.setupAfterDismiss = nil
        switch setupAfterDismiss {
        case .phone: onPhoneSetup()
        case .pc: onPCSetup?()
        case .cloud: onCloudSetup()
        }
    }
}

extension LiveAPI {
    func pairedChatCatalog() async throws -> V2Models {
        do { return try await moduleJSON("ollama-models", timeout: 35) }
        catch APIError.http(404, _) { return try await v2Models() }
    }
}

struct OllamaRows: View {
    let entries: [V2Models.Entry]
    let scope: String
    let selected: String?
    var rememberRecent = true
    let choose: (V2Models.Entry) -> Void
    @Environment(\.fadedPalette) private var palette
    @State private var favorites = [String]()
    @State private var recent = [String]()
    private var key: String { "ollama.choices." + scope }
    private func rank(_ id: String) -> Int {
        (favorites.contains(id) ? 0 : 10) + (recent.firstIndex(of: id) ?? 6)
    }
    var body: some View {
        ForEach(entries.sorted { rank($0.id) < rank($1.id) }) { entry in
            HStack {
                Button {
                    if rememberRecent {
                        recent = Array(([entry.id] + recent.filter { $0 != entry.id }).prefix(5))
                        UserDefaults.standard.set(recent, forKey: key + ".recent")
                    }
                    choose(entry)
                } label: {
                    HStack {
                        Image(systemName: selected == entry.id ? "checkmark.circle.fill" : "cpu")
                            .foregroundStyle(palette.cyan)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.label).font(.headline).foregroundStyle(palette.text)
                            Text(details(entry)).font(.caption).foregroundStyle(palette.secondary)
                        }
                        Spacer()
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button {
                    if favorites.contains(entry.id) { favorites.removeAll { $0 == entry.id } }
                    else { favorites.append(entry.id) }
                    UserDefaults.standard.set(favorites, forKey: key + ".favorites")
                } label: {
                    Image(systemName: favorites.contains(entry.id) ? "star.fill" : "star")
                        .foregroundStyle(palette.cyan).frame(width: 44, height: 44)
                }.buttonStyle(.borderless)
                    .accessibilityLabel(favorites.contains(entry.id) ? "Fjern fra favoritter" : "Tilføj til favoritter")
            }.listRowBackground(palette.card)
        }.onAppear {
            favorites = UserDefaults.standard.stringArray(forKey: key + ".favorites") ?? []
            recent = UserDefaults.standard.stringArray(forKey: key + ".recent") ?? []
        }
    }
    private func details(_ entry: V2Models.Entry) -> String {
        var labels = ["Tekst"]
        if let size = entry.size_bytes, size > 0 { labels.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        if entry.capabilities.contains("vision") { labels.append("Billedsyn") }
        if entry.capabilities.contains("tools") { labels.append("Værktøjer") }
        if PCModelSelection.isAdultRoleplayModel(entry.id) { labels.append(PCModelSelection.adultRoleplayLabel) }
        if entry.loaded { labels.append("Indlæst") }
        if recent.contains(entry.id) { labels.append("Senest valgt") }
        return labels.joined(separator: " · ")
    }
}

struct LumiPCChoices: View {
    let api: LiveAPI
    let selected: String?
    let isPrivate: Bool
    let choose: (V2Models.Entry?) -> Void
    @State private var entries = [V2Models.Entry]()
    @State private var error = false
    @State private var loading = true
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Button(isPrivate ? "Brug iPhone" : "Brug PC’ens standardmodel") { choose(nil); dismiss() }
                if loading { ProgressView("Henter modeller…") }
                else if error { Button("PC svarer ikke · Prøv igen") { Task { await refresh() } } }
                else if entries.isEmpty { Text("Ingen lokale chatmodeller fundet.") }
                else {
                    Section {
                        OllamaRows(entries: entries, scope: api.queueTargetID, selected: selected, rememberRecent: !isPrivate) { entry in
                            choose(entry)
                            dismiss()
                        }
                    } header: { Text("Lumi · PC") }
                    footer: { Text(isPrivate ? "Vælger du PC, sendes nye tekstbeskeder til din parrede PC. Tidligere beskeder bliver på iPhone." : "Valget gælder kun Lumi.") }
                }
            }.navigationTitle("Vælg model").task(id: api.queueTargetID) { await refresh() }
             .refreshable { await refresh() }
        }
    }
    @MainActor private func refresh() async {
        loading = true
        error = false
        defer { loading = false }
        do {
            let catalog = try await api.pairedChatCatalog()
            try Task.checkCancellation()
            entries = PCModelSelection.installed(in: catalog).filter(PCModelSelection.usable)
        } catch { self.error = true }
    }
}
