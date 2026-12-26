import SwiftUI

@MainActor struct PhoneStorageView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @State private var snapshot: PhoneStorage.Snapshot?
    @State private var refresh = 0
    @State private var measuring = false
    @State private var showModels = false
    @State private var showModelStorage = false
    @State private var showMusicLibrary = false
    @State private var showVoices = false
    @State private var hasGameSaves = false
    @State private var confirmGameCleanup = false
    @State private var gameCleanupError = false
    @State private var selectedBot: VillageBot?
    @State private var memories: [MemoryRow] = []
    @State private var notice: String?

    private struct MemoryRow: Identifiable {
        let bot: VillageBot
        let sources: Int?
        let wishes: Int
        var id: UUID { bot.id }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Plads på din iPhone") {
                    if let snapshot {
                        if palette.theme == .faded {
                            PhoneStorageChart(snapshot: snapshot, showModels: $showModels, detail: categoryDetail)
                        } else {
                            storageRows(snapshot)
                        }
                        Text("Målt kl. \(snapshot.measured.formatted(date: .omitted, time: .shortened)) · FadedAIs dokumenter og biblioteker uden midlertidige filer.")
                            .font(.caption).foregroundStyle(palette.secondary)
                        if snapshot.partial { Text("Målingen er delvis. Nogle filer kunne ikke tælles. Prøv igen, når igangværende hentninger er færdige.").font(.caption) }
                    }
                    if measuring { ProgressView("Måler lokale filer…") }
                    Button("Mål igen", systemImage: "arrow.clockwise") { refresh += 1 }.disabled(measuring)
                }.museRowSurface()
                Section("På telefonen") {
                    Button { showModels = true } label: {
                        storageAction("Modeller", symbol: "cpu", picture: MusePlace.models.darkArtwork)
                    }
                    NavigationLink { Plan6DownloadCenterView() } label: {
                        storageAction("Downloadcenter", symbol: "arrow.down.circle", picture: MusePlace.network.darkArtwork)
                    }
                    Button { showMusicLibrary = true } label: {
                        storageAction("Musikbibliotek", symbol: "music.note", picture: MuseTool.mic.artwork)
                    }
                    Button { showVoices = true } label: {
                        storageAction("Stemmer", symbol: "waveform", picture: MuseTool.mic.artwork)
                    }
                    Button("Se og slet model- og billedfiler", systemImage: "trash") { showModelStorage = true }
                    MusePanel("Hvad kan bruges uden PC?", icon: "iphone") {
                        Text("Hentede modeller, musik, sange, spil og klip ligger på din iPhone. Den ledige arbejdshukommelse afgør, hvilke modeller du kan køre.")
                        Text("Du kan slette filer ved den enkelte model eller fil, når de ikke er i brug.")
                    }
                }.museRowSurface()
                if hasGameSaves {
                    Section("Tidligere spil i Landsbyen") {
                        Button("Slet gemte mysteriespil", role: .destructive) { confirmGameCleanup = true }
                            .confirmationDialog("Slet gemte mysteriespil?", isPresented: $confirmGameCleanup, titleVisibility: .visible) {
                                Button("Slet gemte mysteriespil", role: .destructive) {
                                    do {
                                        try LegacyVillageGameData().deleteSavedGames()
                                        UserDefaults.standard.removeObject(forKey: "village.mystery.autoRead.v1")
                                        gameCleanupError = false
                                    } catch { gameCleanupError = true }
                                    refresh += 1
                                }
                                Button("Annuller", role: .cancel) {}
                            } message: {
                                Text("Kun fremskridt og oplæsningsvalget i de gamle mysterier fjernes. Landsbyen, beboerne og deres arbejdsrum bevares.")
                            }
                        if gameCleanupError {
                            Text("Nogle gemte spil kunne ikke slettes. Prøv igen.").font(.footnote)
                        }
                    }.museRowSurface()
                }
                Section("Det, agenterne husker") {
                    Text("Vælg en bot for at se eller gemme noter. Det virker også offline.")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(memories) { row in
                        Button { selectedBot = row.bot } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.bot.name).font(.headline)
                                    Text(row.sources.map { "\($0) gemte kilder · \(row.wishes) faste ønsker" } ?? "Hukommelsen kunne ikke læses")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }.frame(minHeight: 44)
                        }.buttonStyle(.plain)
                    }
                    if memories.isEmpty { Text("Dine almindelige agenter vises her, når du har oprettet dem.").foregroundStyle(.secondary) }
                    if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                }.museRowSurface()
            }
            .musePageSurface()
            .navigationTitle("På min iPhone").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { dismiss() } }
            .task(id: refresh) { await measure() }
            // Card 013 control: after a model is deleted in the models sheet,
            // the storage figures must not stay stale when the sheet closes.
            .sheet(isPresented: $showModels, onDismiss: { refresh += 1 }) { PhoneModelsView() }
            .sheet(isPresented: $showModelStorage, onDismiss: { refresh += 1 }) { PhoneModelsView(initialStorage: true) }
            .sheet(isPresented: $showMusicLibrary, onDismiss: { refresh += 1 }) {
                MusicView(onBack: { showMusicLibrary = false }, startInLibrary: true)
            }
            .sheet(isPresented: $showVoices, onDismiss: { refresh += 1 }) {
                NavigationStack {
                    SettingsDownloadedVoices()
                        .toolbar { Button("Færdig") { showVoices = false } }
                }
            }
            .sheet(item: $selectedBot, onDismiss: loadMemories) { AgentMemoryView(bot: $0) }
        }
    }
    @ViewBuilder private func storageRows(_ snapshot: PhoneStorage.Snapshot) -> some View {
        if let capacity = snapshot.capacity, let disk = snapshot.diskUsage {
            Text("\(size(disk.free)) ledig af \(size(capacity))").font(.headline)
            ProgressView(value: disk.fraction).accessibilityLabel("Brugt lagerplads på telefonen")
        }
        LabeledContent("FadedAIs målte filer", value: size(snapshot.total))
        ForEach(snapshot.segments) { part in
            let kind = part.kind
            DisclosureGroup {
                Text(categoryDetail(kind)).font(.caption).foregroundStyle(.secondary)
                if kind == .models {
                    Button("Åbn modeller og downloads", systemImage: "arrow.down.circle") { showModels = true }
                        .frame(minHeight: 44)
                }
            } label: {
                LabeledContent(kind.rawValue, value: "\(snapshot.counts[kind, default: 0]) filer · \(size(part.bytes))")
            }
        }
    }

    @ViewBuilder private func storageAction(_ title: String, symbol: String, picture: @autoclosure () -> Image?) -> some View {
        if palette.theme == .faded, let image = picture() {
            HStack(spacing: 12) {
                MuseThumbnail(image: image, height: 46, radius: 9).frame(width: 64).accessibilityHidden(true)
                Text(title).foregroundStyle(palette.text).font(.body.weight(.medium))
            }
        } else {
            Label(title, systemImage: symbol)
        }
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
    private func categoryDetail(_ kind: PhoneStorage.Kind) -> String {
        switch kind {
        case .models: "Tekstmodeller, billedmodeller og stemmepakker på telefonen. Sletning sker ved den enkelte model eller pakke, og filer i brug er beskyttet."
        case .music: "Hentet musik og sange, der kan spilles uden PC."
        case .games: "Spil og gemte spil i Arkade og Landsbyen."
        case .clips: "Gemte gamingklip og deres versioner."
        case .knowledge: "Agenternes hukommelse, dokumenter og arbejdsrum på telefonen."
        case .other: "Andre lokale filer, som FadedAI har gemt på telefonen."
        }
    }
    private func loadMemories() {
        do {
            let bots = try MigratedAppData.shared.loadBots().get().filter { $0.id != VillageBot.lumiID }
            memories = bots.map { bot in
                let memory = try? AgentMemory.Store(botID: bot.id).load()
                return MemoryRow(bot: bot, sources: memory?.items.count, wishes: AgentChatPreferences.entries(for: bot.id).count)
            }
            notice = nil
        } catch { notice = "Agentlisten kunne ikke læses. Prøv igen." }
    }
    private func measure() async {
        measuring = true
        defer { measuring = false }
        hasGameSaves = LegacyVillageGameData().hasSavedGames
            || UserDefaults.standard.object(forKey: "village.mystery.autoRead.v1") != nil
        loadMemories()
        let roots = [URL.documentsDirectory, URL.applicationSupportDirectory]
        let work = Task.detached(priority: .utility) { PhoneStorage.scan(roots: roots) }
        let value = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
        guard !Task.isCancelled else { return }
        snapshot = value
    }
}

