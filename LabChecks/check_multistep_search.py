"""Offline Swift probes. No app build, live credentials or network."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
src = (root/'Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentIntent.swift').read_text(encoding="utf8")
session = (root/'EngineLab/LabSession.swift').read_text(encoding="utf8")
chat = (root/"EngineLab/LabChat.swift").read_text(encoding="utf8").split("private func converse(")[1]
assert chat.count("+ partsHint")==3 and "partsHint.isEmpty, let local" in chat and "item.isSharedExcerpt == true" in chat
route = session[session.index("                if searchExa != nil, call.tool"):].split("#endif")[0]
probe = "import Foundation\n"+src[src.index("public enum AgentPublicPrice"):]+r"""
let hint = AgentTaskList.conversationHint("Planlæg en tur for 3.000 kr. Gør den billigere og lav en pakkeliste")
precondition(hint.contains("3 dele") && !hint.contains("pakkeliste"))
precondition(AgentTaskList.conversationHint("Hvad er det? Hvad skal jeg bruge?").contains("2 dele"))
precondition(AgentTaskList.conversationHint("Forklar forskellen på A og B").isEmpty)
precondition(AgentTaskList.conversationHint("Oversæt: Hvad er det? Hvad skal jeg bruge?").isEmpty)
precondition(AgentTaskList.conversationHint("1. Find sko\n2. Sammenlign priser").contains("2 dele"))
precondition(AgentTaskList.conversationHint("1. Find sko\n3. Bestil").isEmpty)
print("PASS direct chat hints: clauses, questions, single request, translation, numbered and broken lists")
precondition(AgentTaskList.steps("1. Find en cykel til 3.000 kr. 2. Sammenlign 3. Gem som fil").count == 3)
precondition(AgentTaskList.steps("1. Planlæg 3. Gem som fil").isEmpty)
precondition(AgentTaskList.steps("1. Planlæg\n1. Gem som fil").isEmpty)
precondition(AgentTaskList.steps("1. Planlæg til 2.500 kr.").isEmpty)
precondition(AgentPublicPrice.query("Hvad med under 500 kr?",previous:"Hvad koster en cykel?") == "Hvad koster en cykel under 500 kr?")
precondition(AgentPublicPrice.query("What about with 32 GB?",previous:"How much does a laptop cost?") != nil)
precondition(AgentPublicPrice.query("Hvad med under 500 kr?",previous:"Hvad koster min medicin?") == nil)
precondition(AgentPublicPrice.query("med 16 GB",previous:"Pris på "+String(repeating:"sko ",count:35)) == nil)
precondition(AgentTaskList.steps("1. Find tog den 2. juni 2. Sammenlign priser").count == 2)
precondition(AgentTaskList.steps("1. Find tog den 2. juni").isEmpty)
precondition(AgentTaskList.steps("1. Find fejl 2. Marker dem").count == 2)
let goal = "* »Planlæg en weekendtur til København for 3.000 kr.«\n* »Gør den billigere.«\n* »Lav en pakkeliste til turen.«\n* »Saml det hele i et dokument.«"
precondition(AgentTaskList.steps("1) Lav en plan 2) Gør den kortere 3) Gem som fil").count == 3)
precondition(AgentTaskList.steps("1) Lav en plan 3) Gem som fil").isEmpty)
precondition(AgentTaskList.guide("Planlæg en tur for 3.000 kr. Gør den billigere og lav en pakkeliste",document:false).contains("3. lav en pakkeliste"))
precondition(AgentTaskList.guide("Find en cykel og sammenlign priser",document:false).contains("2. sammenlign"))
precondition(AgentTaskList.guide("Find en cykel og en hjelm",document:false).isEmpty)
precondition(AgentTaskList.guide("Find en cykel og lav ikke en ordre",document:false).isEmpty)
precondition(AgentTaskList.guide("Find en cykel og lav en liste",document:true).isEmpty)
precondition(AgentTaskList.guide("Hvor går vi hen? Hvad skal vi have med?",document:false).contains("2. Hvad"))
precondition(AgentTaskList.guide("Oversæt: Hvor går vi hen? Hvad skal vi have med?",document:false).isEmpty)
let alternate = "1. Planlæg en fest for 2.000 kr.\n2. Gør den billigere.\n3. Lav en indkøbsliste.\n4. Gem som fil"
for (g, cap) in [(goal,3000),(alternate,2000)] {
    let steps = AgentTaskList.steps(g)
    precondition(steps.count == 4 && AgentTaskList.budgetLimit(g) == cap)
    precondition(AgentTaskList.budgetRequest(g) != nil)
    let answers = Dictionary(uniqueKeysWithValues:steps.prefix(3).map { ($0,($0 == steps.first ? "Dag 1: gåtur. Dag 2: afrejse. " : "") + "Konkret svar om " + String($0.prefix(12))) })
    let draft = String(data:try! JSONSerialization.data(withJSONObject:["title":"Plan","sections":answers]),encoding:.utf8)!
    func check(_ before:Int,_ after:Int) -> String? {
        let costs = #"{"costs":[{"name":"A","before":\#(before),"after":\#(after)},{"name":"B","before":100,"after":100}]}"#
        return AgentTaskList.budgetCall(draft,costs:costs,goal:g)
    }
    precondition(check(cap,1) == nil && check(200,201) == nil && check(100,100) == nil)
    let call = check(cap-100,800)!
    let obj = try! JSONSerialization.jsonObject(with:Data(call.utf8)) as! [String:Any]
    precondition(obj["tool"] as? String == "document_create")
    let text = (obj["input"] as! [String:String])["text"]!
    let table = AgentTaskList.checkedTable(text,requireSavings:true,limit:cap)!
    precondition(table.contains("Besparelse: \(cap-900) kr.") && table.contains("3. Konkret"))
}
precondition(AgentTaskList.budgetRequest(goal.replacingOccurrences(of:"Lav",with:"Send")) == nil)
precondition(AgentPublicPrice.query("Kan du finde en med 16 gb ram",previous:"Hvad koster en Mac mini?") == "Hvad koster en Mac mini med 16 gb ram")
precondition(AgentPublicPrice.query("Med 16 GB",previous:"Hvad koster min konto") == nil)
precondition(AgentPublicPrice.query("Pris på x@example.org",previous:nil) == nil)
print("PASS task lists, budget limits, savings, delivery JSON, price follow-ups")
struct DirectError:Error { static let changed = DirectError() }
struct Call { let tool = "web_search"; let input = "test" }
enum LabWeb {
    enum WebFailure:Error { case disabled }
    struct Settings { let search = true }
    struct Page { let title:String; let url:URL; let text:String; let readPage:Bool }
    static func validated(_ call:Call,record:Int) throws {}
    static func url(_ s:String)->URL? { URL(string:s) }
    static func receipt(_ call:Call,pages:[Page]) throws -> String { "pc" }
}
struct LabComputerPairing {
    let id:Int
    static func load(owner:Int)throws -> Self? { owner == 0 ? nil : Self(id:owner) }
    static func request(_ pc:Self, owner:Int,action:String,fields:[String:Any]) async throws -> [String:Any] {
        precondition(action == "searchWeb" && fields.count == 1)
        if owner == 1 { throw URLError(.timedOut) }
        if owner == 2 { return ["results":[]] }
        if owner == 4 { throw CancellationError() }
        if owner == 5 { throw DirectError.changed }
        return ["results":[["title":"A","url":"https://example.org"]]]
    }
}
struct Harness {
    let owner:Int
    var directory:Self { self }
    var current:Self { self }
    var access:Self { self }
    var web:Bool { owner != 6 }
    func belongs(_ n:Int)->Bool { true }
    func run() async throws -> String {
        let searchExa:Bool? = true, call = Call(), record = 1, current = LabWeb.Settings()
""".replace("let searchExa:Bool?", "var computerHits = [LabWeb.Page]()\n        let searchExa:Bool?") +route+r"""
        if !computerHits.isEmpty { return "pc" }
        return "phone"
    }
}
for i in 0...6 {
    let result = try? await Harness(owner:i).run()
    precondition(result == (i < 3 ? "phone" : i == 3 ? "pc" : nil))
}
print("PASS unpaired, timeout, empty, PC results, cancellation, pairing change, web disabled")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=probe.encode(),check=True)
