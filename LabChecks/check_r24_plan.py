from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[1]
src=(root/'EngineLab/LabChat.swift').read_text(encoding="utf8")
gate=src[src.index("    struct ToolPlan:"):src.index("    func stopForRevision()")].replace('@Published ','')
session=(root/'EngineLab/LabSession.swift').read_text(encoding="utf8")
assert session.index('try await beforeFirstTool')<session.index('return try await access.perform')
code="""import Foundation
struct Plan { let tools:[String] }
struct AgentRecord { let workPlan: Plan? }
@MainActor final class Harness {
    var work: Task<Void,Never>?
"""+gate+"""
    func test() async throws {
        let record = AgentRecord(workPlan:Plan(tools:["mail_find","mail_read"]))
        let first = Task { try await self.reviewFirstTool("mail_find",record:record) }
        while waitingPlan == nil { await Task.yield() }
        let old = waitingPlan!.id
        precondition(waitingPlan!.names == ["mail_find","mail_read"])
        acceptPlan(old)
        try await first.value
        precondition(waitingPlan == nil)
        let second = Task { try await self.reviewFirstTool("mail_find",record:record) }
        while waitingPlan == nil { await Task.yield() }
        acceptPlan(old)
        try await Task.sleep(nanoseconds:220_000_000)
        precondition(waitingPlan != nil)
        second.cancel()
        do { try await second.value; fatalError("accepted stale decision") }
        catch is CancellationError {}
        precondition(waitingPlan == nil)
    }
}
try await Harness().test()
print("PASS first tool approval, stale ID and cancellation")
"""
subprocess.run(["docker","run","--rm","--pull","never","--network","none","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True,timeout=60)
