import CastBrowserFeature
// Bot profile, local voice previews and a private chat entry point.

import Foundation
import AVKit
import AVFAudio
import PhotosUI
import SwiftUI

@MainActor struct VillageBotProfile: View {
    let botID: UUID
    let api: LiveAPI?
    @Binding var studioUnlocked: Bool
    let onPrivateSessionEnded: () -> Void
    var onFileShared: (UUID, UUID, UUID) -> Void = { _, _, _ in }
    @Environment(\.fadedPalette) private var palette
    private var savedBots: Data { MigratedAppData.shared.villageBots }
    @AppStorage(AppStorageKeys.phoneModel) private var phoneModel = "apple"
    @AppStorage(AppStorageKeys.lumiReplyLanguage) private var lumiReplyLanguage = "da-DK"
    @State private var editingBot: VillageBot?
    @State private var showPrivateChat = false
    @State private var showPhoneChat = false
    @State private var showModels = false
    @State private var fullPrompt = false
    @State private var deletedBot: VillageBot?
    @State private var deletedIndex = 0
    @State private var testQuestion = ""
    @State private var testReply = ""
    @State private var testMemory: TeamBotNotebookStore.Memory?
    @State private var testMemoryTitle: String?
    @State private var testTask: Task<Void, Never>?
    @State private var notice: String?
    @State private var profileTool: ProfileTool?
    @State private var figureSelection: String?
    /// Slutgennemgang punkt 3 (P3-3): fokus på testfeltet, så tastaturet kan
    /// lukkes ved rulning og slippes, når en test starter.
    @FocusState private var testFocused: Bool
    @State private var confirmRetirement = false
    @StateObject private var speechBox = SpeechBox()

    /// Card 037: the gathered profile opens the existing owner-keyed views
    /// (personality, skills, memory) in one sheet state — no parallel copies.
    private enum ProfileTool: Identifiable {
        case personality, skills, memory
        var id: String {
            switch self {
            case .personality: "personality"
            case .skills: "skills"
            case .memory: "memory"
            }
        }
    }

    private var bots: [VillageBot] { VillageBot.list(from: savedBots) }

    private var modelID: String {
        let selected = UserDefaults.standard.string(forKey: PhoneModels.agentModelKey(botID)) ?? phoneModel
        return PhoneModels.selectionID(for: selected)
    }
    private var canTest: Bool {
        PhoneModels.isReady(modelID)
    }

