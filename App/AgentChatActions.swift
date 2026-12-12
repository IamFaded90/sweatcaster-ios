import SwiftUI

struct AgentChatAction: Codable {
    enum Kind: Codable {
        case gmailReply
        case bookingRequest
        case phone(AgentPhoneActionCard.Request)
        case shopping(AgentShoppingRequest)
        case unitPrice(String)
        case today
        case preference
        case workflow(String)
        case appointmentCheck
        case meetingPrep
        case mailReminder
        case followups
        case agentEmail(AgentEmailRequest)
        case instagramPost
        case instagramAccount
        case instagramPlans
        case traderaWatch
        case traderaWatches
    }

    let kind: Kind
    var receipt: String?
    var receiptLink: URL?
    var mailDraft: AgentGmailReply.StoredDraft? = nil
    var instagramDraft: AgentInstagramDraft? = nil

    var title: String {
        switch kind {
        case .gmailReply: "Svar på mail"
        case .bookingRequest: "Bed om en tid"
        case .phone: "Handling på iPhone"
        case .shopping: "Indkøbsliste"
        case .unitPrice: "Sammenlign tilbud"
        case .today: "Dagens overblik"
        case .preference: "Dine præferencer"
        case .workflow(let title): title
        case .appointmentCheck: "Tjek aftale"
        case .meetingPrep: "Forbered din aftale"
        case .mailReminder: "Påmindelse fra Gmail"
        case .followups: "Følg op på mail"
        case .agentEmail(let request): request.title
        case .instagramPost: "Instagram-opslag"
        case .instagramAccount: "Instagram-konto"
        case .instagramPlans: "Planlagte Instagram-opslag"
        case .traderaWatch: "Hold øje med prisen"
        case .traderaWatches: "Mine prisvagter"
        }
    }

    var canFollowUp: Bool {
        switch kind {
        case .gmailReply, .bookingRequest, .phone, .mailReminder, .agentEmail, .instagramPost, .instagramAccount,
             .instagramPlans, .traderaWatch, .traderaWatches: true
        case .today, .preference, .workflow, .appointmentCheck, .meetingPrep, .followups, .unitPrice: false
        case .shopping: true
        }
    }
}

enum AgentMailRevision {
    private static let day = #"mandag|tirsdag|onsdag|torsdag|fredag|lørdag|søndag"#
    private static let time = #"(?:\s+(?:kl(?:okken)?\.?\s*)?\d{1,2}(?:(?:[.:])\d{2})?(?:\s*(?:om formiddagen|om eftermiddagen|om aftenen))?)?"#

