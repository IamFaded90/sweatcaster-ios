import SwiftUI
import UIKit
import CastBrowserFeature

/// Only illustration regions of the approved board. Never display the reference
/// device status, controls, account list, selected checkmark or usage numbers.
private enum SettingsPicture: Int, CaseIterable {
    case normal, dark, light, wheel, motion, models, connections, privacy, voice
    private var frame: CGRect {
        switch self {
        case .normal: CGRect(x: 79, y: 297, width: 102, height: 95)
        case .dark: CGRect(x: 219, y: 298, width: 102, height: 58)
        case .light: CGRect(x: 358, y: 299, width: 102, height: 91)
        case .wheel: CGRect(x: 56, y: 482, width: 170, height: 77)
        case .motion: CGRect(x: 57, y: 579, width: 161, height: 59)
        case .models: CGRect(x: 55, y: 659, width: 195, height: 80)
        case .connections: CGRect(x: 275, y: 660, width: 195, height: 79)
        case .privacy: CGRect(x: 54, y: 786, width: 196, height: 80)
        case .voice: CGRect(x: 275, y: 785, width: 192, height: 80)
        }
    }

    private static let tiles: [Int: UIImage] = {
        guard let url = Bundle.main.url(forResource: "muse-options", withExtension: "png", subdirectory: "Mascots"),
              let art = UIImage(contentsOfFile: url.path)?.cgImage,
              art.width == 1536, art.height == 1024 else { return [:] }
        var result: [Int: UIImage] = [:]
        for item in Self.allCases {
            if let crop = art.cropping(to: item.frame) {
                result[item.rawValue] = UIImage(cgImage: crop, scale: 2, orientation: .up)
            }
        }
        return result
    }()
    var image: Image? { Self.tiles[rawValue].map { Image(uiImage: $0) } }
}

