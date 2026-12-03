import Foundation

@MainActor enum AssistantPhotoComposer {
    static func compose(_ observation: AgentChatPhotoReply.Result, question: String, model: String,
                        provider: AgentReplyDriver.Provider, instructions: String,
                        history: [PhoneModels.ChatExchange]) async throws -> AgentChatPhotoReply.Result {
        if case .phone = provider, !PhoneModels.isReady(model) { return observation }
        let prompt = AssistantSpecialistHandoff.prompt(question: question, observation: observation.text, source: observation.model)
        // A full question always wins over a partial/missing evidence payload.
        guard prompt != question else { return observation }
        let driver = AgentReplyDriver(provider: provider, model: model)
        let text = try await driver.respond(to: prompt, original: question,
            instructions: AssistantSpecialistHandoff.evidenceRule + "\n" + instructions,
            history: history, usesTools: false, showsPartialText: false) { _ in }
        let source: String
        let label: String
        switch provider {
        case .phone: source = "iPhone"; label = PhoneModels.textModelName(model)
        case .computer: source = "PC"; label = model
        case .cloud, .chatCloud: source = "Cloud"; label = model
        }
        return .init(text: text, source: source, model: label + " · billedanalyse: " + observation.model)
    }
}

extension AgentPhoneChat {
    func photoComposer(question: String, language: String) -> ((AgentChatPhotoReply.Result) async throws -> AgentChatPhotoReply.Result)? {
        guard keepHistory else { return nil }
        let provider: AgentReplyDriver.Provider
        if source == .phone { provider = .phone }
        else if source == .pc, let api { provider = .computer(api) }
        else if source == .composio { provider = .cloud }
        else { return nil }
        let model = currentModel
        let instructions = OfflineStudio.companionInstructions(for: bot)
            + (language == "en-US" ? "\nReply in English." : "\nSvar på dansk.")
            + AgentChatPreferences.instructions(for: bot.id, question: question)
        let history = turns.filter { !$0.reply.isEmpty && $0.imageName == nil && $0.agentAction == nil }.suffix(3)
            .map { PhoneModels.ChatExchange(prompt: $0.prompt, reply: $0.reply).excerpt(promptLimit: 220, replyLimit: 400) }
        return { observation in
            try await AssistantPhotoComposer.compose(observation, question: question, model: model,
                provider: provider, instructions: instructions, history: history)
        }
    }
}

extension ChatView {
    func photoComposer(question: String, route: ResolvedRoute) -> ((AgentChatPhotoReply.Result) async throws -> AgentChatPhotoReply.Result)? {
        let provider: AgentReplyDriver.Provider
        let model: String
        switch route.source {
        case .phone: provider = .phone; model = route.modelID ?? phoneModel
        case .pc:
            guard let pc = api as? LiveAPI else { return nil }
            provider = .computer(pc); model = route.modelID ?? pcDefaultModelID
        case .openrouter, .nvidia, .composio, .openAI, .anthropic:
            guard let id = route.modelID else { return nil }
            provider = .chatCloud(route.source, api as? LiveAPI); model = id
        case .grok: return nil
        }
        let instructions = PhonePromptCache.instructions + (aiLanguage.lowercased().hasPrefix("en") ? "\nReply in English." : "\nSvar på dansk.")
            + AgentChatPreferences.instructions(for: preferenceOwnerID, question: question)
        let history = turns.filter { !$0.reply.isEmpty && $0.imageRequest != true }.suffix(3)
            .map { PhoneModels.ChatExchange(prompt: $0.prompt, reply: $0.reply).excerpt(promptLimit: 220, replyLimit: 400) }
        return { observation in
            try await AssistantPhotoComposer.compose(observation, question: question, model: model,
                provider: provider, instructions: instructions, history: history)
        }
    }
}
