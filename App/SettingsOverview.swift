import SwiftUI

struct SettingsOverview<Destination: View>: View {
    private enum PhoneShortcut: String, CaseIterable, Identifiable {
        case storage, models, voices, connections, cloud

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .storage: "internaldrive"
            case .models: "cpu"
            case .voices: "waveform"
            case .connections: "globe"
            case .cloud: "key"
            }
        }
        var detail: String {
            switch self {
            case .storage: "Filer, noter og agenthukommelse"
            case .models: "Hent eller fjern lokale modeller"
            case .voices: "Vælg eller opret en stemme"
            case .connections: "Brug nettet og dine konti uden PC"
            case .cloud: "Tilføj og administrer dine cloudtjenester"
            }
        }
        var keywords: String {
            switch self {
            case .storage: "lagring plads hukommelse gemte kilder data"
            case .models: "lokale modeller download offline AI GGUF Core ML Dolphin FLUX lagerplads"
            case .voices: "lyd tale dansk oplæsning stemmeoptagelse download egne stemmer"
            case .connections: "forbindelse netværk mobil data web mail kalender"
            case .cloud: "cloud api nøgler openai chatgpt anthropic claude nvidia grok openrouter composio"
            }
        }
    }

    let category: (Home.SettingsCategory) -> Destination
    let api: LiveAPI?
    @Environment(\.fadedPalette) private var palette
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var presentedShortcut: PhoneShortcut?
    @ObservedObject private var voice = AgentVoiceDownload.shared

    var body: some View {
        let matchingShortcuts = PhoneShortcut.allCases.filter { matchesText(shortcutSearchText($0)) }
        let matchingCategories = Home.SettingsCategory.allCases.filter(matches)
        let resultCount = matchingShortcuts.count + matchingCategories.count
        let searching = !searchWords.isEmpty

        VStack(alignment: .leading, spacing: FadedSpacing.section) {
            searchField
            if !searching {
                Text("Tilpas din iPhone, dine modeller og forbindelsen til din PC.")
                    .font(.subheadline).foregroundStyle(palette.secondary)
            }
            if resultCount == 0 {
                FadedEmptyState(icon: "magnifyingglass", title: "Ingen indstillinger fundet",
                                detail: "Prøv et andet ord, fx stemmer, modeller eller tema.",
                                actionTitle: "Ryd søgning", action: clearSearch)
            } else if searching {
                FadedSectionLabel(resultCount == 1 ? "1 resultat" : "\(resultCount) resultater")
            }
            if !matchingShortcuts.isEmpty { phoneShortcuts(matchingShortcuts, showTitle: !searching) }
            if !matchingCategories.isEmpty {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    if !searching { FadedSectionLabel("Alle indstillinger") }
                    ForEach(matchingCategories, id: \.self) { category($0) }
                }
            }
        }
        .sheet(item: $presentedShortcut) { shortcut in
            switch shortcut {
            case .storage: PhoneStorageView()
            case .models: PhoneModelsView()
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
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(palette.secondary).accessibilityHidden(true)
            TextField("Søg i indstillinger", text: $query,
                      prompt: Text("Søg i indstillinger").foregroundStyle(palette.secondary))
                .textFieldStyle(.plain).foregroundStyle(palette.text)
                .focused($searchFocused).submitLabel(.search)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { searchFocused = false }
                .accessibilityLabel("Søg i indstillinger")
            if !query.isEmpty {
                Button("Ryd søgning", systemImage: "xmark.circle.fill", action: clearSearch)
                    .labelStyle(.iconOnly).buttonStyle(.plain)
                    .foregroundStyle(palette.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
        }
        .padding(.leading, 16).padding(.trailing, query.isEmpty ? 16 : 4)
        .frame(minHeight: 54)
        .fadedGlassSurface(radius: FadedRadius.card, border: searchFocused ? palette.cyan : palette.border)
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
                            HStack(spacing: FadedSpacing.m) {
                                Image(systemName: shortcut.icon)
                                    .foregroundStyle(palette.isDark ? palette.cyan : palette.text)
                                    .frame(width: 32, height: 32)
                                    .background(palette.raised, in: .rect(cornerRadius: 10))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(shortcutTitle(shortcut)).font(FadedTypography.action).foregroundStyle(palette.text)
                                    Text(shortcut.detail).font(.footnote).foregroundStyle(palette.secondary)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.secondary).accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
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
        case .voices: voice.installed ? "Dine stemmer" : "Hent danske stemmer"
        case .connections: "Netværktøjer"
        case .cloud: "API-nøgler"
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
    @State private var showVoiceCreation = false
    var body: some View {
        Form {
            Section { Text("Vælg standardstemmen til chatten. Hver agent kan fortsat have sin egen stemme valgt på profilen.") }
            AgentVoicePackSection(selected: selected, previewing: speech.playing || speech.loading ? preview : nil,
                choose: { selected = $0; voiceBot = "" }, preview: { voice in
                    if preview == voice.id && (speech.playing || speech.loading) { speech.stop(); preview = nil }
                    else { preview = voice.id; speech.playDownloaded(text: "Hej! Jeg er en af dine danske stemmer. Hvad har du lyst til i dag?", voice: voice, agentID: nil, rate: 1) }
                }, stop: { speech.stop(); preview = nil }, createVoice: { showVoiceCreation = true })
            if let notice = speech.notice { Text(notice) }
        }.scrollContentBackground(.hidden).background { FadedBackground() }
            .navigationTitle("Stemmer på telefonen").onDisappear { speech.stop() }
            .sheet(isPresented: $showVoiceCreation, onDismiss: { ClonedVoiceManager.shared.refresh() }) {
                VoiceCloneCreationView()
            }
    }
}
