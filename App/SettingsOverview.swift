import SwiftUI
import CastBrowserFeature

private struct HomeThemeChooser: View {
    @AppStorage(AppStorageKeys.appearanceTheme) private var theme = FadedTheme.faded
    @AppStorage(AppStorageKeys.appearanceMode) private var mode = FadedAppearance.system
    @AppStorage("fadedai.mascot.status.v1") private var figure = "youngYN"
    @State private var tryBubble = false
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            FadedSectionLabel("Udseende")
            Picker("Udseende", selection: $mode) {
                Text("Normal").tag(FadedAppearance.normal)
                Text("System").tag(FadedAppearance.system)
                Text("Light").tag(FadedAppearance.light)
                Text("Dark").tag(FadedAppearance.dark)
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)
            .accessibilityHint("System følger din iPhones udseende.")
            HStack {
                Label("Figur i statusboblen", systemImage: "person.crop.circle")
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 4)
                Picker("Figur i statusboblen", selection: $figure) {
                    statusFigureOptions
                }
                .labelsHidden().pickerStyle(.menu)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .contain)
            Button { tryBubble = true } label: {
                Label("Prøv statusboblen", systemImage: "play.circle")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .sheet(isPresented: $tryBubble) { StatusBubblePreview(saved: $figure) }
            if mode == .dark || mode == .system {
                Text("Tema i mørk tilstand").font(.subheadline.weight(.semibold))
                HStack(spacing: FadedSpacing.m) {
                    sample(.faded, "Muse")
                    sample(.oled, "OLED Sort")
                }
            }
        }
    }

    private func sample(_ choice: FadedTheme, _ name: String) -> some View {
        let active = (theme == .day ? .faded : theme) == choice
        let preview = FadedPalette(theme: choice)
        let board = choice == .faded && !opaque && contrast != .increased
        let ink = preview.text
        let shape = RoundedRectangle(cornerRadius: FadedRadius.medium)
        return Button {
            theme = choice
        } label: {
            VStack(spacing: 7) {
                VStack(alignment: .leading, spacing: 8) {
                    Capsule().fill(ink.opacity(0.38)).frame(width: 30, height: 6)
                    ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 7).fill(ink.opacity(0.15)).frame(height: 17)
                    }
                    Capsule().fill(board ? FadedBoardTheme.accent : preview.lime).frame(width: 32, height: 9)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }.padding(12)
                    .background {
                        if board {
                            shape.fill(FadedBoardTheme.screenGradient)
                        } else {
                            shape.fill(preview.background)
                        }
                    }
                    .overlay { shape.strokeBorder(active ? palette.lime : palette.border, lineWidth: active ? 2 : 1) }
                    .overlay(alignment: .topTrailing) {
                        if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(ink).padding(6).accessibilityHidden(true) }
                    }
                Text(name).font(.subheadline.weight(.medium))
            }
        }.buttonStyle(.plain)
            .accessibilityLabel("Mørkt tema, \(name)")
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct SettingsOverview<Destination: View>: View {
    private enum PhoneShortcut: String, CaseIterable, Identifiable {
        case storage, models, voices, connections, cloud, backgroundWork

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .storage: "internaldrive"
            case .models: "cpu"
            case .voices: "waveform"
            case .connections: "globe"
            case .cloud: "key"
            case .backgroundWork: "rectangle.on.rectangle"
            }
        }
        var detail: String {
            switch self {
            case .storage: "Filer, noter og agenthukommelse"
            case .models: "Modelroller, lokal læring og hentede modeller"
            case .voices: "Vælg eller opret en stemme"
            case .connections: "Brug nettet og dine konti uden PC"
            case .cloud: "Tilføj og administrer dine cloudtjenester"
            case .backgroundWork: "Chromecast, låseskærm og Dynamic Island"
            }
        }
        var keywords: String {
            switch self {
            case .storage: "lagring plads hukommelse gemte kilder data"
            case .models: "modelcenter roller automatisk auto chat opgaver statistik læring lokale modeller hent fjern slet download offline AI GGUF Core ML Dolphin FLUX lagerplads"
            case .voices: "lyd tale dansk engelsk oplæsning stemmeoptagelse download egne stemmer stemmecenter supertonic plapre phonon pocket tts"
            case .connections: "forbindelse netværk mobil data web mail kalender"
            case .cloud: "cloud api nøgler openai chatgpt anthropic claude nvidia grok openrouter composio"
            case .backgroundWork: "baggrund lås film cast batteri data strøm wi-fi klip lyd liveaktiviteter"
            }
        }
    }

    let category: (Home.SettingsCategory) -> Destination
    let api: LiveAPI?
    let openNavigation: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @Environment(\.fadedPalette) private var palette
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var presentedShortcut: PhoneShortcut?
    @ObservedObject private var voice = AgentVoiceDownload.shared

    var body: some View {
        let matchingShortcuts = PhoneShortcut.allCases.filter { matchesText(shortcutSearchText($0)) }
        let matchingCategories = Home.SettingsCategory.allCases.filter(matches)
        let navigationMatch = matchesText("Navigation hjul faner fastgør bundmenu genveje skjul vis bundbjælke hjem")
        let resultCount = matchingShortcuts.count + matchingCategories.count + (navigationMatch ? 1 : 0)
            + (matchesText("Figur i statusboblen prøv animationer maskot Young YN Twists-manden Hestehale Space buns udseende tema") ? 1 : 0)
        let searching = !searchWords.isEmpty

        VStack(alignment: .leading, spacing: FadedSpacing.section) {
            if !searching && !searchFocused {
                MuseIllustratedHeader("System", pose: .network)
            }
            searchField
            if !searching || matchesText("Figur i statusboblen prøv animationer maskot Young YN Twists-manden Hestehale Space buns udseende tema") {
                HomeThemeChooser()
            }
            if resultCount == 0 {
                FadedEmptyState(icon: "magnifyingglass", title: "Ingen indstillinger fundet",
                                detail: "Prøv et andet ord, fx stemmer, modeller eller tema.",
                                actionTitle: "Ryd søgning", action: clearSearch)
                    .transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
            } else if searching {
                FadedSectionLabel(resultCount == 1 ? "1 resultat" : "\(resultCount) resultater")
            }
            if navigationMatch {
                Button(action: openNavigation) {
                    FadedCard(size: .compact) {
                        FadedNavigationRow(title: "Navigation og genveje", detail: "Tilpas hjulet, eller vis og skjul bundbjælken", icon: "rectangle.bottomthird.inset.filled")
                    }
                }.buttonStyle(.plain)
            }
            if !matchingShortcuts.isEmpty { phoneShortcuts(matchingShortcuts, showTitle: !searching) }
            if !matchingCategories.isEmpty {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    if !searching { FadedSectionLabel("Alle indstillinger") }
                    ForEach(matchingCategories, id: \.self) { category($0) }
                }
            }
        }
        .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: resultCount == 0)
        .sheet(item: $presentedShortcut) { shortcut in
            switch shortcut {
            case .backgroundWork: FadedBackgroundSettings()
            case .storage: PhoneStorageView()
            case .models: PhoneModelsView(pcAPI: api)
            case .voices:
                NavigationStack {
                    SettingsDownloadedVoices()
                        .toolbar { Button("Færdig") { presentedShortcut = nil } }
                }
            case .connections: AgentPhoneConnections(api: api)
            case .cloud:
                NavigationStack {
                    MobileCloudConnections(api: api)
                        .toolbar { Button("Færdig") { presentedShortcut = nil } }
                }
            }
        }
    }

    private var searchField: some View {
        FadedSearchField(title: "Søg i indstillinger", query: $query, focus: $searchFocused, clear: clearSearch)
    }

    private func phoneShortcuts(_ shortcuts: [PhoneShortcut], showTitle: Bool) -> some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            if showTitle { FadedSectionLabel("På din iPhone") }
            FadedCard {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(shortcuts) { shortcut in
                        if shortcut != shortcuts.first { Divider().overlay(palette.border).accessibilityHidden(true) }
                        Button {
                            searchFocused = false
                            presentedShortcut = shortcut
                        } label: {
                            FadedNavigationRow(title: shortcutTitle(shortcut), detail: shortcut.detail, icon: shortcut.icon)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func shortcutTitle(_ shortcut: PhoneShortcut) -> String {
        switch shortcut {
        case .storage: "Lagerplads"
        case .models: "iPhone AI"
        case .voices: voice.installedVoiceCount > 0 ? "Dine stemmer" : "Hent stemmer på iPhone"
        case .connections: "Forbindelser"
        case .cloud: "API-nøgler"
        case .backgroundWork: "Baggrund og låseskærm"
        }
    }

    private func shortcutSearchText(_ shortcut: PhoneShortcut) -> String {
        "iPhone telefon " + shortcutTitle(shortcut) + " " + shortcut.detail + " " + shortcut.keywords
    }

    private func clearSearch() {
        query = ""
        searchFocused = true
    }

    private var searchWords: [Substring] {
        query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "da"))
            .split(whereSeparator: \.isWhitespace)
    }

    private func matches(_ item: Home.SettingsCategory) -> Bool {
        matchesText(item.rawValue + " " + item.detail + " " + item.searchKeywords)
    }
    private func matchesText(_ source: String) -> Bool {
        let text = source.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "da"))
        return searchWords.allSatisfy { text.contains($0) }
    }
}

