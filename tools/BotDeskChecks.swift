import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct Problem: Sendable { let message: String? }
enum APIError: Error {
    case http(Int, Problem?), offline, transport(Int), malformed
    var title: String { "Testfejl" }
}
struct VillageBot { let id: UUID; let name: String }
enum PhoneAgentToolAccess {
    static func require(_ name: String, owner: UUID) throws {}
}
enum OfflineStudio { static func companionInstructions(for bot: VillageBot) -> String { "" } }
enum ComposioCloudError: Error { case unavailable(String) }
enum AgentInternetTools { static func isConnectionFailure(_ error: Error) -> Bool { false } }
@MainActor final class RunnerProbe {
    let storage: AgentWorkspace
    var active: UUID?, notice: String?, task: Task<Void, Never>?
    var snapshot: AgentWorkspace.Snapshot { try! storage.load() }
    init(storage: AgentWorkspace) { self.storage = storage }
    func refresh() {}
    func change(_ work: () throws -> Void) { try! work() }
}
struct BotDesktopImage { init?(_ data: BotComputerFrame) {} }
@MainActor final class SimulationEngine {
    struct Job { let id: UUID; let status: BotComputerJob.State }
    static let shared = SimulationEngine()
    func ingestJobs(_ jobs: [Job], for id: UUID, targetID: String) {}
}

