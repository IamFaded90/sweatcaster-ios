import Foundation

extension ChatView {
    static let mainPreferenceOwnerID = UUID(uuidString: "e9d9ad43-820d-4761-92da-c69bf39feabe")!
    var preferenceOwnerID: UUID { selectedTaskAgent ?? Self.mainPreferenceOwnerID }

    func handlePreference(_ message: String) -> Bool {
        guard !demo, task == nil, let command = AgentChatPreferences.command(message) else { return false }
        let reply: String
        switch command {
        case .remember(let value, let shared):
            AgentChatPreferences.remember(value, for: shared ? nil : preferenceOwnerID)
            if let language = AgentReplyQuality.preferredLanguage(value) { aiLanguage = language == "en" ? "Engelsk" : "Dansk" }
            reply = "Gemt som " + (shared ? "fælles ønske til agenterne" : "ønske til denne chat")
                + ": " + value + ". Du kan rette det med en ny besked eller skrive ‘vis mine præferencer’."
        case .show:
            let values = AgentChatPreferences.entries(for: preferenceOwnerID)
            reply = values.isEmpty ? "Der er ingen gemte ønsker."
                : values.map { ($0.bot == nil ? "Fælles: " : "Denne chat: ") + $0.value }.joined(separator: "\n")
        case .clearPersonal:
            AgentChatPreferences.clear(for: preferenceOwnerID); reply = "Ønskerne til denne chat er glemt."
        case .clearShared:
            AgentChatPreferences.clear(); reply = "De fælles ønsker er glemt."
        }
        dictation.stop(); composerFocused = false; draft = ""; savedDraft = ""
        var turn = ChatTurn(prompt: message, createdAt: .now, agentOwnerID: preferenceOwnerID)
        turn.reply = reply; turn.source = "FadedAI · Præferencer"
        turns.append(turn); save()
        return true
    }
}
