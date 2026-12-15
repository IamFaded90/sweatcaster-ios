import Foundation
import PhoneAgentCore
#if os(Linux)
import Glibc
#else
import Darwin
#endif

/// Development-only stdio bridge: no HTTP endpoint, account or model runtime added to iPhone.
@MainActor enum RealModelProbe {
    struct Fixture: Decodable {
        let goal: String
        let context: String
        let correction: String?
        let sourceFiles: [String: String]?
        let mailFixture: MailProbe?
        let cardFixture: CardProbe?
        let pauseAfterTool: String?
        let furtherCorrections: [String]?
        let compactProfile: Bool?
        let hasSharedFile: Bool?
        let sharedFileBodies: [String: String]?
    }
    static func send(_ value: [String:Any]) throws {
        print(String(decoding: try JSONSerialization.data(withJSONObject:value),as:UTF8.self)); fflush(stdout)
    }
    static func model(_ prompt: String, _ rules: String, history: [AgentModelExchange] = []) async throws -> String {
        try send(["event":"model", "prompt":prompt, "instructions":rules, "history":history.flatMap { [["role":"user","content":$0.prompt],["role":"assistant","content":$0.reply]] }])
        guard let line = readLine() else { throw PhoneAgentError.invalid("Model bridge closed") }
        let data = Data(line.utf8)
        // Answers are always JSON strings, even if the model prints a marker
        // verbatim. Only a separate transport object may signal truncation.
        if let answer = try? JSONDecoder().decode(String.self, from: data) { return answer }
        if let notice = try? JSONDecoder().decode([String:String].self, from: data),
           notice == ["generationError":"truncated"] {
            throw PhoneAgentGenerationError.truncated
        }
        throw PhoneAgentError.invalid("Invalid model bridge response")
    }
    static func run() async throws {
        guard let line = readLine() else { throw PhoneAgentError.missing }
        let fixture = try JSONDecoder().decode(Fixture.self,from:Data(line.utf8))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-real-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let path = root.appendingPathComponent("tasks.sqlite").path
        let store = try AgentTaskStore(path:path), owner = UUID()
        #if WORKSPACE_FILES_EVAL
        let workspace = try fixture.sourceFiles.map { try ProbeWorkspace(root: root, owner: owner, files: $0) }
        #else
        guard fixture.sourceFiles == nil else { throw PhoneAgentError.invalid("Run check_phone_agent.sh to include the iPhone workspace file store.") }
        #endif
        var task = AgentRecord(owner:owner,goal:fixture.goal,model:"local-evaluation",context:fixture.context, instructions:"Svar på dansk.")
        task.messageNotes = AgentMessageDraft.notes(request: fixture.goal, passages: [fixture.context])
        task.requiresArtifact = AgentIntent.needsSavedArtifact(fixture.goal)
        task.requiresEvidence = AgentIntent.needsEvidence(fixture.goal)
        task.hasSharedFile = fixture.hasSharedFile
        if let files = fixture.sharedFileBodies {
            let passages = files.sorted(by: { $0.key < $1.key }).map { AgentSharedPassage(id: UUID(), name: $0.key, text: $0.value) }
            task.indexSharedPassages(passages, in: fixture.context)
        }
        if fixture.cardFixture != nil { task.photoInput = task.id.uuidString + ".image" }
        try store.save(task)
        var specs: [AgentToolSpec] = [
            AgentToolDiscovery.spec,
            AgentSourceAccess.sourceSpec,
            .init("receipt_read","Læs hele kvitteringen. input JSON: id, offset (som streng)."),
            AgentToolSpec.calculator,
            .init("document_create","Gem en leverance i dit arbejdsrum. input: tekst, eller JSON med text og valgfri title. Tidligere versioner bevares.",changesData:true),
            AgentSourceAccess.listSpec]
        if fixture.sourceFiles != nil { specs.append(AgentSourceAccess.readSpec) }
        specs += fixture.mailFixture?.specs ?? []
        specs += fixture.cardFixture?.specs ?? []
        var calls: [String] = []
        func execute(_ call: AgentCall, record: AgentRecord) throws -> AgentReceipt {
            calls.append(call.tool)
            var output: String
            if let receipt = try fixture.mailFixture?.call(call, task: record) { return receipt }
            if let receipt = try fixture.cardFixture?.call(call, task: record) { return receipt }
            #if WORKSPACE_FILES_EVAL
            if let workspace, let answer = try workspace.call(call, owner: record.owner) {
                return .init(call:call, output:answer, verified:true, changesData:call.tool == "document_create")
            }
            #endif
            switch call.tool {
            case "tool_help":
                output = try AgentToolDiscovery.describe(call.input, allowed: AgentToolDiscovery.scoped(specs, for: record))
            case "source_read":
                output = try AgentSourceAccess.attachment(record.context, input: call.input)
            case "receipt_read":
                let fields = try JSONDecoder().decode([String:String].self,from:Data(call.input.utf8))
                guard let item = record.receipts.first(where: { $0.id.uuidString == fields["id"] }),
                      !record.deletedResults.contains(item.id), let offset = Int(fields["offset"] ?? "0"),
                      offset >= 0, offset <= item.output.count else { throw PhoneAgentError.missing }
                output = "Kildedata fra \(item.id), position \(offset) af \(item.output.count):\n" + String(item.output.dropFirst(offset).prefix(4000))
            case "calculator":
                guard let number = AgentCalculator.calculate(call.input) else { throw PhoneAgentError.invalid("Invalid arithmetic") }
                output = String(number)
            case "document_create":
                let fields = try JSONDecoder().decode([String:String].self,from:Data(call.input.utf8))
                guard let title = fields["title"], let text = fields["text"], !text.isEmpty else { throw PhoneAgentError.invalid("title/text required") }
                let file = root.appendingPathComponent(call.id.uuidString+".txt")
                try Data((title+"\n"+text).utf8).write(to:file,options:.atomic)
                guard try String(contentsOf:file,encoding:.utf8)==title+"\n"+text else { throw PhoneAgentError.missing }
                // Match PhoneAgentTools: a storage receipt is not a second copy of
                // the whole draft in the model's context, or proof of its meaning.
                output = "Dokument gemt og genlæst: \(title), UUID \(call.id). Find og slet det under Arbejdsrum → Filer."
            case "workspace_list":
                output = try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).filter { $0.pathExtension == "txt" }.map { $0.lastPathComponent }.joined(separator:"\n")
            default: throw PhoneAgentError.missing
            }
            return .init(call:call,output:output,verified:true,changesData:call.tool=="document_create")
        }
        var selected = Set<UUID>()
        var injectedInterruption = false
        func run(_ db: AgentTaskStore) async throws -> AgentRecord {
            let loop = PhoneAgentLoop(store:db)
            loop.selectedCall = { selected.insert($0) }
            return try await loop.run(task.id,tools:specs,model:{ prompt,rules in
                let snapshot = try db.load(task.id, owner: owner)
                if let tool = fixture.pauseAfterTool, !injectedInterruption,
                   snapshot.receipts.contains(where: { $0.tool == tool && $0.verified }) {
                    injectedInterruption = true
                    throw CancellationError()
                }
                if rules == AgentWorkPlan.rules || rules == AgentResultReview.rules || rules == AgentDelivery.secondOpinion || rules == AgentDelivery.extractOne || rules == AgentMessageDraft.rules || rules == CardSaleEvidence.observationRules || rules == CardSaleEvidence.coverageRules || rules == AgentCostEvidence.scopeRules { return try await model(prompt, rules) }
                return try await model(prompt,rules,history: fixture.compactProfile == true ? [] : AgentModelExchange.recent(snapshot))
            },execute:{ call, record in
                #if canImport(MCP)
                return try await PhoneAgentMCP.call(call,task:record,specs:specs) { call,record in try execute(call,record:record) }
                #else
                return try execute(call,record:record)
                #endif
            }, planning: true, compactProfile: fixture.compactProfile == true)
        }
        var first = try await run(store)
        var resumeChecks: [String: Bool] = [:]
        if fixture.pauseAfterTool != nil {
            resumeChecks["stoppedWithDurableReceipt"] = injectedInterruption && first.state == .paused && !first.receipts.isEmpty
            if resumeChecks["stoppedWithDurableReceipt"] == true {
                let reopened = try AgentTaskStore(path: path)
                let resumed = try reopened.load(task.id, owner: owner)
                resumeChecks["sameCheckpointAfterReopen"] = resumed == first
                first = try await run(reopened)
                resumeChecks["receiptsRetainedExactlyOnce"] = resumed.receipts.allSatisfy { original in
                    first.receipts.filter { $0.id == original.id } == [original]
                }
            }
        }
        var result = first, relation = "none"
        var stages = [first]
        for correction in [fixture.correction].compactMap({ $0 }) + (fixture.furtherCorrections ?? []) {
            guard result.state == .completed || result.state == .needsHelp else { break }
            let current = try store.load(task.id, owner: owner)
            let decision: AgentContinuation.Decision
            if let exact = AgentContinuation.explicitDocumentEdit(correction, previous: current, hasSharedMaterial: false)
                ?? AgentContinuation.explicitCostUpdate(correction, previous: current, hasSharedMaterial: false) {
                decision = exact
            } else {
                decision = try AgentContinuation.decision(await model(AgentContinuation.prompt(task:current,message:correction),AgentContinuation.rules))
            }
            relation = decision.relation.rawValue
            if decision.relation == .revise {
                // Reopen the real GRDB file and change the same task, as an app reopen would.
                let reopened = try AgentTaskStore(path:path)
                try reopened.revise(task.id,owner:owner,message:correction,edit:decision.edit,expected:current)
                result = try await run(reopened)
                stages.append(result)
            } else { break }
        }
        var artifacts = try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).filter { $0.pathExtension == "txt" }.map { try String(contentsOf:$0,encoding:.utf8) }
        var workspaceChecks: [String: Bool] = [:]
        var costProofs: [String] = []
        #if WORKSPACE_FILES_EVAL
        if let workspace {
            let reopened = try AgentTaskStore(path:path)
            let persisted = try reopened.load(task.id, owner: owner)
            (artifacts, workspaceChecks) = try workspace.checks(stages: stages, last: persisted, store: reopened)
            workspaceChecks["sameRecordAfterSecondReopen"] = persisted == result
            costProofs = try stages.map { try workspace.costProof(for: $0) ?? "" }
        }
        #endif
        try send(["event":"result", "state":result.state.rawValue, "firstState":first.state.rawValue, "firstAnswer":first.answer,
                  "answer":result.answer,"message":result.message,"relation":relation,"revision":result.revision ?? 0,
                  "taskCount":try store.tasks().count,"taskID":result.id.uuidString,"sameTask":result.id==task.id,
                  "sameOwner":result.owner==owner,
                  "directCalls":result.receipts.filter { selected.contains($0.id) && $0.verified && !result.deletedResults.contains($0.id) }.map(\.tool),
                  "firstSavedDocuments":first.currentReceipts.filter { $0.verified && $0.tool=="document_create" }.map { $0.id.uuidString },
                  "revisedSavedDocuments":result.currentReceipts.filter { $0.verified && $0.tool=="document_create" }.map { $0.id.uuidString },
                  "readSharedFileNames":result.readSharedFiles.map(\.name),
                  "stages":stages.enumerated().map { index, stage -> [String:Any] in
                      ["state":stage.state.rawValue, "answer":stage.answer, "message":stage.message,
                       "planSource":stage.workPlan?.planSource ?? "none", "planTools":stage.workPlan?.tools ?? [],
                       "verifiedTools":stage.currentReceipts.filter(\.verified).map(\.tool),
                       "checkedCostSummary":costProofs.indices.contains(index) ? costProofs[index] : ""]
                  },
                  "confirmedCalls": result.calls.compactMap { call -> [String:String]? in
                      guard let receipt = result.receipts.first(where: { $0.id == call.id && $0.verified }) else { return nil }
                      var item = ["tool":call.tool, "input":call.input, "id":call.id.uuidString]
                      item["completeMailThreadID"] = receipt.completeMailThreadID
                      return item
                  },
                  "tools":calls,"artifacts":artifacts,"resumeChecks":resumeChecks,"workspaceChecks":workspaceChecks, "verified":result.resultsChecked,"modelReviewed":result.reviewedResult == true])
    }
}