    static func matches(_ instruction: String) -> Bool {
        let text = AgentActionIntent.normalize(instruction)
        if ["gør det kortere", "gør svaret kortere", "gør kladden kortere", "skriv det kortere"].contains(text) { return true }
        return text.hasPrefix("ret kladden, så der står ") || text.hasPrefix("skriv i stedet, at ")
            || text.range(of: "^("+day+")"+time+#"\s+i stedet\b"#, options: .regularExpression) != nil
    }

    static func apply(_ instruction: String, to body: String) -> String? {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if let prefix = ["ret kladden, så der står ", "skriv i stedet, at "].first(where: { lower.hasPrefix($0) }) {
            let replacement = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            guard !replacement.isEmpty else { return nil }
            let sentence = replacement.prefix(1).uppercased() + replacement.dropFirst()
            return "Hej,\n\n" + sentence + (sentence.last?.isPunctuation == true ? "" : ".") + "\n\nVenlig hilsen"
        }
        var result = body
        if let change = lower.range(of: " i stedet"), lower.range(of: "^("+day+")"+time+"$", options: .regularExpression,
                                                                range: lower.startIndex..<change.lowerBound) != nil {
            let replacement = String(lower[..<change.lowerBound])
            let pattern = try? NSRegularExpression(pattern: #"(?i)\b(?:"# + day + #")\b"# + time)
            let matches = pattern?.matches(in: body, range: NSRange(body.startIndex..., in: body)) ?? []
            guard matches.count == 1, let match = Range(matches[0].range, in: body) else { return nil }
            let newText = body[match].first?.isUppercase == true
                ? replacement.prefix(1).uppercased() + replacement.dropFirst() : replacement
            result.replaceSubrange(match, with: newText)
        }
        if lower.contains("kortere") {
            result = result.replacingOccurrences(of: #"(?im)^Jeg (?:vil|ville) (?:bare )?(?:lige )?skrive (?:for at sige, at |at )"#,
                                                 with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\bpasser mig fint\b"#, with: "passer fint", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\bdet kan jeg godt\b"#, with: "det kan jeg", options: .regularExpression)
            if let breakIndex = result.range(of: "\n\n"), breakIndex.upperBound < result.endIndex {
                let index = breakIndex.upperBound
                result.replaceSubrange(index...index, with: result[index].uppercased())
            }
        }
        return result == body ? nil : result
    }
}

extension AgentPhoneChat {
    func loadModels(preferSetting: Bool = false) {
        let available = PhoneModels.textOptions.filter { PhoneModels.isReady($0.id) }
            .map { Model(id: $0.id, title: $0.name) }
        models = available
        let ids = Set(available.map(\.id))
        let preferred = PhoneModels.selectionID(for: preferredModel)
        let remembered = PhoneModels.selectionID(for: rememberedModel)
        selectedModel = PhoneModels.selectionID(for: selectedModel)
        if preferSetting && ids.contains(preferred) && preferred != remembered {
            selectedModel = preferred
            rememberedModel = preferred
        } else if !ids.contains(selectedModel) {
            selectedModel = if ids.contains(remembered) { remembered }
            else if ids.contains(preferred) { preferred }
            else { available.first?.id ?? "" }
        }
    }

    @ViewBuilder func agentChatEntry(_ turn: PrivateChatTurn) -> some View {
        if turn.agentAction == nil {
            let displayTurn = agentChatDisplayTurn(turn)
            turnCard(displayTurn)
        }
        else { agentActionCard(turn).id(turn.id) }
    }

    private func agentChatDisplayTurn(_ turn: PrivateChatTurn) -> PrivateChatTurn {
        guard turn.replyCard == nil, turn.documentSources == nil else { return turn }
        var displayTurn = turn
        displayTurn.reply = AgentReplyDriver.displayText(turn.reply)
        return displayTurn
    }

    var agentShortcutsSheet: some View {
        NavigationStack {
            List {
                Section("Mail og aftaler") { agentEverydayShortcuts }
                Section("Indkøb") {
                    agentShortcut("Se indkøbslisten", icon: "cart") { startAgentAction(.action(.shopping(.view)), prompt: "Vis indkøbslisten") }
                    agentShortcut("Tilføj varer", icon: "cart.badge.plus") { startActionDraft("Lav en indkøbsliste med ") }
                    agentShortcut("Sammenlign to tilbud", icon: "tag") { startActionDraft("Hvad er billigst: ") }
                }
                Section("Skærmhjælp og PC") { agentComputerShortcuts }
                Section("Projekter og salg") { advancedAgentShortcuts }
                Section("Prøv to og vælg") {
                    agentShortcut("Stemme", icon: "waveform") { startTasteTest(.voice) }
                    agentShortcut("Billedstil", icon: "photo") { startTasteTest(.imageStyle) }
                    agentShortcut("Landsbyfigur", icon: "person.crop.square") { startTasteTest(.figure) }
                }
            }
            .scrollContentBackground(.hidden)
            .listRowSpacing(12)
            .listStyle(.insetGrouped)
            .background { FadedBackground() }
            .navigationTitle("Giv mig en opgave")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Luk") { showAgentShortcuts = false } }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var agentEverydayShortcuts: some View {
        Group {
            agentShortcut("Dagens overblik", icon: "sun.max") {
                startAgentAction(.action(.today), prompt: "Hvad skal jeg nå i dag?")
            }
            agentShortcut("Forbered næste aftale", icon: "calendar.badge.clock") {
                startAgentAction(.action(.meetingPrep), prompt: "Forbered min næste aftale")
            }
            agentShortcut("Ret en flyttet aftale", icon: "calendar.badge.clock") {
                startAgentAction(.appointmentChange, prompt: "Ret en flyttet aftale")
            }
            agentShortcut("Følg op på mails", icon: "envelope.badge") {
                startAgentAction(.action(.followups), prompt: "Hvad venter jeg svar på?")
            }
            agentShortcut("Ryd op i Gmail", icon: "tray.full") {
                startAgentAction(.gmailCleanup, prompt: "Ryd op i Gmail")
            }
            agentShortcut("Svar på mail", icon: "envelope") { startActionDraft("Svar ") }
            agentShortcut("Agentens e-mail", icon: "at") {
                startAgentAction(.action(.agentEmail(.address)), prompt: "Opret din egen e-mail")
            }
            agentShortcut("Find tid i kalenderen", icon: "calendar") { startActionDraft("Find en ledig time ") }
            agentShortcut("Lav en påmindelse", icon: "checklist") { startActionDraft("Mind mig om at ") }
            agentShortcut("Sæt en alarm", icon: "alarm") { startActionDraft("Sæt en alarm ") }
            agentShortcut("Hvad husker du om mig?", icon: "person.text.rectangle") {
                startAgentAction(.showPreferences, prompt: "Hvad husker du om mig?")
            }
        }
    }

    func agentShortcut(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            guard selectedAgentShortcut == nil else { return }
            selectedAgentShortcut = action
            showAgentShortcuts = false
        } label: {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(palette.card.opacity(0.65))
    }

    func runSelectedAgentShortcut() {
        let action = selectedAgentShortcut
        selectedAgentShortcut = nil
        action?()
    }

    private func startActionDraft(_ text: String) {
        if cleanDraft.isEmpty {
            draft = text
        } else if !draft.lowercased().hasPrefix(text.lowercased()) {
            if text.count + draft.count <= (web ? 500 : 1_200) {
                draft = text + draft
            } else {
                notice = "Din kladde er bevaret. Forkort den for at tilføje genvejen."
            }
        }
        composerFocused = true
    }

    func chatIntent(_ message: String) -> AgentActionIntent? {
        guard keepHistory, !web, !answerAsCard, nextDocument == nil else { return nil }
        if editableMailTurn() != nil, AgentMailRevision.matches(message) { return .reviseMail(message) }
        guard let intent = AgentActionIntent.match(message) else { return nil }
        if case .scheduleInstagram = intent, editableInstagramTurn() == nil { return nil }
        if case .resume(let topic) = intent, !topic.isEmpty, matchingAgentAction(topic) == nil { return nil }
        return intent
    }

    private func editableMailTurn() -> PrivateChatTurn? {
        // Keep follow-up corrections tied to the task currently visible in this conversation.
        turns.last { $0.id == openAgentAction && $0.agentAction?.receipt == nil && $0.agentAction?.mailDraft != nil }
    }

    private func editableInstagramTurn() -> PrivateChatTurn? {
        let drafts = turns.filter { turn in
            guard case .instagramPost? = turn.agentAction?.kind else { return false }
            return turn.agentAction?.receipt == nil && turn.agentAction?.instagramDraft?.approvedPC == nil
        }
        return drafts.first(where: { $0.id == openAgentAction }) ?? drafts.last
    }

    private func matchingAgentAction(_ topic: String) -> PrivateChatTurn? {
        let words = AgentActionIntent.topicWords(topic)
        return turns.last { turn in
            guard turn.agentAction?.canFollowUp == true else { return false }
            return words.isEmpty || !words.isDisjoint(with: AgentActionIntent.topicWords(AgentActionIntent.normalize(turn.prompt)))
        }
    }

    func startAgentAction(_ intent: AgentActionIntent, prompt: String) {
        if handsFree { stopVoice() }
        composerFocused = false
        appleDictation.stop()
        if cleanDraft == prompt { draft = "" }
        notice = nil
        switch intent {
        case .milestone(let kind):
            interactiveTool = .milestone(kind, prompt)
        case .appointmentChange:
            interactiveTool = .appointmentChange(prompt)
        case .gmailCleanup:
            interactiveTool = .gmailCleanup(prompt)
        case .pcRepair:
            interactiveTool = .pcRepair(prompt)
        case .agentComputer(let goal):
            interactiveTool = .agentComputer(goal)
        case .phoneScreen:
            interactiveTool = .phoneScreen(prompt)
        case .sales:
            interactiveTool = .sales(prompt)
        case .surprise:
            interactiveTool = .surprise(prompt)
        case .builtTools:
            interactiveTool = .builtTools(["vis agentværktøjer", "mine agentværktøjer"].contains(prompt.lowercased()) ? "" : prompt)
        case .windowHelp:
            interactiveTool = .window(prompt)
        case .chooseTaste:
            showTasteChoices = true
        case .taste(let request):
            presentTasteTest(request)
        case .action(.unitPrice(let result)):
            addAgentAction(prompt, kind: .unitPrice(result), receipt: result)
        case .action(let kind):
            addAgentAction(prompt, kind: kind, receipt: nil)
        case .scheduleInstagram(let timing):
            guard let turn = editableInstagramTurn() else { break }
            instagramPlanRequest = .init(turn: turn.id, timing: timing)
            openAgentAction = turn.id
            notice = "Tidspunktet er udfyldt. Gennemgå opslaget, og tryk på Planlæg opslag."
        case .resume(let topic):
            if let existing = matchingAgentAction(topic) {
                agentActionRefresh = UUID()
                openAgentAction = existing.id
            } else {
                notice = "Jeg fandt ingen gemt opgave, der passer. Skriv den gerne igen."
            }
        case .reviseMail(let instruction):
            guard let turn = editableMailTurn(), let saved = turn.agentAction?.mailDraft else { break }
            if let revision = AgentMailRevision.apply(instruction, to: saved.body) {
                updateAgentDraft(turn.id, draft: .init(pcID: saved.pcID, messageID: saved.messageID,
                                                     threadID: saved.threadID, recipient: saved.recipient, body: revision))
                notice = "Kladden er opdateret. Se den igennem før du sender."
            } else {
                notice = "Jeg kunne ikke rette kladden sikkert. Skriv ‘Skriv i stedet, at …’ eller ret teksten i kortet."
            }
        case .remember(let value):
            AgentChatPreferences.remember(value, for: bot.id)
            addAgentAction(prompt, kind: .preference, receipt: "Det husker jeg. Ønsket gælder hos " + bot.name + ".")
        case .rememberForAll(let value):
            AgentChatPreferences.remember(value)
            addAgentAction(prompt, kind: .preference, receipt: "Gemt som fælles ønske til dine agenter.")
        case .showPreferences:
            addAgentAction(prompt, kind: .preference, receipt: nil)
        case .clearPreferences:
            AgentChatPreferences.clear(for: bot.id)
            addAgentAction(prompt, kind: .preference, receipt: "Dine personlige ønsker hos " + bot.name + " er fjernet.")
        case .clearSharedPreferences:
            AgentChatPreferences.clear()
            addAgentAction(prompt, kind: .preference, receipt: "Dine fælles ønsker er fjernet.")
        }
        saveDraft()
    }

    func addAgentAction(_ prompt: String, kind: AgentChatAction.Kind, receipt: String?, source: String = "iPhone", link: URL? = nil) {
        var turn = PrivateChatTurn(prompt: prompt, reply: receipt ?? "", source: source, botID: bot.id)
        turn.agentAction = AgentChatAction(kind: kind, receipt: receipt, receiptLink: link)
        turns.append(turn)
        persistChatTurn(turn)
        openAgentAction = turn.id
    }

    func persistChatTurn(_ turn: PrivateChatTurn) {
        guard keepHistory, turn.botID == bot.id else { return }
        do {
            var saved = MigratedAppData.shared.regularStudioTurns()
            if let index = saved.firstIndex(where: { $0.id == turn.id }) { saved[index] = turn }
            else { saved.append(turn) }
            try MigratedAppData.shared.saveRegularStudioTurns(saved)
        } catch {
            AppDiagnostics.record(error)
            notice = "Opgaven vises her, men kunne ikke gemmes i samtalen."
        }
    }

    func finishAgentAction(_ id: UUID, receipt: String, link: URL? = nil) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].agentAction?.receipt = receipt
        turns[index].agentAction?.receiptLink = link
        turns[index].agentAction?.mailDraft = nil
        turns[index].agentAction?.instagramDraft = nil
        turns[index].reply = receipt
        persistChatTurn(turns[index])
    }

    func updateAgentDraft(_ id: UUID, draft: AgentGmailReply.StoredDraft?) {
        guard let index = turns.firstIndex(where: { $0.id == id }), let action = turns[index].agentAction,
              action.receipt == nil, action.mailDraft != draft else { return }
        turns[index].agentAction?.mailDraft = draft
        persistChatTurn(turns[index])
    }

    private func saveInstagramDraft(_ id: UUID, draft: AgentInstagramDraft) {
        guard let index = turns.firstIndex(where: { $0.id == id }), let action = turns[index].agentAction,
              action.receipt == nil, action.instagramDraft != draft else { return }
        turns[index].agentAction?.instagramDraft = draft
        persistChatTurn(turns[index])
    }

    private var trackedInstagramTurns: Set<UUID> {
        guard loaded, keepHistory, phase == .active, let api else { return [] }
        return Set(turns.compactMap { turn in
            guard let action = turn.agentAction, action.receipt == nil,
                  let draft = action.instagramDraft, draft.timing != nil,
                  draft.approvedPC == api.queueTargetID else { return nil }
            return turn.id
        })
    }

    var instagramPollingID: String {
        trackedInstagramTurns.isEmpty ? "" : (api?.queueTargetID ?? "") + bot.id.uuidString
    }

    func monitorInstagramReports() async {
        guard let api, !trackedInstagramTurns.isEmpty else { return }
        let query = [URLQueryItem(name: "bot_id", value: bot.id.uuidString)]
        while !Task.isCancelled && !trackedInstagramTurns.isEmpty {
            do {
                let jobs: AgentInstagramJobList = try await api.moduleJSON("composio/instagram/schedule", timeout: 20, query: query)
                try Task.checkCancellation()
                for job in jobs.items where job.completed && trackedInstagramTurns.contains(job.id) {
                    finishAgentAction(job.id, receipt: job.summary)
                    if job.reportText != nil { notice = "Instagram-opfølgningen ligger nu ved opslaget i chatten." }
                }
            } catch { if Task.isCancelled { return } }
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
        }
    }

    private func instagramCaption(_ subject: String) async throws -> String {
        guard !currentModel.isEmpty else { throw PhoneModelError.unavailable }
        let provider: AgentReplyDriver.Provider
        switch source {
        case .phone: provider = .phone
        case .composio: provider = .cloud
        case .pc:
            guard let api else { throw APIError.offline }
            provider = .computer(api)
        }
        let driver = AgentReplyDriver(provider: provider, model: currentModel)
        let wishes = AgentChatPreferences.instructions(for: bot.id, question: "Instagram", useChatStyle: false)
        return try await driver.respond(to: subject, original: subject, instructions:
            OfflineStudio.companionInstructions(for: bot) + wishes +
            "\nSkriv en kort dansk billedtekst til Instagram ud fra brugerens emne. Giv kun den færdige tekst.",
            history: [], usesTools: false, showsPartialText: false) { _ in }
    }

    @ViewBuilder func agentActionCard(_ turn: PrivateChatTurn) -> some View {
        if let action = turn.agentAction {
            VStack(alignment: .leading, spacing: 16) {
                AgentChatBubble(user: true, title: "Dig", pc: false) { Text(turn.prompt).textSelection(.enabled) }
                AgentChatBubble(user: false, title: bot.name + " · " + action.title, pc: turn.source == "PC") {
                    if let receipt = action.receipt {
                        Text(receipt).textSelection(.enabled)
                        if action.kind.isMailReply {
                            AgentResultActions(text: turn.prompt, contextID: turn.id, botName: bot.name)
                        }
                        if let link = action.receiptLink {
                            Link("Åbn samtalen i Gmail", destination: link).frame(minHeight: 44)
                            if (try? AgentPhoneMail.Store().load(turn.id)) == nil {
                                if let api, openAgentAction == turn.id {
                                    AgentGmailThreadStatus(api: api, requestID: turn.id, automaticallyChecks: true)
                                        .id(agentActionRefresh)
                                } else if api != nil {
                                    Button("Tjek om der er kommet svar", systemImage: "envelope.badge") { openAgentAction = turn.id }
                                        .frame(minHeight: 44)
                                }
                            }
                        }
                    } else if openAgentAction == turn.id {
                        agentActionContent(turn, action: action)
                    } else {
                        Button("Åbn opgaven", systemImage: "arrow.turn.down.right") { openAgentAction = turn.id }
                            .frame(minHeight: 44)
                    }
                }
            }
            .privacySensitive()
        }
    }

    @ViewBuilder private func agentActionContent(_ turn: PrivateChatTurn, action: AgentChatAction) -> some View {
        switch action.kind {
        case .shopping(let request):
            AgentShoppingCard(request: request, requestID: turn.id) { finishAgentAction(turn.id, receipt: $0) }
        case .unitPrice(let result):
            Text(result).textSelection(.enabled)
        case .gmailReply, .bookingRequest:
            gmailReplyCard(turn, action: action)
        case .phone(let request):
            AgentPhoneActionCard(request: request, botName: bot.name, botID: bot.id) { receipt in
                finishAgentAction(turn.id, receipt: receipt)
            }
        case .today:
            AgentTodayOverview(api: api, botName: bot.name)
        case .appointmentCheck:
            AgentAvailabilityCheck(api: api, prompt: AgentActionIntent.normalize(turn.prompt))
        case .meetingPrep:
            AgentMeetingPrep(prompt: turn.prompt)
        case .mailReminder:
            AgentMailReminderCard(api: api, prompt: turn.prompt, requestID: turn.id, botName: bot.name) { receipt in
                finishAgentAction(turn.id, receipt: receipt)
            }
        case .followups:
            AgentFollowupList(api: api)
        case .instagramPost:
            AgentInstagramPost(api: api, bot: bot, id: turn.id, prompt: turn.prompt,
                               draft: action.instagramDraft, suggest: instagramCaption,
                               requestedPlan: instagramPlanRequest, planApplied: { instagramPlanRequest = nil },
                               save: { saveInstagramDraft(turn.id, draft: $0) },
                               published: { finishAgentAction(turn.id, receipt: $0) })
                .id(api?.queueTargetID ?? "offline")
        case .instagramPlans:
            AgentInstagramPlanner(api: api, bot: bot).id(api?.queueTargetID ?? "offline")
        case .traderaWatch:
            AgentTraderaWatch(api: api, bot: bot, id: turn.id, prompt: turn.prompt, listOnly: false)
                .id(api?.queueTargetID ?? "offline")
        case .traderaWatches:
            AgentTraderaWatch(api: api, bot: bot, id: turn.id, prompt: turn.prompt, listOnly: true)
                .id(api?.queueTargetID ?? "offline")
        case .instagramAccount:
            AgentInstagramAccount(api: api, bot: bot) {
                startAgentAction(.action(.instagramPost), prompt: "Lav et Instagram-opslag")
            }
        case .agentEmail(let request):
            if let api {
                AgentEmailCard(api: api, bot: bot, request: request, prompt: turn.prompt)
                    .id(api.queueTargetID)
            } else {
                FadedDetailText("Forbind til din PC for at bruge agentens e-mail.")
            }
        case .preference:
            AgentPreferenceList(bot: bot)
        case .workflow:
            FadedDetailText("Der er endnu ingen kvittering for opgaven.")
        }
    }

    func saveDraft() {
        guard keepHistory, loaded else { return }
        let value = String(recoverableDraft.prefix(1200))
        if let draftPreview {
            draftPreview.save(value)
            return
        }
        guard value != MigratedAppData.shared.chatDraft(draftKey) else { return }
        do { try MigratedAppData.shared.saveChatDraft(value, sessionKey: draftKey) }
        catch { AppDiagnostics.record(error) }
    }

    func send() {
        guard !loadingPhoto else { return }
        guard taskFileImport == nil else { notice = "Vent til filerne er læst."; return }
        if nextDocument != nil, attachedPhoto != nil || imageRevision != nil {
            notice = "Send filerne og fotoet hver for sig."; return
        }
        defer { if usePhoneOnce && (running != nil || cleanDraft.isEmpty) { usePhoneOnce = false } }
        if imageRevision != nil {
            guard !AgentSkillLibrary.hasPhoneMethod(cleanDraft) else {
                notice = "Afslut billedredigeringen, før du bruger en iPhone-metode."
                return
            }
            reviseSelectedImage()
            return
        }
        if let attachedPhoto {
            sendPhoto(attachedPhoto)
            return
        }
        send(message: cleanDraft, source: source, model: currentModel, useWeb: web, asCard: answerAsCard)
    }
}

private struct AgentPreferenceList: View {
    let bot: VillageBot
    @State private var entries: [AgentChatPreferences.Entry] = []
    @State private var editing: AgentChatPreferences.Entry?
    @State private var draft = ""
    @State private var showEditor = false
    @State private var editNotice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if entries.isEmpty { Text("Du har endnu ingen gemte ønsker her.") }
            ForEach(entries, id: \.self) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.value)
                        Text(entry.bot == nil ? "Fælles for dine agenter" : "Kun " + bot.name)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        editing = entry
                        draft = entry.value
                        editNotice = nil
                        showEditor = true
                    } label: {
                        Image(systemName: "pencil").frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel("Redigér " + entry.value)
                    Button(role: .destructive) {
                        AgentChatPreferences.remove(entry)
                        entries = AgentChatPreferences.entries(for: bot.id)
                    } label: {
                        Image(systemName: "trash").frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel("Glem " + entry.value)
                }
            }
            if let editNotice { Text(editNotice).font(.footnote).foregroundStyle(.secondary) }
            FadedDetailText("Skriv fx “Svar mig fremover kort”. Skriv “Til alle agenter: Husk, at jeg foretrækker aftaler efter kl. 10” for at dele et ønske. Relevante ønsker følger med til den model, du vælger.")
        }
        .alert("Redigér ønske", isPresented: $showEditor) {
            TextField("Dit ønske", text: $draft)
            Button("Annuller", role: .cancel) {}
            Button("Gem") {
                if let editing, !AgentChatPreferences.replace(editing, with: draft) {
                    editNotice = "Ønsket blev ændret et andet sted. Åbn det igen."
                }
                entries = AgentChatPreferences.entries(for: bot.id)
            }.disabled(!(1...240).contains(draft.trimmingCharacters(in: .whitespacesAndNewlines).count))
        } message: {
            Text(editing?.bot == nil ? "Gælder for alle dine agenter. Højst 240 tegn." : "Gælder kun for \(bot.name). Højst 240 tegn.")
        }
        .onAppear { entries = AgentChatPreferences.entries(for: bot.id) }
    }
}
