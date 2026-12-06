import Foundation
import PhoneAgentCore

// Contract evaluation: scripted model turns, real GRDB + production state machine.
// This is deliberately not a measurement of the quality of an iPhone language model.
@main struct Evaluation {
    @MainActor static func main() async throws {
        let scenario = CommandLine.arguments.dropFirst().first ?? "workflow"
        if scenario == "real-model" { try await RealModelProbe.run(); return }
        if scenario == "revision" || scenario == "read-loop" {
            let db = try AgentTaskStore(), loop = PhoneAgentLoop(store: db), owner = UUID()
            var old = AgentRecord(owner: owner, goal: "Gem anbefalingen", model: "fixture")
            old.state = .completed; old.answer = "Første udgave"
            try db.save(old)
            let revised = try db.revise(old.id, owner: owner, message: "Ret kravet og gem den nye udgave")
            var calls = 0, turns = 0
            let result = try await loop.run(revised.id, tools: [.init("document_create", "Gem dokument", changesData: true), .init("read", "Læs")], model: { _,_ in
                turns += 1
                if scenario == "read-loop" { return "{\"tool\":\"read\",\"input\":\"same\"}" }
                if turns == 1 { return "{\"tool\":\"document_create\",\"input\":{\"title\":\"Rettet\",\"text\":\"Ny udgave\"}}" }
                let id = try db.load(revised.id).receipts.last!.id
                return "{\"finish\":\"Rettet og gemt\",\"evidence\":[\"\(id)\"]}"
            }, execute: { call,_ in calls += 1; return .init(call:call,output:"fixture receipt",verified:true,changesData:call.tool == "document_create") })
            emit(["state":result.state.rawValue,"sameTask":result.id == old.id,"revision":result.revision ?? 0,"taskCount":try db.tasks().count,"calls":calls]); return
        }
        if scenario == "scope" {
            let db = try AgentTaskStore(), a = UUID(), b = UUID()
            let task = AgentRecord(owner: a, goal: "Privat note", model: "fixture")
            try db.save(task); try db.remember(.init(id: UUID(), taskID: task.id, text: "Privat oplysning"))
            emit(["crossOwnerBlocked": try db.tasks(owner: b).isEmpty && db.memories(owner: b).isEmpty]); return
        }
        if scenario == "notification" {
            var attempts = 0
            let failed = await AgentNotificationDelivery.deliver(id: "fixed-id", known: []) { attempts += 1; throw PhoneAgentError.missing }
            let retried = await AgentNotificationDelivery.deliver(id: "fixed-id", known: []) { attempts += 1 }
            let reopened = await AgentNotificationDelivery.deliver(id: "fixed-id", known: ["fixed-id"]) { attempts += 1 }
            emit(["failedAccepted": failed, "retried": retried, "reopened": reopened, "attempts": attempts]); return
        }
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: UUID(), goal: "Beregn og gem resultatet", model: "scripted-evaluation")
        try store.save(task)
        let loop = PhoneAgentLoop(store: store)
        var calls = 0, turns = 0
        let result = try await loop.run(task.id, tools: [.init("save", "Save result", changesData: true, approval: scenario == "approval")], model: { _, _ in
            turns += 1
            if scenario == "malformed" { return "not JSON" }
            if scenario == "invented" { return "{\"finish\":\"done\",\"evidence\":[\"\(UUID())\"]}" }
            if turns <= (scenario == "workflow" ? 5 : 1) { return "{\"tool\":\"save\",\"input\":\"\(turns)\"}" }
            let ids = try store.load(task.id).receipts.map { "\"\($0.id)\"" }.joined(separator: ",")
            return "{\"finish\":\"saved\",\"evidence\":[\(ids)]}"
        }, execute: { call, task in
            calls += 1
            if scenario == "cancel" { throw CancellationError() }
            try store.remember(.init(id: call.id, taskID: task.id, text: call.input))
            let checked = try store.memories().contains { $0.id == call.id && $0.text == call.input }
            return .init(call: call, output: "stored and reread", verified: checked && scenario != "unverified", changesData: true)
        }, limit: 8)
        let output: [String: Any] = ["state": result.state.rawValue, "calls": calls, "verified": result.resultsChecked,
            "memoryCount": try store.memories().count, "pending": result.pending != nil, "events": try store.events(task.id).map(\.type)]
        if let path = ProcessInfo.processInfo.environment["PHONE_AGENT_EVENT_PATH"] {
            try JSONEncoder().encode(store.events(task.id)).write(to: URL(fileURLWithPath: path))
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: ["output": String(decoding: JSONSerialization.data(withJSONObject: output), as: UTF8.self)]), as: UTF8.self))
    }
    static func emit(_ output: [String: Any]) {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: output), as: UTF8.self)
        print(String(decoding: try! JSONSerialization.data(withJSONObject: ["output": text]), as: UTF8.self))
    }
}