/// The bar is for the whole device. The ring and its controls use only the app's files.
private struct PhoneStorageChart: View {
    let snapshot: PhoneStorage.Snapshot
    @Binding var showModels: Bool
    let detail: (PhoneStorage.Kind) -> String
    @State private var selected: PhoneStorage.Kind?
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false

    var body: some View {
        let parts = snapshot.segments
        let layout = textSize >= .xLarge
            ? AnyLayout(VStackLayout(alignment: .center, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 18))
        VStack(alignment: .leading, spacing: 14) {
            if let disk = snapshot.diskUsage {
                deviceBar(disk)
                Divider()
            }
            Text(snapshot.partial ? "FadedAI · delvis måling" : "FadedAI · plads fordelt").font(.headline)
            layout {
                if snapshot.total > 0 { ring(parts) }
                VStack(spacing: 0) {
                    ForEach(parts) { part in
                        category(part)
                    }
                }
            }.frame(maxWidth: .infinity)
            if let selected {
                VStack(alignment: .leading, spacing: 6) {
                    let count = snapshot.counts[selected, default: 0]
                    Text(selected.rawValue).font(.subheadline.bold())
                    Text(count == 1 ? "1 fil" : "\(count) filer")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(palette.secondary)
                    Text(detail(selected)).font(.footnote).foregroundStyle(palette.secondary)
                    if selected == .models {
                        Button("Åbn modeller og downloads", systemImage: "arrow.down.circle") { showModels = true }
                            .buttonStyle(.borderless).frame(minHeight: 44)
                    }
                }
            } else {
                Text((snapshot.files == 1 ? "1 fil" : "\(snapshot.files) filer") + " · " + size(snapshot.total))
                    .font(.subheadline.monospacedDigit())
            }
        }
        .padding(.vertical, 6)
        .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.18), value: selected)
    }

    private func deviceBar(_ disk: (used: Int64, free: Int64, fraction: Double)) -> some View {
        VStack(spacing: 9) {
            HStack {
                Label("iPhone", systemImage: "internaldrive.fill").font(.headline)
                Spacer()
                Text(disk.fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            Capsule().fill(palette.text.opacity(0.13)).frame(height: 8)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(LinearGradient(colors: [palette.cyan, FadedBrand.blue, palette.purple],
                                                       startPoint: .leading, endPoint: .trailing))
                            .frame(width: proxy.size.width * CGFloat(disk.fraction))
                    }
                }.accessibilityHidden(true)
            HStack {
                Text("\(size(disk.used)) brugt")
                Spacer()
                Text("\(size(disk.free)) ledig")
            }.font(.subheadline.monospacedDigit()).foregroundStyle(palette.secondary)
        }.accessibilityElement(children: .combine)
    }

    private func ring(_ parts: [PhoneStorage.Segment]) -> some View {
        ZStack {
            ForEach(parts) { part in
                if part.bytes > 0 {
                    Circle()
                        .trim(from: CGFloat(part.start), to: CGFloat(part.end))
                        .stroke(color(part.kind), lineWidth: selected == part.kind ? 21 : 15)
                        .rotationEffect(.degrees(-90))
                        .opacity(selected == nil || selected == part.kind ? 1 : 0.38)
                }
            }
            if !textSize.isAccessibilitySize {
                let bytes = selected.map { snapshot.bytes[$0, default: 0] } ?? snapshot.total
                VStack(spacing: 3) {
                    Image(systemName: selected.map(icon) ?? "internaldrive")
                        .foregroundStyle(selected.map(color) ?? palette.cyan)
                    Text(size(bytes)).font(.caption.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
                }.frame(width: 68)
            }
        }
        .frame(width: 96, height: 96).padding(11)
        .accessibilityHidden(true)
    }

    private func category(_ part: PhoneStorage.Segment) -> some View {
        let kind = part.kind
        let focused = kind == selected
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 5))
        return Button {
            selected = focused ? nil : kind
        } label: {
            layout {
                HStack(spacing: 5) {
                    Image(systemName: icon(kind)).frame(width: 22).foregroundStyle(color(kind))
                    Text(shortName(kind))
                }
                if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(size(part.bytes)).monospacedDigit().foregroundStyle(focused ? palette.text : palette.secondary)
            }
            .font(.footnote.weight(focused ? .bold : .medium))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .foregroundStyle(palette.text)
            .background(color(kind).opacity(focused ? 0.15 : 0), in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(MusePress())
        .accessibilityLabel(kind.rawValue)
        .accessibilityValue("\(snapshot.counts[kind, default: 0]) filer, \(size(part.bytes))")
        .accessibilityHint(focused ? "Luk detaljer" : "Vis detaljer")
        .accessibilityAddTraits(focused ? .isSelected : [])
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func shortName(_ kind: PhoneStorage.Kind) -> String {
        switch kind {
        case .models: "Modeller"
        case .music: "Musik"
        case .games: "Spil"
        case .clips: "Klip"
        case .knowledge: "Viden"
        case .other: "Andet"
        }
    }
    private func color(_ kind: PhoneStorage.Kind) -> Color {
        switch kind {
        case .models: palette.cyan
        case .music: palette.purple
        case .games: FadedBrand.sky
        case .clips: palette.green
        case .knowledge: palette.sunset
        case .other: palette.secondary
        }
    }
    private func icon(_ kind: PhoneStorage.Kind) -> String {
        switch kind {
        case .models: "cpu"
        case .music: "music.note"
        case .games: "gamecontroller.fill"
        case .clips: "film"
        case .knowledge: "books.vertical.fill"
        case .other: "folder.fill"
        }
    }
}
