// Viser indstillinger, noter, forbindelsestest og eksport af fejllog.

import AVFAudio
import CastBrowserFeature
import SwiftUI
import UIKit

struct FadedNotesSheet: View {
    let onClose: () -> Void
    @State private var unsavedNotes: String?
    @Environment(\.fadedPalette) private var palette
    @FocusState private var editing: Bool
    @State private var discarding = false

    var body: some View {
        NavigationStack {
            TextEditor(text: Binding(get: { unsavedNotes ?? MigratedAppData.shared.notes }, set: saveNotes))
                .font(FadedTypography.body)
                .focused($editing)
                .scrollContentBackground(.hidden)
                .padding(FadedSpacing.s)
                .fadedInputSurface(focused: editing)
                .padding(FadedSpacing.edge)
                .background(FadedBackground())
                .accessibilityLabel("Dine noter")
                .navigationTitle("Noter")
                .toolbar {
                    Button("Luk") {
                        if unsavedNotes != nil { discarding = true }
                        else { onClose() }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if let unsavedNotes {
                        FadedCard(size: .compact, accent: palette.coral) {
                            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                                Label("De seneste ændringer kunne ikke gemmes.", systemImage: "exclamationmark.triangle")
                                    .font(.footnote.weight(.semibold)).foregroundStyle(palette.text)
                                    .accessibilityAddTraits(.updatesFrequently)
                                Button("Prøv at gemme igen", systemImage: "arrow.clockwise") {
                                    saveNotes(unsavedNotes)
                                }.frame(minHeight: 44)
                            }
                        }.padding(.horizontal, FadedSpacing.edge)
                    }
                }
                .confirmationDialog("Luk uden at gemme?", isPresented: $discarding, titleVisibility: .visible) {
                    Button("Kassér ændringer", role: .destructive, action: onClose)
                    Button("Bliv i noten", role: .cancel) {}
                } message: {
                    Text("Den sidst gemte tekst bevares. De seneste ændringer går tabt.")
                }
        }
        .interactiveDismissDisabled(unsavedNotes != nil)
    }

    private func saveNotes(_ text: String) {
        do { try MigratedAppData.shared.saveNotes(text); unsavedNotes = nil }
        catch { AppDiagnostics.record(error); unsavedNotes = text }
    }
}

private struct VideoCleanupSettings: View {
    let prunePreviews: () -> String
    let hideFinishedJobs: () -> Int
    @State private var previewNotice: String?
    @State private var jobsNotice: String?
    @State private var confirmHideJobs = false

    var body: some View {
        Button("Ryd previews over 24 timer") { previewNotice = prunePreviews() }
        if let previewNotice { FadedDetailText(previewNotice) }
        Button("Skjul afsluttede jobs på denne telefon", role: .destructive) { confirmHideJobs = true }
            .confirmationDialog("Skjul afsluttede jobs på denne telefon?", isPresented: $confirmHideJobs) {
                Button("Skjul afsluttede jobs", role: .destructive) {
                    let count = hideFinishedJobs()
                    jobsNotice = count == 0 ? "Der er ingen afsluttede jobs at skjule."
                        : count == 1 ? "Ét afsluttet job er skjult." : "\(count) afsluttede jobs er skjult."
                }
            } message: {
                Text("Videoer og jobhistorik bliver liggende på PC’en.")
            }
        if let jobsNotice { FadedDetailText(jobsNotice) }
    }
}