    var body: some View {
        let localBots = bots
        ScrollView {
            VStack(spacing: 16) {
                if let bot = localBots.first(where: { $0.id == botID }) {
                    hero(bot)
                    profileShortcuts(bot, roster: localBots)
                    NavigationLink { AgentCustomizationView(bot: bot, api: api) } label: {
                        FadedCard(accent: palette.cyan) {
                            HStack(spacing: 12) {
                                Image(systemName: "slider.horizontal.3").font(.title2)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Tilpas agent").font(FadedTypography.action)
                                    FadedDetailText("Personlighed, svar, model og iPhone eller PC")
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                            }.frame(minHeight: 52)
                        }
                    }.buttonStyle(.plain)
                    agentProfileSection(bot)
                    roomCard(bot)
                    NavigationLink {
                        BotMailView(api: api, bot: bot)
                    } label: {
                        FadedCard(accent: palette.cyan) {
                            Label("E-mail", systemImage: "envelope")
                                .font(FadedTypography.action)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                    voiceCard(bot)
                    if bot.id == VillageBot.lumiID {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Picker("Lumi svarer på", selection: $lumiReplyLanguage) {
                                    Text("Dansk").tag("da-DK")
                                    Text("Engelsk").tag("en-US")
                                }.frame(minHeight: 44)
                                FadedDetailText("Her vælger du sproget for Lumis svar. Hukommelse er til notater.")
                            }
                        }
                    }
                    personalityCard(bot)
                    relationsCard(bot, roster: localBots)
                    if bot.id != VillageBot.lumiID { testCard(bot) }
                    NavigationLink { TeamBotNotebook(botID: bot.id) } label: {
                        FadedCard(accent: palette.purple) {
                            Label("Hukommelse, skills og vejledninger", systemImage: "books.vertical")
                                .font(FadedTypography.action)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                    }.buttonStyle(.plain)
                    profileActions(bot, canDuplicate: localBots.count < 10)
                } else if let deletedBot {
                    FadedCard(accent: palette.coral) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(deletedBot.name) er slettet.").font(FadedTypography.action)
                            FadedSecondaryButton("Fortryd", icon: "arrow.uturn.backward", action: restoreBot)
                        }
                    }
                } else {
                    FadedEmptyState(icon: "person.crop.circle.badge.questionmark", title: "Botprofilen findes ikke længere",
                                    detail: "Du kan vælge en anden bot under Mine bots.")
                }
                if let notice {
                    Text(notice).font(.footnote).foregroundStyle(palette.coralText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .navigationTitle("Botprofil")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { speechBox.stop(); testTask?.cancel() }
        .sheet(item: $editingBot) { selection in
            VillageBotBuilder(api: api, bot: selection, onBack: { editingBot = nil })
        }
        .sheet(isPresented: $showModels) { PhoneModelsView() }
        .sheet(item: $profileTool) { tool in
            if let bot = localBots.first(where: { $0.id == botID }) {
                switch tool {
                case .personality: AgentPersonalityView(bot: bot)
                case .skills: AgentSkillsView(bot: bot)
                case .memory: AgentMemoryView(bot: bot)
                }
            }
        }
        .sheet(isPresented: $showPhoneChat) {
            if let bot = localBots.first(where: { $0.id == botID }) { AgentPhoneChat(bot: bot, api: api) }
        }
        .sheet(isPresented: $showPrivateChat) {
            if botID == VillageBot.lumiID {
                LumiStudio(api: api)
            } else {
                OfflineStudio(api: api, sessionUnlocked: $studioUnlocked, onPrivateSessionEnded: onPrivateSessionEnded,
                              initialPage: .chat, initialBotID: botID)
            }
        }
        .confirmationDialog("Slet bot og gem minde?", isPresented: $confirmRetirement, titleVisibility: .visible) {
            Button("Slet bot", role: .destructive, action: deleteBot)
        } message: {
            Text("Botten fjernes fra telefonen. Et minde med navn og rolle bliver i Kirkegården.")
        }
        .task(id: deletedBot?.id) {
            guard let id = deletedBot?.id else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            if deletedBot?.id == id { deletedBot = nil }
        }
    }

    private func profileShortcuts(_ bot: VillageBot, roster: [VillageBot]) -> some View {
        HStack(spacing: 10) {
            FadedPrimaryButton("Chat", icon: FadedActionSymbol.chat) {
                speechBox.stop()
                if bot.id == VillageBot.lumiID,
                   UserDefaults.standard.string(forKey: "agent-chat.source." + bot.id.uuidString.lowercased()) == "PC",
                   api != nil { showPrivateChat = true }
                else { showPhoneChat = true }
            }
            .accessibilityLabel("Chat med \(bot.name)")
            NavigationLink {
                BotComputerView(bot: bot, roster: roster, api: api, onFileShared: onFileShared)
            } label: {
                Label("Computer", systemImage: "desktopcomputer")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(FadedButtonStyle(kind: .secondary))
            .accessibilityLabel("Computer for \(bot.name)")
        }
    }

    /// Card 037: profile, figure, personality, memory, skills and connections
    /// gathered for this one bot. Every row reuses the existing view that is
    /// already keyed on this bot (`bot` / `bot.id` / `owner: bot.id` /
    /// `connectionOwner: bot.id`), so a change can only land on the selected
    /// bot. No statistics are shown: the board's numbers (tasks/response
    /// time/mood) have no data source in this copy, so they are omitted
    /// instead of invented.
    private func agentProfileSection(_ bot: VillageBot) -> some View {
        let currentFigure = bots.first(where: { $0.id == botID })?.villageFigure ?? bot.villageFigure
        return VStack(spacing: 16) {
            NavigationLink {
                VillageFigurePicker(
                    selection: Binding(
                        get: { figureSelection ?? currentFigure },
                        set: { figure in
                            figureSelection = figure
                            saveFigure(figure, for: bot)
                        }
                    ),
                    occupied: Set(bots.filter { $0.id != botID }.map(\.villageFigure)),
                    includeLumi: bot.id == VillageBot.lumiID
                )
            } label: {
                profileLinkCard(icon: "person.crop.square", title: "Landsbyfigur",
                                detail: "Valgt figur: " + (VillageCharacterCatalog.displayName(forID: currentFigure) ?? currentFigure.capitalized))
            }.buttonStyle(.plain)
            profileToolButton(icon: "person.wave.2", title: "Personlighed",
                              detail: "Svarstil, viden og gemte ønsker for \(bot.name)") { profileTool = .personality }
            profileToolButton(icon: "list.bullet.rectangle", title: "Færdigheder",
                              detail: "SKILL.md-bibliotek og telefonværktøjer for \(bot.name)") { profileTool = .skills }
            profileToolButton(icon: "brain", title: "Hukommelse",
                              detail: "Gemte kilder med kilde for \(bot.name)") { profileTool = .memory }
            NavigationLink { PhoneToolPermissionsView(owner: bot.id) } label: {
                profileLinkCard(icon: "slider.horizontal.3", title: "Tilladelser",
                                detail: "Værktøjer og adgang for \(bot.name)")
            }.buttonStyle(.plain)
            NavigationLink {
                AgentConnectionPermissionsView().environment(\.connectionOwner, bot.id)
            } label: {
                profileLinkCard(icon: "link", title: "Forbindelser",
                                detail: "Læseadgang pr. tjeneste for \(bot.name)")
            }.buttonStyle(.plain)
        }
    }

    private func profileLinkCard(icon: String, title: String, detail: String) -> some View {
        FadedCard(accent: palette.cyan) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(FadedTypography.action)
                    FadedDetailText(detail)
                }
                Spacer()
                Image(systemName: "chevron.right")
            }.frame(minHeight: 52)
        }
    }

    private func profileToolButton(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            profileLinkCard(icon: icon, title: title, detail: detail)
        }.buttonStyle(.plain)
    }

