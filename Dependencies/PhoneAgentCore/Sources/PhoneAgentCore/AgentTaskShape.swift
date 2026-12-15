import Foundation

/// A complexity hint for the existing loop. Kilde's SelectedWork.words and
/// Plan.opdater are applied to the user's turn, never to the contents of a file.
/// This can suppress needless planning, but cannot select or authorize a call.
enum AgentTaskShape: String {
    case direct, clarification, continuation, single, multi
    /// One quoted passage and an optional target language. No files, additional
    /// operations or references to earlier messages can enter this shortcut.
    static func quotedWriting(_ text: String) -> Bool {
        AgentChatIntent.quotedWriting(text)
    }
    static func classify(_ task: AgentRecord, required: Set<String> = []) -> Self {
        guard task.contextOnlyTurn != true, task.readOnlyTurn != true, task.editKind == nil,
              task.isSharedExcerpt != true, task.pending == nil, task.clarifications.isEmpty,
              (task.revision ?? 0) == 0, task.currentReceipts.isEmpty else { return .continuation }
        let supplied = task.hasSharedFile == true || task.photoInput != nil || task.filePassageIndex?.isEmpty == false
        let text = task.goal.lowercased()
        if required.isEmpty && !supplied && task.context.isEmpty && !task.requiresEvidence &&
            task.requiresArtifact != true && quotedWriting(text) { return .direct }
        let intent = AgentChatIntent.classify(text, hasSharedMaterial: supplied)
        if required.isEmpty && !supplied && task.context.isEmpty && task.requiresArtifact != true &&
            !task.requiresEvidence && text.range(of: #"^(?:forklar|beskriv|hvad er) forskellen (?:på|mellem) "#, options: .regularExpression) != nil &&
            text.range(of: #"\b(?:nu|aktuelt|seneste|undersøg|søg|find|tjek|beregn|læs|send|gem|opret|i dag|mine)\b|://"#, options: .regularExpression) == nil {
            return .direct
        }
        if required.isEmpty && !supplied && (intent == .conversation ||
            (task.context.isEmpty && AgentIntent.inlineWriting(text))) { return .direct }
        if intent == .clarifyWeather && required.isEmpty { return .clarification }
        var terms = Set(text.split { !$0.isLetter }.map(String.init))
        if AgentIntent.forbidsSavedArtifact(text) { terms.subtract(["gem","save"]) }
        let stages: [Set<String>] = [
            ["læs","tjek","find","hent","søg","undersøg","gennemgå","gennemse","read","check","search","research"],
            ["regn","beregn","udregn","omregn","total","samlet","samlede","billigst","billigste","calculate","convert"],
            ["sammenhold","sammenlign","sortér","sorter","analysér","analyser","vurder","prioritér","compare","choose"],
            ["gem","opret","læg","lever","aflever","send","påmind","tilføj","save","deliver","create","schedule","send"],
            ["skriv","udkast","kladde","forslag","anbefaling","anbefal","foreslå","draft","recommend"]
        ]
        let operations = stages.filter { !$0.isDisjoint(with: terms) }.count
        let save = task.requiresArtifact == true && !AgentIntent.forbidsSavedArtifact(in: task)
        if supplied && AgentDelivery(task, required:required).assessment { return .multi }
        if required.count > 1 || (save && (!required.isEmpty || supplied || !task.context.isEmpty)) ||
           task.photoInput != nil || operations >= 2 ||
           AgentMailEvidence.expectsConnectedThread(task) || AgentCostEvidence.unreadSources(in: task) != nil ||
           !terms.isDisjoint(with: ["planlæg","planlægge","sammenlign","sammenholde","sammenhold","compare","planlægning"]) ||
           (operations > 0 && !terms.isDisjoint(with: ["derefter","bagefter","herefter","dernæst","then","kilder","dokumentér"])) {
            return .multi
        }
        // Uncertain requests still go to the normal tool-enabled model.
        return .single
    }
}