struct PersonalVoiceSettings: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(AppStorageKeys.chatVoiceIdentifier) private var voiceID = ""
    @AppStorage(AppStorageKeys.chatVoiceBot) private var voiceBotID = ""
    @AppStorage(AppStorageKeys.chatVoiceRate) private var voiceRate = 1.0
    @State private var authorization = AVSpeechSynthesizer.personalVoiceAuthorizationStatus
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var requesting = false
    @State private var previewVoiceID: String?
    @StateObject private var previewSpeech = SpeechBox()

    var body: some View {
        Section("Personlig stemme") {
            switch authorization {
            case .authorized:
                if voices.isEmpty {
                    FadedDetailText("Opret eller færdiggør din stemme i iPhones Indstillinger → Tilgængelighed → Personlig stemme.")
                }
                ForEach(voices, id: \.identifier, content: voiceRow)
                if !voices.isEmpty {
                    FadedDetailText("Tryk på stemmenavnet for at vælge det til chatten. Brug Afspil prøve for at høre stemmen.")
                }
            case .notDetermined:
                Button("Tillad personlig stemme", systemImage: "waveform") { requestAccess() }
                    .disabled(requesting)
                FadedDetailText("Slå Apps må anmode om at bruge til under Tilgængelighed → Personlig stemme på din iPhone.")
            case .denied:
                FadedDetailText("Giv FadedAI adgang under iPhones Indstillinger → Tilgængelighed → Personlig stemme.")
            case .unsupported:
                FadedDetailText("Denne enhed understøtter ikke Personlig stemme. Du kan vælge en systemstemme i chatten.")
            @unknown default:
                FadedDetailText("Personlig stemme er utilgængelig. Du kan vælge en systemstemme i chatten.")
            }
            FadedDetailText("Personlig stemme følger optagelsens sprog. Vælg en dansk systemstemme til dansk oplæsning.")
        }
        .onAppear(perform: refresh)
        .onDisappear(perform: stopPreview)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
            else { stopPreview() }
        }
        .onChange(of: previewSpeech.playback) { _, playback in
            if playback == nil { previewVoiceID = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: type) == .began else { return }
            stopPreview()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in
            Task { @MainActor in refresh() }
        }
    }

    private func voiceRow(_ voice: AVSpeechSynthesisVoice) -> some View {
        let selected = voiceBotID.isEmpty && voiceID == voice.identifier
        let previewing = previewVoiceID == voice.identifier && previewSpeech.playback == .preview
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: FadedSpacing.xs))
            : AnyLayout(HStackLayout(spacing: FadedSpacing.s))
        return VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            layout {
                Button {
                    voiceBotID = ""
                    voiceID = voice.identifier
                } label: {
                    Label(LocalSpeechVoice.label(voice), systemImage: selected ? "checkmark.circle.fill" : "waveform")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .accessibilityAddTraits(selected ? [.isSelected] : [])

                Button {
                    if previewing { stopPreview() }
                    else { playPreview(voice) }
                } label: {
                    Label(previewing ? "Stop prøve" : "Afspil prøve", systemImage: previewing ? "stop.circle" : "play.circle")
                        .font(.subheadline)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(previewing ? "Stop prøve med \(voice.name)" : "Afspil prøve med \(voice.name)")
            }
            if previewing {
                FadedDetailText(previewSpeech.isSpeaking ? "Afspiller stemmeprøven" : "Klargør stemmeprøven…")
            }
        }
    }

    private func playPreview(_ voice: AVSpeechSynthesisVoice) {
        guard scenePhase == .active, authorization == .authorized else { return }
        let sample = LocalSpeechVoice.previewSentence(language: voice.language)
        let utterance = LocalSpeechVoice.utterance(sample, voice: voice, rate: voiceRate)
        previewVoiceID = voice.identifier
        previewSpeech.play(utterance, as: .preview)
    }

    private func stopPreview() {
        previewVoiceID = nil
        if previewSpeech.playback != nil { previewSpeech.stop() }
    }

    private func requestAccess() {
        requesting = true
        Task { @MainActor in
            _ = await AVSpeechSynthesizer.requestPersonalVoiceAuthorization()
            requesting = false
            refresh()
        }
    }

    private func refresh() {
        authorization = AVSpeechSynthesizer.personalVoiceAuthorizationStatus
        voices = LocalSpeechVoice.personalVoices
        if let previewVoiceID, !voices.contains(where: { $0.identifier == previewVoiceID }) { stopPreview() }
    }
}

