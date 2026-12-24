import Foundation
import PhoneAgentCore

/// Updates are scoped to one owner and one Page revision. The normal agent loop chooses the steps.
@MainActor enum AssistantPageUpdates {
    static func checkDue() async {
        guard !Task.isCancelled, !LocalCompute.isRunning, LocalCompute.queuedCount == 0 else { return }
        do {
            for page in try await AssistantPageStore.shared.due().prefix(2) {
                try Task.checkCancellation()
                guard !LocalCompute.isRunning, LocalCompute.queuedCount == 0 else { return }
                // Failed attempts are recorded on the Page by refresh.
                _ = try? await refresh(id: page.id, owner: page.owner, scheduled: true, expectedInstanceID: page.instanceID)
            }
        } catch is CancellationError {
            return
        } catch {
            AppDiagnostics.record(error)
        }
    }

    static func refresh(id: String, owner: UUID, scheduled: Bool = false, expectedInstanceID: UUID? = nil) async throws {
        let pages = AssistantPageStore.shared
        guard let claim = try await pages.claim(id: id, owner: owner, scheduled: scheduled, expectedInstanceID: expectedInstanceID) else {
            if scheduled { return }
            throw PhoneAgentError.active
        }
        let content: AssistantPage.Content
        do {
            guard PhoneAgentToolAccess.allowed(scheduled ? "set_page_schedule" : "update_page", owner: owner) else {
                throw PhoneAgentError.invalid("AI’en har ikke lov til at læse og opdatere Pages. Din gemte side er bevaret.")
            }
            content = try await proposedContent(for: claim.page)
            try Task.checkCancellation()
            guard PhoneAgentToolAccess.allowed(scheduled ? "set_page_schedule" : "update_page", owner: owner) else { throw PhoneAgentError.missing }
        } catch {
            let reason = error is CancellationError ? "Opdateringen blev afbrudt. Sidste resultat er bevaret." : error.localizedDescription
            try await pages.finish(claim, content: nil, message: reason)
            throw error
        }
        let updated = try await pages.finish(claim, content: content, message: "Sideindholdet blev kontrolleret og gemt.")
        guard let run = updated.runs.first(where: { $0.id == claim.runID }), run.state == .completed else {
            throw PhoneAgentError.invalid(updated.runs.first { $0.id == claim.runID }?.message ?? "Siden blev ikke opdateret.")
        }
    }

    private static func proposedContent(for page: AssistantPage) async throws -> AssistantPage.Content {
        let owner = page.owner
        let knownBot = owner == ChatView.mainPreferenceOwnerID ||
            ((try? MigratedAppData.shared.loadBots().get()) ?? []).contains(where: { $0.id == owner })
        guard knownBot, owner != VillageBot.lumiID, PhoneAgentToolAccess.allowed("update_page", owner: owner) else {
            throw PhoneAgentError.invalid("Denne AI har ikke længere adgang til Pages.")
        }
        guard let request = page.schedule?.updatePrompt ?? page.refreshPrompt, !request.isEmpty else {
            throw PhoneAgentError.invalid("Tilføj en opdateringsinstruktion til siden først.")
        }
        let model = PhoneModels.readyTextModel(for: owner)
        guard PhoneModels.isReady(model) else { throw PhoneAgentError.invalid("Hent en lokal chatmodel, før siden opdateres.") }

        let permitted: Set<String> = ["tool_help", "date", "calculator", "web_search", "web_read", "receipt_read", "get_page"]
        let catalog = PhoneAgentToolAccess.catalog(owner: owner).filter { permitted.contains($0.name) } + [
            .init("update_page", "Klargør siden ud fra friske data. input: prepare", changesData: true, inputSources: ["get_page"])
        ]
        let store = try AgentTaskStore()
        let loop = PhoneAgentLoop(store: store)
        var record = AgentRecord(owner: owner, goal: request + "\nOpdatér denne Page.", model: model,
            context: "Page-ID: \(page.id), version \(page.version). Kald get_page med id'et før et forslag.",
            instructions: "Hent friske offentlige data eller beregn den ønskede værdi. Kald så update_page med input prepare.")
        record.requiresEvidence = true
        record.requiresArtifact = true
        try store.save(record)
        let taskID = record.id
        let result = try await loop.run(taskID, tools: catalog, model: { prompt, instructions in
            try await AssistantPageTools.refreshTurn(page: page, request: request,
                task: store.load(taskID, owner: owner), prompt: prompt, instructions: instructions,
                canReadWeb: catalog.contains { $0.name == "web_read" }) { text, rules in
                try await PhoneAgentCoordinator.infer(model: model, cloud: nil, prompt: text,
                                                      instructions: rules, objectReply: true)
            }
        }, execute: { call, task in
            try await PhoneAgentMCP.call(call, task: task, specs: catalog) { call, task in
                guard PhoneAgentToolAccess.allowed(call.tool, owner: owner) else { throw PhoneAgentError.missing }
                switch call.tool {
                case "get_page":
                    return .init(call: call, output: try AssistantPageTools.pageState(page), verified: true)
                case "update_page":
                    _ = try AssistantPageTools.preparedUpdate(call, task: task, page: page)
                    return .init(call: call, output: "Forslaget til \(page.id) er kontrolleret og afventer den samlede opdatering.", verified: true, changesData: true)
                default:
                    return try await PhoneAgentTools.execute(call, task: task, store: store)
                }
            }
        }, validate: { call, task in
            guard PhoneAgentToolAccess.allowed(call.tool, owner: owner) else { throw PhoneAgentError.missing }
            if call.tool == "get_page" {
                guard call.input.trimmingCharacters(in: .whitespacesAndNewlines) == page.id else { throw PhoneAgentError.missing }
            } else if call.tool == "update_page" {
                guard !task.currentReceipts.contains(where: { $0.tool == "update_page" && $0.verified && $0.id != call.id }) else {
                    throw PhoneAgentError.invalid("Forslaget er allerede klargjort. Afslut med dens kvittering.")
                }
                _ = try AssistantPageTools.preparedUpdate(call, task: task, page: page)
            } else { try PhoneAgentTools.validate(call, task: task) }
        }, useMemory: false, requiredReads: ["get_page"],
           compactProfile: PhoneSpecialistRouter.usesCompactPrompt(model))
        guard result.state == .completed,
              let receipt = result.currentReceipts.last(where: { $0.tool == "update_page" && $0.verified }),
              let call = result.calls.first(where: { $0.id == receipt.id }) else {
            let reason = result.currentReceipts.last(where: { !$0.verified })?.output
                ?? (result.state == .completed ? "Der kom ingen kvittering for Page-opdateringen." : result.message)
            if reason.contains("ikke et gyldigt opgavesvar") {
                throw PhoneAgentError.invalid("Modellens svar kunne ikke bruges. Prøv en kortere instruktion med en konkret kilde eller beregning.")
            }
            throw PhoneAgentError.invalid(String(reason.prefix(700)))
        }
        return try AssistantPageTools.decode(AssistantPageTools.Update.self, call.input).content
    }

}
