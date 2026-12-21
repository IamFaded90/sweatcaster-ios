"""Interpret the actual dynamic read branch against an offline transport."""
from pathlib import Path
import subprocess
src=(Path(__file__).resolve().parents[1]/"EngineLab/LabServiceAccess.swift").read_text(encoding="utf8")
start=src.index("        if let part = dynamic[call.tool]")
end=src.index("        } else {",start)
code="""
import Foundation
enum DirectError:Error {case changed,rejected,offline}
struct Tool:Equatable {let name:String}
struct Call {let tool:String;var input="{}"}
struct AgentReceipt {let call:Call;let output:String;let verified:Bool}
struct Grant {let tool:Tool?;let arguments:String}
struct Row {
 let tools=["A","B","C"].map { Tool(name:$0) }
 let token=(access:"fixture-private",version:1)
 let mode=(rawValue:"MCP",version:1)
}
@MainActor enum LabCatalogTransport {
 static var calls=[String]()
 static var failure=""
 static func call(_ row:Row,tool:Tool,arguments:String,check:@MainActor () throws -> Void) async throws -> String {
    try check()
    precondition(arguments == "fixed-"+tool.name)
    calls.append(tool.name)
    if tool.name=="B" {
        if failure=="offline" { throw DirectError.offline }
        if failure=="leak" { return row.token.access }
        if failure=="cancel" { withUnsafeCurrentTask { $0?.cancel() } }
    }
    return "synthetic"
 }
}
@MainActor final class Access {
 var invoked=Set<String>()
 var failed=false
 let dynamic=Dictionary(uniqueKeysWithValues:Row().tools.map { ($0.name,Grant(tool:$0,arguments:"fixed-"+$0.name)) })
 func live(_ part:Grant) throws -> Row {Row()}
 func perform(_ call:Call) async throws -> AgentReceipt {
    try Task.checkCancellation()
""" + src[start:end] + """
        }
        throw DirectError.changed
 }
}
for mode in ["success","offline","cancel","leak"] {
 LabCatalogTransport.calls=[]
 LabCatalogTransport.failure=mode
 let access=Access()
 let job=Task { @MainActor in
   var accepted=[String]()
   for name in ["A","A","B","C"] {
     if let receipt=try? await access.perform(Call(tool:name)),receipt.verified { accepted.append(name) }
   }
   return accepted
 }
 let accepted=await job.value
 precondition(accepted == (mode=="success" ? ["A","B","C"] : ["A"]))
 precondition(LabCatalogTransport.calls == (mode=="success" ? ["A","B","C"] : ["A","B"]))
 let before=LabCatalogTransport.calls
 let later=try? await access.perform(Call(tool:"C"))
 precondition(later == nil && before == LabCatalogTransport.calls)
 print("PASS MCP",mode, "calls",before,"verified",accepted)
}
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