private struct HomeThemeChooser: View {
    var expandForSearch = false
    var showNavigation = false
    var wheelItems: [FadedWheelItem] = []
    var openNavigation: () -> Void = {}
    @AppStorage("fadedai.navigation.pinned-tabs") private var pins = "[]"
    @AppStorage("fadedai.navigation.layout") private var layout = NavigationWheelLoop.Layout.original
    @AppStorage("fadedai.navigation.layouts.v1") private var custom = "{}"
    @AppStorage("fadedai.navigation.fixed.v1") private var fixed = false
    private var routes: [FadedWheelItem] {
        let ids = wheelItems.map(\.id)
        let home = Home.Space.brain.rawValue
        let selected = (try? JSONDecoder().decode([String].self, from: Data(pins.utf8))) ?? []
        let saved = (try? JSONDecoder().decode([String: [String]].self, from: Data(custom.utf8))) ?? [:]
        let visible = layout.visible(ids, pinned: selected, home: home, selected: home, custom: saved[layout.id])
        let order = fixed ? NavigationWheelLoop.fixedRoutes(available: ids, pinned: selected, home: home)
                          : NavigationWheelLoop.shortcuts(visible, home: home, pinned: selected)
        return order.prefix(5).compactMap { id in wheelItems.first { $0.id == id } }
    }
    @Environment(\.dynamicTypeSize) private var size
    @State private var more = false
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @AppStorage(AppStorageKeys.qolHaptics) private var haptics = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("faded.home.weather.v1") private var weather = false
    @AppStorage(AppStorageKeys.appearanceTheme) private var theme = FadedTheme.faded
    @AppStorage(AppStorageKeys.appearanceMode) private var mode = FadedAppearance.system
    @AppStorage("fadedai.mascot.status.v1") private var figure = "youngYN"
    @State private var tryBubble = false
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            FadedCard(size: .compact) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Udseende").font(.headline)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: size.isAccessibilitySize ? 1 : 3)) {
                        themeTile(.normal, .normal, "Normal", SettingsPicture.normal.image ?? MusePlace.terrace.artwork)
                        themeTile(.dark, .faded, "Dark", SettingsPicture.dark.image ?? MusePlace.terrace.darkArtwork)
                        themeTile(.light, .day, "Light", SettingsPicture.light.image ?? MuseTool.garden.artwork)
                    }
                    .sensoryFeedback(.selection, trigger: mode) { _, _ in haptics && !calm }
                }
            }
            if showNavigation {
                Button(action: openNavigation) {
                    band(.wheel, "Genveje", preview: true)
                }.buttonStyle(MusePress()).accessibilityHint("Tilpas hjulet og genvejene i bunden")
            }
            if expandForSearch {
                preferences
            } else {
                Button { more.toggle() } label: {
                    band(.motion, calm ? "Rolig visning" : "Bevægelse", preview: false)
                }.buttonStyle(MusePress()).accessibilityHint("Vis eller skjul rolig visning, figur og vejr")
                    .accessibilityValue(more ? "Udvidet" : "Lukket")
                if more { preferences }
            }
        }
        .animation(reduced || calm ? nil : .easeInOut(duration: 0.18), value: more)
    }

    private func band(_ picture: SettingsPicture, _ title: String, preview: Bool) -> some View {
        HStack(spacing: 8) {
            if let art = picture.image, !size.isAccessibilitySize {
                MuseThumbnail(image: art, height: preview ? 72 : 54, radius: 0)
                    .frame(maxWidth: 148)
                    .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .leading, endPoint: .trailing))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                if preview && !size.isAccessibilitySize {
                    HStack(spacing: 4) {
                        ForEach(routes) { route in
                            Image(systemName: route.icon).font(.caption2.weight(.bold))
                                .frame(maxWidth: 24).frame(height: 24)
                                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }.accessibilityHidden(true)
                }
            }.padding(.leading, size.isAccessibilitySize ? 12 : 0).layoutPriority(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.bold()).rotationEffect(.degrees(!preview && more ? 90 : 0))
                .padding(.trailing, 10).accessibilityHidden(true)
        }.foregroundStyle(palette.text).frame(maxWidth: .infinity, minHeight: 54)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(palette.border) }
            .contentShape(Rectangle())
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            Toggle("Rolig visning", isOn: $calm)
                .accessibilityHint("Dæmper den mørke baggrund og begrænser bevægelse i appen.")
            Toggle("Følg iPhones udseende", isOn: Binding(get: { mode == .system }, set: {
                mode = $0 ? .system : (palette.isDark ? .dark : .light)
            }))
            if mode == .dark || mode == .system {
                DisclosureGroup("Mørk stil") {
                    HStack(spacing: FadedSpacing.m) {
                        sample(.faded, "Muse")
                        sample(.oled, "OLED Sort")
                    }.padding(.top, 6)
                }
            }
            FadedCard(size: .compact) {
                VStack(alignment: .leading, spacing: 10) {
                    FadedSectionLabel("Figur i statusboblen")
                    StatusFigureStrip(selection: $figure)
                    Button { tryBubble = true } label: {
                        Label("Prøv animationerne", systemImage: "play.circle")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }.buttonStyle(MusePress())
                }
            }
            .sheet(isPresented: $tryBubble) { StatusBubblePreview(saved: $figure) }
            FadedCard(size: .compact) {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: $weather) {
                        Label("Lokalt vejr på Hjem", systemImage: "cloud.sun.rain")
                    }
                    Text("Ved brug deles din omtrentlige placering med Open-Meteo.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
            }
        }
    }

    private func themeTile(_ selection: FadedAppearance, _ style: FadedTheme, _ name: String, _ picture: Image?) -> some View {
        let active = mode == selection || (mode == .system && (palette.isDark ? selection == .dark : selection == .light))
        return Button {
            if selection == .dark { theme = .faded }
            mode = selection
        } label: {
            VStack(spacing: 7) {
                VStack(spacing: 6) {
                    Capsule().fill(.black).frame(width: 31, height: 8)
                    Text(Date.now, style: .time).font(.title3.weight(.medium)).foregroundStyle(style == .day ? Color.black : Color.white)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.26)).frame(height: 15)
                        Circle().fill(.white.opacity(0.32)).frame(width: 14, height: 14)
                        Circle().fill(.white.opacity(0.32)).frame(width: 14, height: 14)
                    }
                    Spacer(minLength: 54)
                    HStack(spacing: 4) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.38)).frame(height: 13)
                        }
                    }.padding(5).background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 7))
                }
                .padding(7).frame(minHeight: size.isAccessibilitySize ? 184 : 166).accessibilityHidden(true)
                .background {
                    let sky: Color = style == .day ? Color(red: 0.83, green: 0.89, blue: 0.85)
                        : style == .normal ? Color(red: 0.57, green: 0.42, blue: 0.60)
                        : Color(red: 0.04, green: 0.10, blue: 0.29)
                    sky
                    if let picture {
                        GeometryReader { area in
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                picture.resizable().scaledToFill()
                                    .frame(width: area.size.width, height: area.size.height * 0.70)
                                    .clipped()
                                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                        .init(color: .black, location: 0.32)], startPoint: .top, endPoint: .bottom))
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(active ? palette.cyan : palette.border, lineWidth: active ? 3 : 1) }
                .shadow(color: active ? palette.cyan.opacity(0.32) : .clear, radius: 6)
                .scaleEffect(active && !calm && !reduced ? 1.025 : 1)
                .overlay(alignment: .topTrailing) {
                    if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(.black, palette.cyan).padding(5).accessibilityHidden(true) }
                }
                Text(name).font(.subheadline.weight(.semibold))
            }
        }.buttonStyle(MusePress()).accessibilityAddTraits(active ? .isSelected : [])
            .animation(reduced || calm ? nil : .easeInOut(duration: 0.18), value: active)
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
        }.buttonStyle(MusePress())
            .accessibilityLabel("Mørkt tema, \(name)")
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct SettingsOverview<Destination: View>: View {
    private enum PhoneShortcut: String, CaseIterable, Identifiable {
        case models, connections, voices, cloud, storage, backgroundWork

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .storage: "internaldrive"
            case .models: "cpu"
            case .voices: "mic"
            case .connections: "globe"
            case .cloud: "icloud"
            case .backgroundWork: "moon.stars"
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
            case .voices: "min stemme optag lav ny lyd tale dansk engelsk oplæsning stemmeoptagelse download egne stemmer stemmecenter supertonic plapre phonon pocket tts"
            case .connections: "forbindelse netværk mobil data web mail kalender"
            case .cloud: "cloud api nøgler openai chatgpt anthropic claude nvidia grok openrouter composio"
            case .backgroundWork: "baggrund lås film cast batteri data strøm wi-fi klip lyd liveaktiviteter notifikationer"
            }
        }
    }

    let category: (Home.SettingsCategory) -> Destination
    let api: LiveAPI?
    let wheelItems: [FadedWheelItem]
    let openNavigation: () -> Void
    let openBots: () -> Void
    let openPrivate: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @Environment(\.fadedPalette) private var palette
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var showSearch = false
    @State private var presentedShortcut: PhoneShortcut?
    @Environment(\.dynamicTypeSize) private var size

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: size.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        let matchingShortcuts = PhoneShortcut.allCases.filter { matchesText(shortcutSearchText($0)) }
        let matchingCategories = Home.SettingsCategory.allCases.filter(matches)
        let navigationMatch = matchesText("Navigation hjul faner fastgør bundmenu genveje skjul vis bundbjælke hjem")
        let appearanceMatch = matchesText("Figur i statusboblen prøv animationer bevægelse ekstra rolig visning maskot Young YN Twists-manden Hestehale Space buns udseende tema Normal Dark Light lys mørk OLED vejr regn sne Open-Meteo placering")
        let botsMatch = matchesText("Mine bots agenter assistenter profiler")
        let privateMatch = matchesText("Privat chat privatliv samtale")
        let extraCount = (botsMatch ? 1 : 0) + (privateMatch ? 1 : 0)
        let resultCount = matchingShortcuts.count + matchingCategories.count + (navigationMatch ? 1 : 0)
            + (appearanceMatch ? 1 : 0) + extraCount
        let searching = !searchWords.isEmpty

        VStack(alignment: .leading, spacing: palette.theme == .faded ? 9 : FadedSpacing.section) {
            if showSearch || searching || palette.theme != .faded { searchField }
            if resultCount == 0 {
                FadedEmptyState(icon: "magnifyingglass", title: "Ingen indstillinger fundet",
                                detail: "Prøv et andet ord, fx stemmer, modeller eller tema.",
                                actionTitle: "Ryd søgning", action: clearSearch)
                    .transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
            } else if searching {
                FadedSectionLabel(resultCount == 1 ? "1 resultat" : "\(resultCount) resultater")
            }
            if appearanceMatch {
                HomeThemeChooser(expandForSearch: searching, showNavigation: navigationMatch,
                                 wheelItems: wheelItems, openNavigation: openNavigation)
            }
            if navigationMatch && !appearanceMatch {
                action("Hjul og genveje", "rectangle.bottomthird.inset.filled", openNavigation)
            }
            if !matchingShortcuts.isEmpty || privateMatch || botsMatch {
                phoneShortcuts(matchingShortcuts, showPrivate: privateMatch, showBots: botsMatch)
            }
            if !matchingCategories.isEmpty {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    if !searching { FadedSectionLabel("Flere indstillinger") }
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(matchingCategories, id: \.self) { category($0) }
                    }
                }
            }
        }
        .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: resultCount == 0)
        .toolbar {
            if palette.theme == .faded {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSearch.toggle()
                        if !showSearch { query = "" }
                        searchFocused = showSearch
                    } label: { Image(systemName: showSearch ? "xmark.circle" : "magnifyingglass") }
                    .accessibilityLabel(showSearch ? "Luk søgning" : "Søg i indstillinger")
                }
            }
        }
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

    private func action(_ title: String, _ symbol: String, _ perform: @escaping () -> Void) -> some View {
        Button {
            searchFocused = false
            perform()
        } label: {
            HStack {
                if let picture = SettingsPicture.wheel.image {
                    MuseThumbnail(image: picture, height: 60, radius: 11).frame(width: 104)
                    Text(title).font(.subheadline.weight(.semibold))
                } else { MuseControlLabel(title: title, icon: symbol) }
                Image(systemName: "chevron.right").foregroundStyle(palette.secondary).accessibilityHidden(true)
            }.contentShape(Rectangle())
        }.buttonStyle(MusePress())
    }

    private func phoneShortcuts(_ shortcuts: [PhoneShortcut], showPrivate: Bool, showBots: Bool) -> some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(shortcuts.filter { $0 == .models || $0 == .connections }) { shortcut in
                shortcutButton(shortcut)
            }
            if showPrivate {
                Button { searchFocused = false; openPrivate() } label: {
                    LumiStudioTile(title: "Privat chat", symbol: "lock", picture: SettingsPicture.privacy.image ?? MuseTool.office.artwork)
                }.buttonStyle(MusePress())
            }
            ForEach(shortcuts.filter { $0 != .models && $0 != .connections }) { shortcut in
                shortcutButton(shortcut)
            }
            if showBots {
                Button { searchFocused = false; openBots() } label: {
                    LumiStudioTile(title: "Mine bots", symbol: "person.3", picture: MuseTool.garden.artwork)
                }.buttonStyle(MusePress())
            }
        }
    }

    private func shortcutButton(_ shortcut: PhoneShortcut) -> some View {
        let picture: Image? = switch shortcut {
        case .models: SettingsPicture.models.image
        case .connections: SettingsPicture.connections.image
        case .voices: SettingsPicture.voice.image
        default: nil
        }
        return Button {
            searchFocused = false
            presentedShortcut = shortcut
        } label: {
            LumiStudioTile(title: shortcutTitle(shortcut), symbol: shortcut.icon,
                picture: picture ?? MusePlace.buttonImage(shortcut.icon, palette: palette))
        }.buttonStyle(MusePress()).accessibilityHint(Text(shortcut.detail))
    }

    private func shortcutTitle(_ shortcut: PhoneShortcut) -> String {
        switch shortcut {
        case .storage: "Lagerplads"
        case .models: "Modeller"
        case .voices: "Stemmer"
        case .connections: "Forbindelser"
        case .cloud: "Cloud"
        case .backgroundWork: "Låseskærm"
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
            Picker("Prøvesprog", selection: $sampleLanguage) {
                Text("Dansk").tag("da-DK")
                Text("Engelsk (USA)").tag("en-US")
            }.pickerStyle(.segmented).museRowSurface().onChange(of: sampleLanguage) { _, _ in speech.stop(); preview = nil }
            AgentVoicePackSection(selected: selected, previewing: speech.playing || speech.loading ? preview : nil,
                choose: { selected = $0; voiceBot = "" }, preview: { voice in
                    if preview == voice.id && (speech.playing || speech.loading) { speech.stop(); preview = nil }
                    else { preview = voice.id; speech.playDownloaded(text: LocalSpeechVoice.previewSentence(language: sampleLanguage), voice: voice, agentID: nil, language: sampleLanguage, rate: 1) }
                }, stop: { speech.stop(); preview = nil }, createVoice: {
                    speech.stop()
                    preview = nil
                    showVoiceCreation = true
                }, language: sampleLanguage)
            Section {
                NavigationLink {
                    Form { PersonalVoiceSettings().museRowSurface() }
                        .musePageSurface().navigationTitle("Personlig stemme")
                        .onAppear { speech.stop(); preview = nil }
                } label: {
                    MuseControlLabel(title: "Apples personlige stemme", icon: "iphone")
                }
            }.museRowSurface()
            if let notice = speech.notice { Text(notice).museRowSurface() }
        }.musePageSurface()
            .navigationTitle("Stemmer på telefonen").onDisappear { speech.stop() }
            .sheet(isPresented: $showVoiceCreation, onDismiss: { ClonedVoiceManager.shared.refresh() }) {
                VoiceCloneCreationView(language: sampleLanguage, useVoice: { identifier in
                    selected = identifier
                    voiceBot = ""
                    return nil
                })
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
                    Toggle(isOn: $film) { MuseControlLabel(title: "Spil i baggrunden", icon: "film") }
                    Toggle("Brug kun Wi-Fi til videresendelse", isOn: $wifiOnly)
                    Text("Nye datavalg gælder fra næste film.").font(.footnote).foregroundStyle(.secondary)
                    DisclosureGroup("Sådan starter du på TV") {
                        Text("Vælg Via iPhone under Film → Videoer. Start filmen, og vælg Start baggrundstilstand under TV. Bliv på samme Wi-Fi som Chromecast.")
                    }
                }.museRowSurface()
                Section("Ekstra tid til at blive færdig") {
                    Toggle(isOn: $clips) { MuseControlLabel(title: "Gem videoklip", icon: "video") }
                    Toggle(isOn: $mix) { MuseControlLabel(title: "Lav lydmix", icon: "dial.medium") }
                    Toggle("Undgå nye baggrundsopgaver i energisparefunktion", isOn: $lowPower)
                    Text("Fra iOS 26. Kan bruge ekstra strøm. iPhone kan stoppe opgaven.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.museRowSurface()
                Section("Dynamic Island og låseskærm") {
                    Toggle(isOn: $live) { MuseControlLabel(title: "Vis aktivitet", icon: "moon.stars") }
                        .onChange(of: live) { _, value in MusicPlayer.shared.refreshIsland(stop: !value) }
                    MusicIslandSetting().disabled(!live)
                    Toggle("Vis filmens titel", isOn: $title).disabled(!live)
                    Text("Andre kan se titlen. iOS kan stadig vise overførsler.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.museRowSurface()
            }
            .musePageSurface()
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
                    StatusFigureStrip(selection: $figure)
                    NavigationLink { YNExpressionGallery() } label: {
                        Label("Se alle Young YNs udtryk", systemImage: "play.rectangle.on.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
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
                            .buttonStyle(MusePress())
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

private struct StatusFigureStrip: View {
    @Binding var selection: String
    @Environment(\.fadedPalette) private var palette
    private let figures = ["youngYN", "twists-mand", "hestehale-dame", "space-buns-dame"]
    private let names = ["Young YN", "Twists-manden", "Hestehale-damen", "Space buns-damen"]

    var body: some View {
        VStack(spacing: 5) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52, maximum: 84), spacing: 8)], spacing: 8) {
                ForEach(figures.indices, id: \.self) { i in
                    let chosen = figures[i] == selection
                    Button { selection = figures[i] } label: {
                        Group {
                            if i == 0 {
                                FadedYNStill.idle.image.resizable().scaledToFit().clipShape(Circle())
                            } else {
                                FadedMascotFigureView(figure: figures[i], size: 46)
                            }
                        }
                        .frame(width: 46, height: 46).padding(3)
                        .overlay { Circle().strokeBorder(chosen ? palette.iris : palette.border, lineWidth: chosen ? 2 : 1) }
                        .overlay(alignment: .bottomTrailing) {
                            if chosen {
                                Image(systemName: "checkmark.circle.fill").font(.body)
                                    .foregroundStyle(palette.iris, palette.card)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MusePress())
                    .accessibilityLabel(names[i])
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            if let i = figures.firstIndex(of: selection) {
                Text(names[i]).font(.subheadline.weight(.semibold)).foregroundStyle(palette.text)
            }
        }
    }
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
