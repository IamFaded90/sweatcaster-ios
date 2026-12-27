"""Execute the shared Swift timeline with synthetic receipts and real UI status mappings."""
from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[1]
src=(root/"Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentWorkTimeline.swift").read_text(encoding="utf8")
ui=(root/"EngineLab/LabDeliveryView.swift").read_text(encoding="utf8").split("struct LabActionHistory: View {")[1]
chat = (root/"App/ChatComponents.swift").read_text(encoding="utf8")
steps = chat[chat.index("    private static func showsRejection"):chat.index("    private func stateText(_ task: AgentRecord)")].replace("private static","static")
code="""import Foundation
enum AgentToolDiscovery {static let spec = (name:"tool_help",value:0)}
public struct AgentRecord {
 public struct Stage {public enum Phase: Sendable {case suggested,waiting,running,verified,unconfirmed,paused}}
 struct Entry {let id: UUID;let tool:String;let verified:Bool}
 struct Plan {var tools:[String]}
 var rejectedCalls:[Entry]?
 var message = ""
 enum State {case needsHelp,queued,running,awaitingApproval,paused,completed}
 let id=UUID()
 var state=State.running
 var executing=false
 var revision:Int?=1
 var currentReceipts=[Entry]()
 var deletedResults=Set<UUID>()
 var pending:Entry?
 var workPlan:Plan?
""" + src[src.index("    public struct WorkItem"):] + """
enum UI {
""" + steps + ui[ui.index("    private static func title"):ui.index("    var body:")].replace("private static","static") + """
}
var record=AgentRecord()
precondition(record.workTimeline.isEmpty && !UI.showsRejection(record))
record.state = .needsHelp
record.message = "Handlingen blev afvist. Intet blev udført."
record.rejectedCalls = [.init(id:UUID(),tool:"reminder_create",verified:false)]
precondition(UI.showsRejection(record) && record.workTimeline.isEmpty)
record = AgentRecord()
record.currentReceipts = [.init(id:UUID(),tool:"source_read",verified:true)]
precondition(UI.stepTitle(record.workTimeline[0],fallback:"") == "Læste dokument")
record = AgentRecord()
let key=UUID(), deleted=UUID()
record.currentReceipts=[.init(id:key,tool:"mail_find",verified:true),.init(id:key,tool:"mail_find",verified:false),.init(id:deleted,tool:"mail_read",verified:true),.init(id:UUID(),tool:"tool_help",verified:true)]
record.deletedResults=[deleted]
record.workPlan = .init(tools:["mail_find","web_search","calculator"])
record.pending = .init(id:UUID(),tool:"web_search",verified:false)
precondition(record.workTimeline.map{$0.phase} == [.unconfirmed,.waiting,.suggested,.suggested])
precondition(record.workTimeline[2].name == "mail_find")
precondition(UI.title(record.workTimeline[0])=="Søg i Gmail")
record.executing=true
precondition(record.workTimeline[1].phase == .running)
record.state = .paused
precondition(record.workTimeline[1].phase == .unconfirmed)
record.executing=false
precondition(record.workTimeline[1].phase == .paused)
record.pending=nil
record.workPlan = .init(tools:["mail_find","mail_read"])
precondition(record.workTimeline.map{$0.phase} == [.unconfirmed,.suggested,.suggested])
precondition(record.workTimeline.map{$0.name} == ["mail_find","mail_find","mail_read"])
record.currentReceipts.append(.init(id:key,tool:"mail_find",verified:true))
precondition(record.workTimeline.map{$0.phase} == [.verified,.suggested])
precondition(record.workTimeline.last?.name == "mail_read")
record.workPlan = .init(tools:["mail_find","mail_find"])
precondition(record.workTimeline.map{$0.phase} == [.verified,.suggested])
precondition(record.workTimeline.last?.name == "mail_find")
record.state = .completed
record.currentReceipts.append(.init(id:key,tool:"mail_find",verified:true))
precondition(record.workTimeline.count==1 && UI.status(record.workTimeline[0].phase).0=="Bekræftet")
print("PASS timeline retries, hidden/deleted, active, interrupted, pending and completed steps")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