    /// Saves a figure choice for this bot only: the roster is re-read, only
    /// the entry with `botID` is mutated through the catalog-validating
    /// `chooseVillageFigure`, and every other profile is written back
    /// unchanged — the same save path VillageBotBuilder already uses.
    private func saveFigure(_ figure: String, for bot: VillageBot) {
        var roster = bots
        guard let index = roster.firstIndex(where: { $0.id == botID }) else {
            figureSelection = nil
            notice = "Botprofilen findes ikke længere."
            return
        }
        roster[index].chooseVillageFigure(figure)
        do {
            try MigratedAppData.shared.saveVillageBots(JSONEncoder().encode(roster))
            notice = nil
        } catch {
            AppDiagnostics.record(error)
            figureSelection = nil
            notice = "Figuren kunne ikke gemmes. Dit tidligere valg er bevaret."
        }
    }

    private func hero(_ bot: VillageBot) -> some View {
        VStack(spacing: 10) {
            Text(VillageHistory.shared.ageLabel(for: bot.id))
                .font(.caption.weight(.semibold)).foregroundStyle(FadedBrand.mint)
            VillageBotAvatar(bot: bot, size: 120, radius: 28)
            Text(bot.name).font(.largeTitle.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            Text(bot.specialtyTitle).font(FadedTypography.action).foregroundStyle(palette.secondary)
            Text(bot.personality ?? "Nysgerrig")
                .font(.subheadline.weight(.semibold)).foregroundStyle(palette.isDark ? palette.purple : palette.text)
                .padding(.horizontal, 12).padding(.vertical, 6).background(palette.raised, in: .capsule)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private func roomCard(_ bot: VillageBot) -> some View {
        VillagePixelImage(name: "room-" + VillageAssets.newArtName(name: bot.name, id: bot.id.uuidString),
                          folder: "new")
            .frame(height: 180)
            .frame(maxWidth: .infinity)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 18))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .accessibilityLabel("Personligt område for \(bot.name)")
    }

    private func relationsCard(_ bot: VillageBot, roster: [VillageBot]) -> some View {
        FadedCard(accent: palette.green) {
            VStack(alignment: .leading, spacing: 8) {
                FadedSectionLabel("Relationer og rytme")
                if let friend = roster.first(where: { $0.id == bot.bestFriendID }) {
                    Text("Nær ven: \(friend.name)").font(.subheadline)
                } else {
                    Text("Ingen relation er valgt endnu.").font(.subheadline).foregroundStyle(palette.secondary)
                }
                Text("Fokus 09–17 · fællesskab 17–21 · hvile 21–09")
                    .font(.caption).foregroundStyle(palette.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func voiceCard(_ bot: VillageBot) -> some View {
        AgentVoiceProfileCard(bot: bot, api: api)
    }

    private func personalityCard(_ bot: VillageBot) -> some View {
        FadedCard(accent: palette.purple) {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Personlighed")
                if let responsibility = bot.responsibility, !responsibility.isEmpty {
                    Text(responsibility).font(.subheadline).foregroundStyle(palette.secondary)
                }
                if bot.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Du kan tilføje en systemprompt under Redigér.").font(.subheadline).foregroundStyle(palette.secondary)
                } else {
                    Text(bot.prompt).font(.body).lineLimit(fullPrompt ? nil : 5).textSelection(.enabled)
                    Button(fullPrompt ? "Vis mindre" : "Vis hele") { fullPrompt.toggle() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.isDark ? palette.purple : palette.text).frame(minHeight: 44)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func testCard(_ bot: VillageBot) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                FadedSectionLabel("Prøv personligheden")
                FadedDetailText("iPhone · " + PhoneModels.textModelName(modelID))
                if canTest {
                    BotLocalMemoryPicker(botID: bot.id, selection: $testMemory).disabled(testTask != nil)
                    testComposer(bot)
                } else {
                    Text("Vælg en klar telefonmodel for at prøve botten.").font(.subheadline).foregroundStyle(palette.secondary)
                    FadedSecondaryButton("Lokale modeller", icon: "iphone") { showModels = true }
                }
                if !testReply.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Svar fra telefonen", systemImage: "iphone")
                            .font(.caption.weight(.semibold)).foregroundStyle(palette.isDark ? palette.cyan : palette.text)
                        if let testMemoryTitle {
                            FadedDetailText("Valgt notat · \(testMemoryTitle)")
                        }
                        Text(testReply).textSelection(.enabled)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.raised, in: .rect(cornerRadius: 12))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func testComposer(_ bot: VillageBot) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Skriv til botten…", text: $testQuestion, axis: .vertical)
                .focused($testFocused)
                .textFieldStyle(.plain).lineLimit(1...4).padding(12).frame(minHeight: 48)
                .background(palette.raised, in: .rect(cornerRadius: 12))
                .disabled(testTask != nil)
            if let testTask {
                FadedSecondaryButton("Stop", icon: "stop.fill") { testTask.cancel() }
            } else {
                Button { startTest(bot) } label: { Image(systemName: "arrow.up").frame(minWidth: 24) }
                    .buttonStyle(FadedButtonStyle(kind: .primary))
                    .disabled(testQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send testbesked")
            }
        }
    }

    private func profileActions(_ bot: VillageBot, canDuplicate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if bot.id != VillageBot.lumiID {
                FadedSecondaryButton("Åbn i Studio", icon: "lock.shield") {
                    speechBox.stop()
                    showPrivateChat = true
                }
            }
            FadedSecondaryButton("Redigér", icon: "pencil") {
                speechBox.stop()
                editingBot = bot
            }
            FadedSecondaryButton("Duplikér bot", icon: "plus.square.on.square", action: duplicateBot)
                .disabled(!canDuplicate)
            if !canDuplicate { FadedDetailText("Der er plads til op til 10 bots.") }
            FadedSecondaryButton("Slet bot", icon: "trash", role: .destructive) { confirmRetirement = true }
        }.frame(maxWidth: .infinity, alignment: .leading).disabled(testTask != nil)
    }

    private func startTest(_ bot: VillageBot) {
        let question = testQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canTest, !question.isEmpty, testTask == nil else { return }
        testFocused = false
        let selectedModel = modelID
        let localPrompt = question + (testMemory?.localReplyContext ?? "")
        testMemoryTitle = testMemory?.title
        testMemory = nil
        testReply = ""
        notice = nil
        testTask = Task {
            defer { testTask = nil }
            do {
                try await PhoneModels.reply(modelID: selectedModel, prompt: localPrompt,
                                            instructions: OfflineStudio.companionInstructions(for: bot)) {
                    if !Task.isCancelled { testReply = $0 }
                }
            } catch is CancellationError {
                return
            } catch {
                AppDiagnostics.record(error)
                notice = "Telefonen kunne ikke svare. Tjek din lokale model, og prøv igen."
            }
        }
    }

    private func deleteBot() {
        guard let bots = try? VillageBot.listRecovering(from: savedBots),
              let index = bots.firstIndex(where: { $0.id == botID }),
              let remaining = try? JSONEncoder().encode(bots.filter { $0.id != botID }) else {
            notice = "Botprofilen kunne ikke slettes."
            return
        }
        do {
            try MigratedAppData.shared.saveVillageBots(remaining)
            VillageHistory.shared.retired(bots[index])
            speechBox.stop()
            deletedBot = bots[index]
            deletedIndex = index
            notice = nil
        } catch { AppDiagnostics.record(error); notice = "Botprofilen kunne ikke slettes." }
    }

    private func duplicateBot() {
        var updated = bots
        guard let original = updated.first(where: { $0.id == botID }), updated.count < 10 else {
            notice = "Botten kunne ikke duplikeres. Tjek, om der er plads på holdet."
            return
        }
        let baseName = "\(original.name) – kopi"
        var name = baseName
        var number = 2
        while updated.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            name = "\(baseName) \(number)"
            number += 1
        }
        let copy = VillageBot(name: name, prompt: original.prompt, voice: original.voice,
                              personality: original.personality, notifications: false, voiceRate: original.voiceRate,
                              language: original.language, specialty: original.specialty, responsibility: original.responsibility,
                              traits: original.traits)
        updated.append(copy)
        do {
            try MigratedAppData.shared.saveVillageBots(JSONEncoder().encode(updated))
            VillageHistory.shared.created(copy)
            speechBox.stop()
            notice = nil
            editingBot = copy
        } catch {
            AppDiagnostics.record(error)
            notice = "Kopien kunne ikke gemmes. Prøv igen."
        }
    }

    private func restoreBot() {
        guard let deletedBot, var bots = try? VillageBot.listRecovering(from: savedBots),
              !bots.contains(where: { $0.id == deletedBot.id }), bots.count < 10 else {
            notice = "Botten kunne ikke gendannes. Tjek, om der er plads på holdet."
            return
        }
        bots.insert(deletedBot, at: min(deletedIndex, bots.count))
        do {
            try MigratedAppData.shared.saveVillageBots(JSONEncoder().encode(bots))
            VillageHistory.shared.restored(deletedBot.id)
            self.deletedBot = nil
            notice = nil
        } catch { AppDiagnostics.record(error); notice = "Botten kunne ikke gendannes." }
    }
}
