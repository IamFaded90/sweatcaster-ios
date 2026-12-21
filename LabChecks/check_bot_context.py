"""Exercise the actual route selector using isolated preferences, no user history."""
from pathlib import Path
import subprocess
chat=(Path(__file__).resolve().parents[1]/"EngineLab/LabChat.swift").read_text(encoding="utf8")
code="""import Foundation
struct AgentRecord { let model:String; let cloudProvider:String? }
""" + chat[chat.index("private enum LabBotModelChoice"):chat.index("@MainActor final class LabChat:")] + """
let domain=UUID().uuidString
let prefs=UserDefaults(suiteName:domain)!
defer { prefs.removePersistentDomain(forName:domain) }
let a=UUID(), b=UUID()
struct ThreadStub { let id:UUID }
struct BotStub { let threads:[ThreadStub] }
struct DirectoryStub { let bots:[BotStub] }
struct SessionStub { let directory:DirectoryStub }
let session = SessionStub(directory:DirectoryStub(bots:[BotStub(threads:[ThreadStub(id:a)])]))
var drafts = [a:"keep",b:"delete"]
""" + chat[chat.index("            let liveThreads = Set(session.directory"):chat.index("            if thread == nil { UserDefaults.standard.removeObject(forKey: LabBotModelChoice")] + """
precondition(drafts == [a:"keep"])
func choice(_ owner: UUID, _ thread:String? = nil, _ available:[String]=["A","B"]) -> (String,Bool) {
 LabBotModelChoice.resolve(owner:owner,threadChoice:thread,installed:available,defaults:prefs)
}
prefs.set("B",forKey:"EngineLab.selected")
precondition(choice(a)==("B",false))
prefs.set("A",forKey:LabBotModelChoice.key(a))
precondition(choice(a)==("A",false) && choice(b)==("B",false))
prefs.set("auto",forKey:LabBotModelChoice.key(b))
precondition(choice(b).1 && !choice(a).1)
precondition(choice(b,"A")==("A",false))
precondition(choice(a,"B")==("B",false))
precondition(choice(a,nil,["B"])==("B",false))
precondition(choice(a,nil,[])==("",false))
prefs.removeObject(forKey:LabBotModelChoice.key(a))
precondition(choice(a)==("B",false))
let rows=[AgentRecord(model:"A",cloudProvider:nil),AgentRecord(model:"B",cloudProvider:nil),AgentRecord(model:"A",cloudProvider:"P"),AgentRecord(model:"A",cloudProvider:"Q")]
for route in rows {
 let result=LabHistoryScope.matching(rows,model:route.model,provider:route.cloudProvider)
 precondition(result.count==1 && result[0].model==route.model && result[0].cloudProvider==route.cloudProvider)
}
precondition(LabHistoryScope.matching([],model:"A",provider:nil).isEmpty)
print("PASS separate bot preferences, legacy choice, thread overrides, auto, missing model, deletion and history scopes")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
