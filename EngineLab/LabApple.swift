import Foundation
import FoundationModels
import PhoneAgentCore

@available(iOS 26.0, *)
@Generable
private struct LabVerdict {
    @Guide(description: "True only when all requested work is supported by evidence.")
    var pass: Bool
    @Guide(description: "Empty string for pass. Otherwise the specific unresolved problem, in Danish.")
    var issue: String
}

@MainActor enum LabApple {
    static var ready: Bool {
        guard #available(iOS 26.0, *) else { return false }
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static func review(_ prompt:String, _ rules:String) async throws -> String {
        guard #available(iOS 26.0, *), ready, rules == AgentResultReview.rules else {
            throw PhoneAgentError.invalid("Apples lokale kontrol er ikke tilgængelig.")
        }
        try Task.checkCancellation()
        let session = LanguageModelSession(instructions:rules)
        let result = try await session.respond(to:prompt, generating:LabVerdict.self,
            options:GenerationOptions(maximumResponseTokens:256))
        try Task.checkCancellation()
        return String(decoding:try JSONSerialization.data(withJSONObject:[
            "pass":result.content.pass as Any, "issue":result.content.issue as Any
        ]),as:UTF8.self)
    }
}
