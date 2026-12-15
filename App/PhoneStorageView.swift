import SwiftUI

@MainActor struct PhoneStorageView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: PhoneStorage.Snapshot?
    @State private var refresh = 0
    @State private var measuring = false
    @State private var showModels = false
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
                        if let capacity = snapshot.capacity, let available = snapshot.available, capacity > 0 {
                            Text("\(size(available)) ledig af \(size(capacity))").font(.headline)
                            ProgressView(value: Double(max(0, capacity - available)), total: Double(capacity))
                                .accessibilityLabel("Brugt lagerplads på telefonen")
                        }
                        LabeledContent("FadedAIs målte filer", value: size(snapshot.total))
                        ForEach(PhoneStorage.Kind.allCases, id: \.self) { kind in
                            LabeledContent(kind.rawValue, value: size(snapshot.bytes[kind, default: 0]))
                        }
                        Text("Målt \(snapshot.measured.formatted(date: .omitted, time: .shortened)). Appens dokumenter og biblioteker er med; midlertidige filer og andre apps er ikke med.")
                            .font(.caption).foregroundStyle(.secondary)
                        if snapshot.partial { Text("Målingen er delvis. Nogle filer kunne ikke tælles. Prøv igen, når igangværende hentninger er færdige.").font(.caption) }
                    }
                    if measuring { ProgressView("Måler lokale filer…") }
                    Button("Mål igen", systemImage: "arrow.clockwise") { refresh += 1 }.disabled(measuring)
                }
                Section("Gem på telefonen") {
                    Text("Hentede modeller, musik, sange, spil og gemte klip ligger på din iPhone. Du kan bruge de lokale funktioner, når PC’en er slukket.")
                    Button("Åbn modeller og downloads", systemImage: "arrow.down.circle") { showModels = true }
                    Text("Lagerplads giver plads til flere filer. Hvor store modeller der kan køre, afhænger stadig af RAM.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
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
                    }
                }
                Section("Det, agenterne husker") {
                    Text("Gem dine ønsker og noter hos den enkelte agent. Den slår relevante oplysninger op i senere samtaler, også med en lokal model og uden PC. Det træner ikke selve AI-modellen på ny.")
                    Text("Skriv fx “Husk at jeg foretrækker korte svar”, eller åbn en agent nedenfor og gem en note.")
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
                }
            }
            .scrollContentBackground(.hidden).background { FadedBackground() }
            .navigationTitle("På min iPhone").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { dismiss() } }
            .task(id: refresh) { await measure() }
            .sheet(isPresented: $showModels) { PhoneModelsView() }
            .sheet(item: $selectedBot, onDismiss: loadMemories) { AgentMemoryView(bot: $0) }
        }
    }
    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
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
