import SwiftUI
import CastBrowserFeature

private struct HomeThemeChooser: View {
    @AppStorage(AppStorageKeys.appearanceTheme) private var theme = FadedTheme.faded
    @AppStorage(AppStorageKeys.appearanceMode) private var mode = FadedAppearance.system
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FadedSectionLabel("Udseende")
            HStack(spacing: 10) {
                sample(.faded, "Blå røg", [.indigo, .blue, Color(red: 0.04, green: 0.10, blue: 0.20)])
                sample(.day, "Lys", [Color(red: 1, green: 0.97, blue: 0.91), Color(red: 0.92, green: 0.88, blue: 0.81)])
                sample(.oled, "Mørk", [.black, .black])
            }
            Toggle("Følg systemets udseende", isOn: Binding(get: { mode == .system }, set: {
                mode = $0 ? .system : (palette.isDark ? .dark : .light)
            })).tint(palette.iris).frame(minHeight: 44)
        }
    }

    private func sample(_ choice: FadedTheme, _ name: String, _ colors: [Color]) -> some View {
        let active = palette.theme == choice
        let ink = choice == .day ? Color.black : Color.white
        return Button {
            if choice != .day { theme = choice }
            mode = choice == .day ? .light : .dark
        } label: {
            VStack(spacing: 7) {
                VStack(alignment: .leading, spacing: 8) {
                    Capsule().fill(ink.opacity(0.38)).frame(width: 30, height: 6)
                    ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 7).fill(ink.opacity(0.15)).frame(height: 17)
                    }
                    Capsule().fill(Color(red: 0.78, green: 0.70, blue: 1)).frame(width: 32, height: 9)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }.padding(12)
                    .background(LinearGradient(colors: colors, startPoint: .topTrailing, endPoint: .bottomLeading), in: RoundedRectangle(cornerRadius: 18))
                    .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(active ? palette.cyan : palette.border, lineWidth: active ? 2 : 1) }
                    .overlay(alignment: .topTrailing) {
                        if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(ink).padding(6) }
                    }
                Text(name).font(.subheadline.weight(.medium))
            }
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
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
        let searching = !searchWords.isEmpty

        VStack(alignment: .leading, spacing: FadedSpacing.section) {
            searchField
            if !searching {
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
