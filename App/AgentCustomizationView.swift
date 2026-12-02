import SwiftUI

@MainActor struct AgentCustomizationView: View {
    let bot: VillageBot
    let api: LiveAPI?
    @Environment(\.dismiss) private var dismiss
    @State private var behavior: AgentBehaviorSettings
    @State private var personality: String
    @State private var specialty: String
    @State private var responsibility: String
    @State private var language: String
    @State private var source: String
    @State private var phoneModel: String
    @State private var pcModel: String
    @State private var pcModels: [AgentPhoneChat.Model] = []
    @State private var notice: String?
    @State private var showModels = false
    @State private var loading = false
    private var validation: String? {
        if specialty.count > 120 { return "Forkort rollen til højst 120 tegn." }
        if personality.count > max(600, bot.prompt.count) { return "Forkort personligheden til 600 tegn." }
        if responsibility.count > max(400, bot.responsibility?.count ?? 0) { return "Forkort ansvar og grænser til 400 tegn." }
        if behavior.instructions.count > 1_200 { return "Forkort dine instruktioner til 1.200 tegn." }
        return nil
    }

    init(bot: VillageBot, api: LiveAPI?) {
        self.bot = bot; self.api = api
        let defaults = UserDefaults.standard
        _behavior = State(initialValue: AgentBehaviorSettings.load(bot.id))
        _personality = State(initialValue: bot.prompt)
        _specialty = State(initialValue: bot.specialty ?? "")
        _responsibility = State(initialValue: bot.responsibility ?? "")
        _language = State(initialValue: bot.id == VillageBot.lumiID
            ? defaults.string(forKey: AppStorageKeys.lumiReplyLanguage) ?? "da-DK" : (bot.language?.hasPrefix("en") == true ? "en-US" : "da-DK"))
        _source = State(initialValue: defaults.string(forKey: "agent-chat.source." + bot.id.uuidString.lowercased()) ?? "iPhone")
        _phoneModel = State(initialValue: PhoneModels.selectionID(for: defaults.string(forKey: PhoneModels.agentModelKey(bot.id))
            ?? defaults.string(forKey: AppStorageKeys.phoneModel) ?? "apple"))
        _pcModel = State(initialValue: defaults.string(forKey: PhoneModels.agentPCModelKey(bot.id)) ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    VillageBotAvatar(bot: bot, size: 64, radius: 18)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sådan er \(bot.name)").font(.title2.bold())
                        FadedDetailText("Dine valg følger agenten på iPhone og PC. Modeller hentes kun én gang på hver enhed.")
                    }
                }
                FadedCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Personlighed og svar").font(.headline)
                        TextField("Agentens rolle eller speciale", text: $specialty)
                        TextField("Hvem er agenten?", text: $personality, axis: .vertical).lineLimit(4...8)
                            .textFieldStyle(.plain).padding(12).background(.white.opacity(0.05), in: .rect(cornerRadius: 14))
                        FadedDetailText("Personligheden bruges med op til 600 tegn i agentens instruktioner. \(personality.count)/600")
                        TextField("Ansvar og grænser", text: $responsibility, axis: .vertical).lineLimit(2...5)
                        Picker("Sprog", selection: $language) {
                            Text("Dansk").tag("da-DK"); Text("Engelsk").tag("en-US")
                            if language != "da-DK" && language != "en-US" { Text(language).tag(language) }
                        }
                        Picker("Tone", selection: $behavior.tone) {
                            ForEach(AgentBehaviorSettings.Tone.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Picker("Svarlængde", selection: $behavior.length) {
                            ForEach(AgentBehaviorSettings.Length.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Picker("Initiativ", selection: $behavior.initiative) {
                            ForEach(AgentBehaviorSettings.Initiative.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Toggle("Bed agenten kontrollere sit arbejde", isOn: $behavior.checkWork)
                        TextField("Dine egne instruktioner til \(bot.name)", text: $behavior.instructions, axis: .vertical).lineLimit(3...8)
                            .textFieldStyle(.plain).padding(12).background(.white.opacity(0.05), in: .rect(cornerRadius: 14))
                        FadedDetailText("\(behavior.instructions.count)/1.200 tegn · gælder kun denne agent")
                    }
                }
                FadedCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Hvor skal agenten tænke?").font(.headline)
                        Picker("Foretrukken enhed", selection: $source) {
                            if bot.id != VillageBot.lumiID { Text("Auto").tag("Auto") }
                            Text("iPhone · lokalt").tag("iPhone")
                            Text("PC").tag("PC")
                            if source == "Composio" { Text("AI på nettet · eksisterende forbindelse").tag("Composio") }
                        }
                        Picker("Model på iPhone", selection: $phoneModel) {
                            if !PhoneModels.textOptions.contains(where: { $0.id == phoneModel }) {
                                Text(PhoneModels.textModelName(phoneModel) + " · gemt valg, ikke hentet").tag(phoneModel)
                            }
                            ForEach(PhoneModels.textOptions) { option in
                                Text(option.name + (PhoneModels.isReady(option.id) ? "" : " · ikke hentet")).tag(option.id)
                            }
                        }
                        Button("Modeller og hentning", systemImage: "arrow.down.circle") { showModels = true }
                        if source == "Auto" || source == "PC" {
                            if loading { ProgressView("Henter modeller fra PC’en…") }
                            Picker("Model på PC", selection: $pcModel) {
                                Text("Brug PC’ens tilgængelige standard").tag("")
                                if !pcModel.isEmpty && !pcModels.contains(where: { $0.id == pcModel }) { Text(pcModel + " · gemt valg").tag(pcModel) }
                                ForEach(pcModels) { Text($0.title).tag($0.id) }
                            }
                            FadedDetailText(source == "Auto"
                                ? "Auto vælger PC’en, når den valgte model er klar, og ellers iPhone."
                                : "Hvis PC’en ikke er klar, kan du sende en enkelt besked på iPhone og beholde dit valg.")
                        }
                    }
                }
                FadedCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Stemme, viden og værktøjer").font(.headline)
                        AgentVoiceProfileCard(bot: bot, api: api)
                        NavigationLink { TeamBotNotebook(botID: bot.id) } label: {
                            Label("Hukommelse og skills", systemImage: "books.vertical")
                        }
                        NavigationLink { AgentWorkspaceView(bot: bot, api: api, model: phoneModel) } label: {
                            Label("Arbejdsrum på iPhone", systemImage: "iphone")
                        }
                    }
                }
                if let notice { FadedToast(notice, tone: .info) }
                if let validation { FadedDetailText(validation) }
                FadedPrimaryButton("Gem ændringer", icon: "checkmark", action: save)
                    .disabled(validation != nil)
            }.padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .navigationTitle("Tilpas agent").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showModels) { PhoneModelsView() }
        .task { await loadPCModels() }
    }

    private func loadPCModels() async {
        guard let api else { return }
        loading = true
        defer { loading = false }
        do {
            let catalog = try await api.v2Models()
            pcModels = PCModelSelection.installed(in: catalog).filter(PCModelSelection.usable)
                .map { .init(id: $0.id, title: $0.label) }
        } catch { if !Task.isCancelled { notice = "PC-modeller kunne ikke hentes. Dine gemte valg er bevaret." } }
    }

    private func save() {
        do {
            var bots = VillageBot.list(from: MigratedAppData.shared.villageBots)
            guard let index = bots.firstIndex(where: { $0.id == bot.id }) else { notice = "Agenten findes ikke længere."; return }
            bots[index].prompt = personality.trimmingCharacters(in: .whitespacesAndNewlines)
            bots[index].language = language
            bots[index].specialty = specialty.trimmingCharacters(in: .whitespacesAndNewlines)
            bots[index].responsibility = responsibility.trimmingCharacters(in: .whitespacesAndNewlines)
            // Read the latest roster so another agent's edits cannot be overwritten.
            try MigratedAppData.shared.saveBots(bots)
            try behavior.save(bot.id)
            let defaults = UserDefaults.standard
            defaults.set(source, forKey: "agent-chat.source." + bot.id.uuidString.lowercased())
            defaults.set(phoneModel, forKey: PhoneModels.agentModelKey(bot.id))
            defaults.set(pcModel, forKey: PhoneModels.agentPCModelKey(bot.id))
            if bot.id == VillageBot.lumiID { defaults.set(language, forKey: AppStorageKeys.lumiReplyLanguage) }
            AgentChatPreferences.remember(language.hasPrefix("en") ? "Svar på engelsk" : "Svar på dansk", for: bot.id)
            dismiss()
        } catch { notice = "Ændringerne kunne ikke gemmes: " + error.localizedDescription }
    }
}