extension Home {
    private var connectionIndicator: some View {
        let latency = model.latencyMs
        let color = latencyColor(latency)
        return HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Label("\(model.activeProfile.route) · \(model.connected ? "Forbundet" : "Ikke forbundet")",
                  systemImage: model.connected ? "checkmark.circle" : "exclamationmark.circle")
            if let latency { Text("\(latency) ms").foregroundStyle(.secondary) }
        }.font(.subheadline)
    }

    var settingsSheet: some View {
        NavigationStack(path: $settingsPath) {
            ScrollView {
                SettingsOverview(category: { category in
                        NavigationLink(value: category) { settingsRow(category) }
                            .buttonStyle(.plain)
                }, api: studioAPI, openNavigation: { closeSettings(for: .navigation) })
                .padding(FadedSpacing.edge)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(FadedBackground())
            .navigationTitle("Indstillinger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Luk") { showSettings = false } }
            }
            .navigationDestination(for: SettingsCategory.self) { settingsPage($0) }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    func latencyColor(_ milliseconds: Int?) -> Color {
        guard let milliseconds else { return palette.coral }
        if milliseconds < 50 { return palette.green }
        return milliseconds <= 200 ? palette.warning : palette.coral
    }

    private func settingsRow(_ category: SettingsCategory) -> some View {
        let accent: Color = switch category {
        case .connection: palette.cyan
        case .models: palette.purple
        case .appearance: palette.lime
        case .diagnostics: palette.secondary
        }
        return FadedCard(size: .compact) {
            FadedNavigationRow(title: category.rawValue, detail: category.detail, icon: category.icon, accent: accent)
                .padding(.horizontal, FadedSpacing.s)
        }
    }

    private func settingsPage(_ category: SettingsCategory) -> some View {
        Form {
            switch category {
            case .connection:
                Section("PC-forbindelse") {
                    connectionIndicator
                    pingSetting
                    Button("Skift forbindelse") { closeSettings(for: .login) }.disabled(switchDisabled)
                    NavigationLink("Forbindelser") {
                        ConnectionsView(pcConnected: model.connected && !model.isDemo && !privateStudioPresented,
                                        openPairing: {
                                            guard !switchDisabled else { return }
                                            closeSettings(for: .login)
                                        }, pairingDisabled: switchDisabled,
                                        pcAPI: model.isDemo || privateStudioPresented ? nil : model.api as? LiveAPI)
                    }
                }.listRowBackground(palette.card)
                Section("Status og opdatering") {
                    Toggle("Vis forbindelsesbanner", isOn: $showConnectionBanner)
                    Toggle("Opdatér ved faneskift", isOn: $autoRefreshTabs)
                }.listRowBackground(palette.card)
            case .models:
                Section("Telefon og PC") {
                    Button("iPhone AI", systemImage: "iphone") { closeSettings(for: .models) }
                    FadedDetailText("Hent tekst- og billedmodeller til iPhone, og brug dem igen uden download.")
                    NavigationLink {
                        PCModelsView(api: studioAPI)
                    } label: {
                        Label("PC-modeller (RTX 3070)", systemImage: "desktopcomputer")
                    }
                    Toggle("Brug Auto i nye samtaler", isOn: $autoModelRouter)
                    FadedDetailText("Auto vælger blandt modellerne på den enhed, du har valgt i chatten. Under Cloud vælger du selv tjeneste og model.")
                }.listRowBackground(palette.card)
                Section("AI og værktøjer på nettet") {
                    NavigationLink { MobileCloudConnections(api: studioAPI) } label: {
                        Label("API-nøgler", systemImage: "key")
                    }
                }.listRowBackground(palette.card)
                Section("Værktøjer") {
                    Button("Privat chat") { closeSettings(for: .privateChat) }
                    Button("Mine agenter") { closeSettings(for: .bots) }
                    Button("Code Bot og arbejdsrum") { closeSettings(for: .code) }
                }.listRowBackground(palette.card)
            case .appearance:
                appearanceSettings
                Section("Chat og lyd") {
                    Toggle("Vis værktøjsstatus", isOn: $showChatTools)
                    Toggle("Læs chatsvar op", isOn: $readChatAloud)
                    Toggle("Haptisk feedback", isOn: $appHaptics)
                    Text("Vælg stemme i chatten eller på din bots profil.").font(.callout).foregroundStyle(palette.secondary)
                }.listRowBackground(palette.card)
                PersonalVoiceSettings().listRowBackground(palette.card)
            case .diagnostics:
                Section("PC og ressourcer") {
                    pingSetting
                    ResourceMonitor()
                    Button("Eksportér fejllog", systemImage: "square.and.arrow.up") { closeSettings(for: .export) }
                }.listRowBackground(palette.card)
                Section("Notifikationer") {
                    JobNotificationSettings()
                    Toggle("Liveaktivitet på låseskærmen", isOn: $liveActivityEnabled)
                }.listRowBackground(palette.card)
                Section("Medier") {
                    Toggle("Gem almindelige billeder i Fotos", isOn: $saveImagesToPhotos)
                    FadedDetailText("Private billeder gemmes kun i Fotos, når du selv vælger det.")
                    Toggle("Bekræft før video startes", isOn: $confirmVideoStart)
                    VideoCleanupSettings(prunePreviews: prunePreviews) {
                        let previousCount = hiddenJobs.count
                        hiddenJobs.formUnion(model.jobs.filter { !$0.status.active }.map(\.id))
                        return hiddenJobs.count - previousCount
                    }
                }.listRowBackground(palette.card)
                Section("Eksperimentelle funktioner") { ExperimentalVillageSetting() }.listRowBackground(palette.card)
                Section("Lokale data") {
                    NavigationLink("Backup og gendan") {
                        BackupSettingsView(canRestore: {
                            !model.busy && !model.refreshing && !model.checkingVideoOutbox &&
                                !model.mediaLoading && model.cancelling.isEmpty
                        }, onRestore: {
                            UserDefaults.standard.set(UUID().uuidString, forKey: AppStorageKeys.appResetGeneration)
                        })
                        .onAppear { showingBackupTools = true }
                        .onDisappear { showingBackupTools = false }
                    }
                    NukeLocalDataButton()
                }.listRowBackground(palette.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(FadedBackground())
        .navigationTitle(category.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Luk") { showSettings = false } }
        }
    }

    @ViewBuilder private var pingSetting: some View {
        Button(pinging ? "Tester PC…" : "Ping PC", systemImage: "network") {
            Task {
                pinging = true
                defer { pinging = false }
                pingResult = await model.ping()
            }
        }.disabled(pinging)
        if let pingResult { Text(pingResult).font(.caption).foregroundStyle(.secondary) }
    }

    private func closeSettings(for destination: SettingsFollowup) {
        settingsFollowup = destination
        showSettings = false
    }

    func openSettingsFollowup() {
        settingsPath.removeAll()
        guard let destination = settingsFollowup else { return }
        settingsFollowup = nil
        switch destination {
        case .login: showLogin = true
        case .models: showPhoneModels = true
        case .privateChat: openStudio(.chat)
        case .bots: showBots = true
        case .code: searchCodePath = nil; showCodeWorkspace = true
        case .export: exportDiagnostics()
        case .navigation: chooseDockTabs = true
        }
    }

    @ViewBuilder private var appearanceSettings: some View {
        Section {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                Text("Sådan ser FadedAI ud").font(FadedTypography.title).accessibilityAddTraits(.isHeader)
                HStack(spacing: 4) {
                    ForEach(["house", "bubble.left.fill", "music.note"], id: \.self) { icon in
                        let selected = icon == "bubble.left.fill"
                        Image(systemName: icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected ? palette.lime : palette.text)
                            .frame(width: 42, height: 38)
                            .background(selected ? palette.lime.opacity(0.13) : Color.clear, in: .capsule)
                    }
                }
                .padding(4)
                .fadedGlassSurface(radius: 24)
                .accessibilityHidden(true)
                FadedDetailText("Tekst og baggrund opdateres, mens du vælger.")
            }
            .padding(FadedSpacing.xl)
            .frame(maxWidth: .infinity, minHeight: 180, alignment: .leading)
            .background { FadedBackground() }
            .clipShape(RoundedRectangle(cornerRadius: FadedRadius.hero))
            .overlay { RoundedRectangle(cornerRadius: FadedRadius.hero).strokeBorder(palette.border) }
            .accessibilityIdentifier("appearance.preview")
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        Section("Tema og tekst") {
            Picker("Lys og mørke", selection: $appearanceMode) {
                ForEach(FadedAppearance.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }
            Picker("Tema", selection: Binding(get: { theme == .day ? .faded : theme }, set: { theme = $0 })) {
                ForEach([FadedTheme.faded, .oled]) { choice in Text(choice.rawValue).tag(choice) }
            }
            FadedDetailText("Lys og mørke bestemmer udseendet. OLED Sort giver en helt sort baggrund i mørkt udseende.")
            textSizeSetting
            Picker("Skrift", selection: $font) {
                ForEach(["Standard", "Afrundet", "Monospace"], id: \.self) { Text($0) }
            }
        }.listRowBackground(palette.card)
        Section("Bevægelse og navigation") {
            Toggle("Bevægelse i baggrunden", isOn: $motion)
            if palette.theme == .oled {
                FadedDetailText("OLED Sort har ingen baggrundseffekt. Vælg Faded for at se den blå røg.")
            } else {
                BlueGlassMotionStatus()
            }
            Toggle("Ekstra rolig bevægelse", isOn: $calmMotion)
            Toggle("Husk seneste fane", isOn: $rememberLastSpace)
            FadedDetailText(rememberLastSpace
                ? "FadedAI husker din fane. Efter Privat chat starter appen på Hjem."
                : "FadedAI åbner på Hjem, næste gang appen starter.")
            Toggle("Hold skærmen vågen", isOn: $keepScreenAwake)
            FadedDetailText("Forhindrer automatisk skærmlås, mens FadedAI er åben. Du kan stadig låse telefonen selv.")
        }.listRowBackground(palette.card)
        Section {
            Toggle("Kompakte klipkort", isOn: $compactClipCards)
            Toggle("Vis kliplængde", isOn: $showClipDurations)
            Toggle("Vis jobdetaljer", isOn: $showJobDetails)
        } header: {
            Text("Video Studio")
        } footer: {
            Text("Gælder kliplisten og jobs i Video Studio. Film-afspilleren har sine egne kontroller.")
        }
        .listRowBackground(palette.card)
    }

    private var textSizeSetting: some View {
        let selection = FadedTextSize(stored: textScale)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Tekststørrelse").font(.body)
            Text(selection.title).font(.subheadline).foregroundStyle(palette.secondary)
            Slider(value: Binding(get: { Double(FadedTextSize(stored: textScale).rawValue) },
                                  set: { textScale = $0 }), in: 0...5, step: 1)
            .accessibilityLabel("Tekststørrelse i appen")
            .accessibilityValue(selection.title)
            .sensoryFeedback(.selection, trigger: textScale) { (old: Double, new: Double) in
                appHaptics && old != new && (new == 0 || new == 5)
            }
        }.padding(.vertical, 4)
    }

    func exportDiagnostics() {
        let selected = UserDefaults.standard.string(forKey: PhoneModels.selectionKey) ?? "apple"
        let name = PhoneModels.textModelName(selected)
        do {
            diagnosticsExport = DiagnosticsExport(url: try AppDiagnostics.export(phoneModel: name,
                                                                                 pcConnected: model.connected && !model.isDemo))
        }
        catch { AppDiagnostics.record(error); diagnosticsError = true }
    }
}