actor Fixtures {
    let taskID = UUID(), sourceID = UUID()
    var hold = false, legacy = false, wrong = false
    var waiting: CheckedContinuation<Void, Never>?
    func suspendNext() { hold = true }
    func paused() -> Bool { waiting != nil }
    func resume() { waiting?.resume(); waiting = nil }
    func olderPC() { legacy = true }
    func wrongJob() { wrong = true }
    func send(_ route: BotComputerRoute, botID: UUID) async throws -> Data {
        let jobID = wrong ? UUID() : taskID
        let job = #"{"id":"\#(jobID)","fileID":"\#(sourceID)","status":"completed","prompt":"Rapport","result":"Resultat fra \#(botID)"}"#
        let response: String
        switch route {
        case .status:
            if hold {
                hold = false
                await withCheckedContinuation { waiting = $0 }
                response = #"{"status":"stopped"}"#
            } else { response = #"{"status":"running"}"# }
        case .files:
            response = #"{"files":[{"id":"\#(sourceID)","name":"\#(botID)","bytes":2}]}"#
        case .jobs:
            response = #"{"jobs":[\#(job)]}"#
        case .job:
            if legacy { throw APIError.http(404, nil) }
            response = job
        default: fatalError("A read triggered a write")
        }
        return Data(response.utf8)
    }
}

struct LiveAPI: Sendable {
    let queueTargetID: String
    let fixtures: Fixtures
    func health() async throws {}
    func botComputerResponse(botID: UUID, route: BotComputerRoute, body: Data?) async throws -> (Data, HTTPURLResponse) {
        let response = HTTPURLResponse(url: URL(string: "https://example.invalid")!, statusCode: 200,
                                       httpVersion: nil, headerFields: nil)!
        return (try await fixtures.send(route, botID: botID), response)
    }
}

@main struct BotDeskChecks {
    static func rejects(_ work: () throws -> Void) {
        do { try work(); fatalError("Expected refusal") } catch {}
    }

    static func journals(_ root: URL) throws {
        let a = AgentWorkspace(botID: UUID(), root: root)
        let b = AgentWorkspace(botID: UUID(), root: root)
        let original = try a.addFile(name: "Liste", text: "A")
        _ = try b.addFile(name: "Liste", text: "B")
        let first = try a.beginCode(resuming: nil, name: "Liste", code: "cat", input: original.text,
            linux: true, files: [], sourceFileID: original.id)
        let running = try a.savedCode(first, linux: true)
        rejects { try a.removeSavedCode(running) }
        rejects { try a.removeWorkspaceFile(original) }
        rejects { _ = try b.savedCode(first, linux: true) }
        rejects { _ = try b.complete(first, text: "B", name: "Resultat") }
        rejects { _ = try b.beginCode(resuming: first, name: "Liste", code: "cat", input: "", linux: true, files: []) }
        rejects { _ = try b.beginCode(resuming: nil, name: "Liste", code: "cat", input: "", linux: true,
                                      files: [], sourceFileID: original.id) }
        let reopened = AgentWorkspace(botID: a.botID, root: root)
        try reopened.recover(preserving: [first])
        let live = try reopened.savedCode(first, linux: true)
        precondition(live.state == .running)
        try reopened.recover()
        let paused = try reopened.savedCode(first, linux: true)
        precondition(paused.state == .paused && paused.localInput == "A")
        rejects { try b.removeSavedCode(paused) }
        let second = try reopened.beginCode(resuming: first, name: "Liste", code: "cat", input: "A", linux: true, files: [])
        precondition(first == second)
        rejects { try reopened.removeSavedCode(paused) }
        let saved = try reopened.complete(second, text: "A", name: "Resultat")!
        let duplicate = try reopened.complete(second, text: "B", name: "Resultat")
        precondition(saved == duplicate)
        rejects { try b.removeWorkspaceFile(saved) }
        try reopened.removeSavedCode(reopened.savedCode(second, linux: true))
        let after = try reopened.load()
        precondition(after.files.count == 2 && after.jobs.isEmpty)
        rejects { _ = try a.beginCode(resuming: first, name: "Liste", code: "cat", input: "", linux: true, files: []) }
        try reopened.removeWorkspaceFile(saved)
        let pc = try a.enqueue("Skriv", kind: .computer, inputFileID: original.id)
        try a.update(pc.id) { $0.inputSnapshot = "A"; $0.state = .waitingForPC }
        let captured = try a.load().jobs.first!
        rejects { _ = try b.inputText(for: captured) }
        precondition(AgentWorkspace.nextComputerJob([captured], after: nil, connectedPC: "ukendt") == nil)
        try a.update(pc.id) { $0.pcID = "A" }
        let queue = try a.load().jobs
        precondition(AgentWorkspace.nextComputerJob(queue, after: nil, connectedPC: "A")?.id == pc.id)
        precondition(AgentWorkspace.nextComputerJob(queue, after: nil, connectedPC: "B") == nil)
        let other = try b.load()
        precondition(other.files.map(\.text) == ["B"] && other.jobs.isEmpty)
        print("PASS Linux input, stop, reopen, duplicate, delete, two owners, PC destination")
    }

    @MainActor static func receipts() async throws {
        let state = BotComputerStore()
        let fixtures = Fixtures()
        let api = LiveAPI(queueTargetID: "desktop", fixtures: fixtures)
        let a = BotComputerClient(api: api, botID: UUID())
        let b = BotComputerClient(api: api, botID: UUID())
        state.selectConnection("desktop", owner: a.botID)
        await state.refresh(a)
        precondition(state.jobs.first?.report == "Resultat fra " + a.botID.uuidString)
        await fixtures.suspendNext()
        let late = Task { await state.refresh(a) }
        while !(await fixtures.paused()) { await Task.yield() }
        state.selectConnection("desktop", owner: b.botID)
        precondition(state.files.isEmpty && state.jobs.isEmpty && state.status == nil)
        await state.refresh(b)
        await fixtures.resume()
        await late.value
        precondition(state.status?.status == .running)
        precondition(state.files.map(\.name) == [b.botID.uuidString])
        precondition(state.jobs.first?.report == "Resultat fra " + b.botID.uuidString)
        precondition(state.canSend)
        state.selectConnection(nil, owner: b.botID)
        await state.refresh(b)
        precondition(!state.canSend && state.status == nil && state.jobs.isEmpty && state.files.isEmpty)
        state.selectConnection("desktop", owner: b.botID)
        await state.refresh(b)
        precondition(state.canSend && state.files.map(\.name) == [b.botID.uuidString])
        await fixtures.suspendNext()
        let older = Task { await state.refresh(b) }
        while !(await fixtures.paused()) { await Task.yield() }
        await state.refresh(b)
        await fixtures.resume()
        await older.value
        precondition(state.status?.status == .running)
        let id = fixtures.taskID
        let job = try await b.receipt(id)!
        precondition(job.fileID == fixtures.sourceID && job.belongs(to: id, prompt: " Rapport "))
        precondition(!job.belongs(to: UUID(), prompt: "Rapport") && !job.belongs(to: id, prompt: "Andet"))
        precondition(BotComputerRoute.job(id).method == "GET")
        precondition(BotComputerRoute.job(id).suffix == "/jobs/" + id.uuidString.lowercased())
        let blank = #"{"id":"\#(id)","status":"completed","prompt":"Rapport","result":" \n "}"#
        let empty = try JSONDecoder().decode(BotComputerJob.self, from: Data(blank.utf8))
        precondition(empty.report == nil)
        let removal = BotComputerRemoval(id: id, owner: a.botID, pc: api.queueTargetID, kind: .job, title: "Rapport")
        do { try await b.remove(removal); fatalError() } catch APIError.malformed {}
        let otherPC = BotComputerRemoval(id: id, owner: b.botID, pc: "anden", kind: .job, title: "Rapport")
        do { try await b.remove(otherPC); fatalError() } catch APIError.malformed {}
        await fixtures.olderPC()
        let legacy = try await b.receipt(id)
        let missing = try await b.receipt(UUID())
        precondition(legacy?.id == id && missing == nil)
        let wrong = Fixtures()
        await wrong.wrongJob()
        let malformed = BotComputerClient(api: LiveAPI(queueTargetID: "another", fixtures: wrong), botID: b.botID)
        do { _ = try await malformed.receipt(id); fatalError() } catch APIError.malformed {}
        print("PASS late responses, cross-bot switch, exact receipt, missing/older PC, blank report")
    }

    @MainActor static func workspacePC(_ root: URL) async throws {
        let bot = VillageBot(id: UUID(), name: "Samme navn")
        let storage = AgentWorkspace(botID: bot.id, root: root)
        let runner = RunnerProbe(storage: storage)
        let fixtures = Fixtures()
        let api = LiveAPI(queueTargetID: "desktop", fixtures: fixtures)
        let first = try storage.enqueue("Rapport", kind: .computer)
        let other = VillageBot(id: UUID(), name: bot.name)
        do { try await runner.computer(first, bot: other, api: api); fatalError() }
        catch AgentWorkspace.Failure.invalid {}
        precondition(runner.snapshot.jobs.first == first)
        try await runner.computer(first, bot: bot, api: nil)
        let draft = runner.snapshot.jobs[0]
        precondition(draft.state == .waitingForPC && !draft.submitted)
        runner.stopComputer(draft, api: nil)
        precondition(runner.snapshot.jobs[0].state == .paused)
        try storage.update(first.id) {
            $0.state = .checking; $0.submitted = true; $0.remoteID = fixtures.taskID
            $0.pcID = api.queueTargetID
        }
        let pending = runner.snapshot.jobs[0]
        // PC finished before the user tapped stop. Reading its input file
        // instead of the completed report would trip the transport fixture.
        runner.stopComputer(pending, api: api)
        await runner.task?.value
        precondition(runner.snapshot.jobs[0].state == .completed)
        precondition(runner.snapshot.files.map(\.text) == ["Resultat fra " + bot.id.uuidString])
        precondition(runner.snapshot.files[0].id == first.id)
        print("PASS PC queue hold, cancellation race, completed report instead of source")
    }

    static func partial(_ root: URL) async throws {
        let fm = FileManager.default
        let id = UUID()
        let package = root.appendingPathComponent("Linux", isDirectory: true)
        let other = root.appendingPathComponent("install-other")
        let stage = root.appendingPathComponent("install-" + UUID().uuidString)
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        let install = InterruptedInstall(package, id)
        await install.release(UUID())
        do { try await install.remove(); fatalError() } catch InterruptedInstall.Failure.busy {}
        await install.release(id)
        let present = await install.hasStoredData()
        precondition(present && fm.fileExists(atPath: stage.path))
        try await install.remove()
        let removed = await install.hasStoredData()
        precondition(!removed && fm.fileExists(atPath: other.path) && !fm.fileExists(atPath: stage.path))
        print("PASS guest lease, interrupted install cleanup and unrelated data")
    }

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try journals(root)
        try await receipts()
        try await workspacePC(root)
        try await partial(root)
    }
}
