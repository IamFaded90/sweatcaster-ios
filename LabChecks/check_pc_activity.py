from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[1]
src=(root/'App/APIModels.swift').read_text('utf8').split('protocol ChatAPI:')[0]
ui=(root/'App/ChatComponents.swift').read_text('utf8')
assert 'State(initialValue: false)' in ui and 'planSteps(task, timeline: timeline)' in ui
assert 'receipt.sourceURLs' in ui and 'if let receipt, !task.deletedResults.contains' in ui
assert ui.index("ChatAgentApprovalCard(id:") < ui.index("ChatAgentPlanCard(id:") < ui.index("ChatAgentErrorCard(id:")
assert "task.state == .awaitingApproval, let call = task.pending" in ui
assert "selection?.seen != task" in ui and "submit(snapshot.seen, .choice(snapshot.text))" in ui
transport=(root/'App/ChatTransport.swift').read_text('utf8').split("private func receive(_ event:")[1]
assert "searchSteps" not in transport.split('case "tool_result"')[0]
assert "guard let step = event.confirmedStep" in transport
core=(root/'Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentWorkPlan.swift').read_text('utf8')
prop=core.split("public var openQuestion:")[1].split("public struct Stage")[0]
code=src+"""
struct AgentClarification {let question:String}
struct Record {
 enum State {case needsHelp,awaitingApproval}
 var state = State.needsHelp
 var pending:String? = nil
 var approved:String? = nil
 var isSharedExcerpt:Bool? = nil
 var hasUncertainChange = false
 let message = "Hvilken dag?"
 let clarification:AgentClarification? = .init(question:"Hvilken dag?")
 var openQuestion:"""+prop+"""
}
var task=Record()
precondition(task.openQuestion != nil)
task.pending="write"
task.state = .awaitingApproval
precondition(task.openQuestion == nil)
""" + r"""
for flag in [-1,0,1] {
 var parser=ChatSSEParser()
 var events=[ChatEvent]()
 let items = ["Waiting for the one model slot.","Preparing the selected model.","Writing the reply from the local model."].map {["type":"tool_status","content":$0]}
 var rows:[[String:Any]]=items
 if flag >= 0 { rows.append(["type":"tool_result","tool":"source_read","verified":flag==1,"content":"Fixture"]) }
 rows += [["type":"text","content":"Hej"],["type":"done","content":""]]
 for row in rows {
   let line=String(decoding:try JSONSerialization.data(withJSONObject:row),as:UTF8.self)
   for byte in ("data: "+line+"\n\n").utf8 {if let event=try parser.feed(byte){events.append(event)}}
 }
 try parser.end()
 precondition(events.last?.type=="done" && events.dropLast().last?.content=="Hej")
 precondition(events.compactMap(\.confirmedStep) == (flag==1 ? ["Læste dokument"] : []))
}
let prefs=UserDefaults(suiteName:UUID().uuidString)!
func enabled()->Bool { prefs.object(forKey:"spaces.motion") as? Bool ?? true }
precondition(enabled())
prefs.set(false,forKey:"spaces.motion")
precondition(!enabled())
print("PASS plain, unconfirmed, verified, default on, explicit off")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
