
import Foundation

@main struct AgentPrivateKnowledgeChecks {
    static func main() throws {
        let first = UUID()
        let other = UUID()
        let active = AgentPrivateKnowledge.Entry(title: "Kortsamling", keywords: "japanske kort, pikachu",
                                                 detail: "Privat mål: max 850 kr.")
        let inactive = AgentPrivateKnowledge.Entry(title: "Ikke med", keywords: "pikachu",
                                                   detail: "Må aldrig komme med", enabled: false)
        let book = AgentPrivateKnowledge.Book(owner: first, entries: [active, inactive])
        let data = try JSONEncoder().encode(book)
        let restored = try JSONDecoder().decode(AgentPrivateKnowledge.Book.self, from: data)
        precondition(restored == book && restored.verified(for: first))
        precondition(restored.context(for: first, message: "Vurder mine japanske kort!", localConversation: true).contains("850 kr."))
        let prompt = restored.context(for: first, message: "Pikachu!", localConversation: true)
        precondition(prompt.contains("850 kr.") && !prompt.contains("Må aldrig"))
        precondition(restored.context(for: first, message: "Pikachus", localConversation: true).isEmpty)
        precondition(restored.context(for: other, message: "Pikachu", localConversation: true).isEmpty)
        precondition(restored.context(for: first, message: "Pikachu", localConversation: false).isEmpty)
        let invalid = AgentPrivateKnowledge.Book(owner: first, entries: [active, active])
        precondition(!invalid.verified(for: first))
        let prompts = ["Mit kort er Pikachu PSA 9"] + (1...24).map { "Dag \($0)" }
        let indices = AgentPrivateKnowledge.historyIndices(prompts: prompts,
            replies: Array(repeating: "Svar", count: prompts.count), question: "Hvad var graden på Pikachu?")
        precondition(indices == [0, 21, 22, 23, 24])
        print("PASS: owner isolation, opt-out, exact keywords, local-only notes, reopening and bounded long-context recall")
    }
}