struct SettingsDownloadedVoices: View {
    @AppStorage(AppStorageKeys.chatVoiceIdentifier) private var selected = ""
    @AppStorage(AppStorageKeys.chatVoiceBot) private var voiceBot = ""
    @StateObject private var speech = ChristelPlayer()
    @State private var preview: String?
    @State private var sampleLanguage = "da-DK"
    @State private var showVoiceCreation = false
    var body: some View {
        Form {
            Section { Text("Vælg standardstemmen til chatten. Hver agent kan fortsat have sin egen stemme valgt på profilen.") }
            Picker("Prøvesprog", selection: $sampleLanguage) {
                Text("Dansk").tag("da-DK")
                Text("Engelsk (USA)").tag("en-US")
            }.pickerStyle(.segmented).onChange(of: sampleLanguage) { _, _ in speech.stop(); preview = nil }
            AgentVoicePackSection(selected: selected, previewing: speech.playing || speech.loading ? preview : nil,
                choose: { selected = $0; voiceBot = "" }, preview: { voice in
                    if preview == voice.id && (speech.playing || speech.loading) { speech.stop(); preview = nil }
                    else { preview = voice.id; speech.playDownloaded(text: LocalSpeechVoice.previewSentence(language: sampleLanguage), voice: voice, agentID: nil, language: sampleLanguage, rate: 1) }
                }, stop: { speech.stop(); preview = nil }, createVoice: { showVoiceCreation = true }, language: sampleLanguage)
            if let notice = speech.notice { Text(notice) }
        }.scrollContentBackground(.hidden).background { FadedBackground() }
            .navigationTitle("Stemmer på telefonen").onDisappear { speech.stop() }
            .sheet(isPresented: $showVoiceCreation, onDismiss: { ClonedVoiceManager.shared.refresh() }) {
                VoiceCloneCreationView()
            }
    }
}

