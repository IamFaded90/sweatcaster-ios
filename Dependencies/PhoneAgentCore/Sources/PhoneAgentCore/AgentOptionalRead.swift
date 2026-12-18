import Foundation

/// A conversational hint need not prevent the selected phone model from
/// checking a calculation or date. Only a public-source request offers web.
/// The ordinary catalog, input validation and executor remain authoritative.
public enum AgentOptionalRead {
    private static let publicRequest = #"\b(?:på nettet|på internettet|offentlige kilder|officielle kilder|officielt websted|onlinekilder|public sources|official sources)\b"#

    public static func requestsSources(_ goal: String) -> Bool {
        goal.lowercased().range(of: publicRequest, options: .regularExpression) != nil
    }

    // Product identifiers are not quantities. Ignore articles ("en", "et")
    // when counting quantities in a mixed written/numeric request.
    static func quantities(_ text: String) -> Int {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { token in
            token.allSatisfy(\.isNumber) || (AgentDraftEvidence.countWords[String(token)] ?? 0) > 1
        }.count
    }

    public static func candidate(_ text: String) -> Bool {
        guard text.utf8.count <= 600, !text.isEmpty,
              AgentChatIntent.classify(text, hasSharedMaterial: false) == .conversation,
              !AgentContinuation.isIndependentGreeting(text, hasSharedMaterial: false),
              !AgentChatIntent.isAlphabetQuestion(text), !AgentChatIntent.selfServiceGuide(text),
              !AgentChatIntent.quotedWriting(text), !AgentChatIntent.proseOnly(text),
              !AgentMailEvidence.requested(in: text), AgentLanguage.meaning(in: text) == nil,
              text.range(of: #"[«»“”‘’"'\n\r@]|://|\b(?:uden|ikke|aldrig|offline|privat\w*|fortrolig\w*|hemmelig\w*|min|mit|mine|vores|mig|konto\w*|kalender\w*|kontakt\w*|besked\w*|vedhæft\w*|bilag\w*|adgang\w*|password|cpr|adresse\w*|telefon\w*|my|without|never|private|secret)\b"#,
                         options: [.regularExpression, .caseInsensitive]) == nil else { return false }
        // Avoid attaching tasks to routine definitions. A number is an
        // opportunity to check a value, never a command to calculate.
        return quantities(text) > 0 || requestsSources(text) ||
            text.range(of: #"(?i)\b(?:dato|ugedag|klokken|datoen|dags dato|date|weekday)\b"#, options: .regularExpression) != nil
    }

    public static func eligible(_ task: AgentRecord) -> Bool {
        task.cloudProvider == nil && task.isSharedExcerpt != true && task.hasSharedFile != true &&
            task.photoInput == nil && !task.hasIndexedFilePassages && task.messageNotes?.isEmpty != false &&
            task.readOnlyTurn != true && task.contextOnlyTurn != true && task.editKind == nil &&
            task.approved == nil && !task.hasUncertainChange &&
            task.clarifications.isEmpty && (task.revision ?? 0) == 0 &&
            ((task.calls.isEmpty && task.receipts.isEmpty && task.pending == nil && !task.executing) ||
                task.optionalReadOnly == true) &&
            !task.requiresEvidence && task.requiresArtifact != true && candidate(task.goal)
    }

    public static func allows(_ spec: AgentToolSpec) -> Bool {
        !spec.changesData && !spec.approval && spec.replaySafe &&
            ["date", "calculator", "web_search", "web_read"].contains(spec.name)
    }

    public static func allows(_ spec: AgentToolSpec, for task: AgentRecord) -> Bool {
        guard allows(spec), eligible(task) else { return false }
        if spec.name == "date" || spec.name == "calculator" { return true }
        // Never derive a web request from the conversation, memories or a URL.
        let text = task.goal.lowercased()
        return requestsSources(text) &&
            text.range(of: #"\d{5}|[#=:/_\\]|\b(?:jeg|du|din|dit|dine|han|hun|navn\w*|nøgle\w*|kode\w*|token\w*|person\w*|patient\w*|løn\w*|bank\w*|pin)\b"#,
                       options: .regularExpression) == nil
    }
}
