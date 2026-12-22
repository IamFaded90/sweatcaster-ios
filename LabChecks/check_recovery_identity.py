from pathlib import Path
import subprocess
src = Path("EngineLab/LabChat.swift").read_text(encoding="utf8")
body = src[src.index("private struct PhoneRecovery"):src.index("var canRecoverOnPhone")]
swift = """
import Foundation
enum State { case paused }
struct AgentRecord {
 var id = UUID(), owner = UUID(), runID = UUID(), goal = "first", model = "pc"
 var executing=false, state=State.paused, answer="", receipts=[String](), calls=[String]()
 var pending:String?, hasUncertainChange=false,isSharedExcerpt=false,hasSharedFile=false
 var cloudProvider:String?, revision:String?
}
struct Session {
 var store:Store
 func belongs(_ item:AgentRecord)->Bool { true }
}
struct Store {
 var record:AgentRecord
 func load(_ id:UUID,owner:UUID)throws->AgentRecord {record}
}
struct Harness {
 var busy=false,web=false,draft="",attachment:String?,revise:String?,connection:String?
 var bot=(id:UUID(),selected:UUID()),pcModelID="pc",session:Session?,rows=[AgentRecord]()
""" + body + """
 mutating func test(){
 let item=AgentRecord()
 bot.id=item.owner
 recovery=PhoneRecovery(runID:item.runID,goal:item.goal,task:item.id,owner:item.owner,thread:bot.selected,model:item.model)
 for i in 0...4 {
 var changed=item
 if i==1 {changed.goal="second"}
 if i==2 {changed.runID=UUID()}
 if i==3 {changed.hasUncertainChange=true}
 if i==4 {changed.answer="partial"}
 rows=[changed]
 session=Session(store:Store(record:item))
 precondition((recoverable(reload:false) != nil) == (i==0))
 rows=[item]
 session=Session(store:Store(record:changed))
 precondition((recoverable(reload:true) != nil) == (i==0))
 }
 print("PASS 10 recovery cases: unchanged, edited, rerun, uncertain, partial x memory/store")
 }
}
var h=Harness()
h.test()
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=swift.encode(),check=True)