@MainActor private struct FadedBackgroundSettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("faded.bg.film") private var film = true
    @AppStorage("faded.bg.clips") private var clips = true
    @AppStorage("faded.bg.mix") private var mix = true
    @AppStorage("faded.bg.wifiOnly") private var wifiOnly = true
    @AppStorage("faded.bg.respectLowPower") private var lowPower = false
    @AppStorage(AppStorageKeys.liveActivityEnabled) private var live = true
    @AppStorage("faded.cast.showTitle") private var title = false

    var body: some View {
        NavigationStack {
            List {
                Section("Film via iPhone") {
                    Toggle("Tillad baggrundstilstand", isOn: $film)
                    Toggle("Brug kun Wi-Fi til videresendelse", isOn: $wifiOnly)
                    Text("Vælg Via iPhone i Film → Videoer. Når filmen spiller, tryk på Start baggrundstilstand under TV. Bliv på samme Wi-Fi som Chromecast. Dataindstillingen gælder fra næste film.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Ekstra tid til at blive færdig") {
                    Toggle("Gem klip og montager", isOn: $clips)
                    Toggle("Lav lydmix", isOn: $mix)
                    Toggle("Undgå nye baggrundsopgaver i energisparefunktion", isOn: $lowPower)
                    Text("Fra iOS 26 kan FadedAI bede om tid til den enkelte opgave. iOS kan afvise eller afbryde den. Det kan bruge ekstra strøm.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Dynamic Island og låseskærm") {
                    Toggle("Vis liveaktivitet fra FadedAI", isOn: $live)
                    Toggle("Vis filmens titel", isOn: $title).disabled(!live)
                    Text("Titlen kan ses af andre på låseskærmen. Slår du liveaktivitet fra, kan iOS stadig vise sine egne igangværende overførsler.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden).background { FadedBackground() }
            .navigationTitle("Baggrund og låseskærm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Færdig") { dismiss() } }
            .onChange(of: film) { _, value in if !value { FadedBackgroundWork.disable(.film) } }
            .onChange(of: clips) { _, value in
                if !value { FadedBackgroundWork.disable(.montage); FadedBackgroundWork.disable(.clip) }
            }
            .onChange(of: mix) { _, value in if !value { FadedBackgroundWork.disable(.mix) } }
            .onChange(of: title) { _, _ in CastLibraryBridge.refreshVisibility() }
        }
    }
}

private struct StatusBubblePreview: View {
    @Binding var saved: String
    @State private var figure: String
    @State private var tone = FadedStatusBubble.Tone.working
    @State private var replay = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false

    init(saved: Binding<String>) {
        self._saved = saved
        self._figure = State(initialValue: saved.wrappedValue)
    }

    private var note: String {
        if reduceMotion || calm { return "Bevægelse er slået fra. Du ser et stillbillede." }
        if figure == "youngYN" {
            switch tone {
            case .working, .ready, .waiting: return "Young YNs originale animation."
            default: return "Young YN med et statussymbol."
            }
        }
        guard let state = tone.mascotState else { return "Figuren venter i ro." }
        if FadedMascotFigure.clipURL(figure, state: state) == nil {
            return "Her bruges figurens portræt og et statussymbol, da klippet mangler."
        }
        return "Figurens originale animation."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.m) {
                    Text(note).font(.footnote).foregroundStyle(palette.secondary)
                    Picker("Figur", selection: $figure) {
                        statusFigureOptions
                    }
                    .pickerStyle(.menu)
                    .frame(minHeight: 44)
                    FadedSectionLabel("Vælg en tilstand")
                    VStack(spacing: 0) {
                        ForEach(FadedStatusBubble.Tone.allCases, id: \.self) { state in
                            Button {
                                tone = state
                                replay += 1
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: state.icon)
                                        .frame(width: 26).foregroundStyle(state.tint(in: palette))
                                        .accessibilityHidden(true)
                                    Text(state.previewTitle).foregroundStyle(palette.text)
                                    Spacer()
                                    if state == tone {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(palette.iris).accessibilityHidden(true)
                                    }
                                }
                                .padding(.horizontal, 12).frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(state == tone ? .isSelected : [])
                            .accessibilityHint("Afprøv i boblen uden at starte en opgave.")
                            if state != .offline { Divider().padding(.leading, 50) }
                        }
                    }
                    .fadedGlassSurface(radius: 18)
                    Text("Tryk igen for at afspille forfra. Prøven starter ingen opgaver og ændrer ikke dine bots.")
                        .font(.footnote).foregroundStyle(palette.secondary)
                }
                .padding(FadedSpacing.edge)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                FadedStatusBubble(status: tone.previewTitle, tone: tone, previewFigure: figure)
                    .id(replay)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(palette.card)
            }
            .musePageSurface()
            .navigationTitle("Prøv statusboblen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Brug figur") {
                        saved = figure
                        dismiss()
                    }
                    .disabled(saved == figure)
                }
            }
        }
    }
}

@MainActor @ViewBuilder private var statusFigureOptions: some View {
    Text("Young YN").tag("youngYN")
    Text("Twists-manden").tag("twists-mand")
    Text("Hestehale-damen").tag("hestehale-dame")
    Text("Space buns-damen").tag("space-buns-dame")
}

private extension FadedStatusBubble.Tone {
    var previewTitle: String {
        switch self {
        case .working: "Arbejder…"
        case .ready: "Færdig"
        case .waiting: "Venter"
        case .offline: "PC offline"
        case .music: "Spiller musik"
        case .film: "Film afspilles"
        case .arcade: "Arkade"
        case .pc: "PC’en arbejder"
        }
    }
}
