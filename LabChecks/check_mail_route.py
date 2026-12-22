"""Interpret production Gmail routing blocks with isolated synthetic transport, no build."""
from pathlib import Path
import subprocess
core = Path("Dependencies/PhoneAgentCore/Sources/PhoneAgentCore")
mail=(core/"AgentMailEvidence.swift").read_text(encoding="utf8")
access=Path("EngineLab/LabServiceAccess.swift").read_text(encoding="utf8")
rules=Path("EngineLab/LabServiceOAuth.swift").read_text(encoding="utf8")
loop=(core/"PhoneAgentLoop.swift").read_text(encoding="utf8")
def part(s,a,b):
    return s[s.index(a):s.index(b,s.index(a))]
code = '''import Foundation
enum DirectError:Error {case rejected,changed,invalid,large}
enum PhoneAgentError:Error {case invalid(String), missing}
struct AgentCall {let id=UUID();let tool:String;let input:String}
struct AgentReceipt {
 let call:AgentCall;let output:String;let verified:Bool
 var id:UUID {call.id};var tool:String {call.tool};let changesData=false
}
enum AgentChatIntent {
 static func quotedWriting(_ text:String)->Bool {false}
 static func selfServiceGuide(_ text:String)->Bool {false}
 static func writingFrame(_ text:String)->String? {nil}
}
enum LabDirectory { static let originalThread = UUID() }
let testOwner = UUID()
public struct AgentRecord {
 let owner = testOwner
 var conversationID:UUID? = nil
 struct FileEntry {let name:String}
 let filePassageIndex:[FileEntry]?=nil
 let goal:String
 var userRequest:String {goal}
 var pending:AgentCall?
 var calls=[AgentCall](), receipts=[AgentReceipt]()
 var currentReceipts:[AgentReceipt]{receipts}
 var deletedResults=Set<UUID>()
 let clarifications=[String](),revision:Int?=nil,readOnlyTurn=false,contextOnlyTurn=false,isSharedExcerpt=false,hasSharedFile=false,photoInput:String?=nil,hasIndexedFilePassages=false,messageNotes:String?=nil,editKind:String?=nil,requiresArtifact=false,approved:String?=nil,hasUncertainChange=false
 var answer="",message=""
 var deliveryEvidence=Set<UUID>()
 enum Phase {case running,completed}
 var state=Phase.running
}
struct AgentUIEvent {init(_ name:String,task:AgentRecord){}}
func commit(_ task:inout AgentRecord, events:[AgentUIEvent]=[]) throws {}
enum LabServiceRules {
''' + rules[rules.index('    static func form('):] + '''
''' + part(mail,'public struct AgentMailEvidence','    public static func requestsLookup') + part(mail,'    public static func boundAccount','    static func structuredReference') + part(mail,'    private static func disallowsMailboxIntent','    static func expectsConnectedThread') + '''
 func confirmPair(in record:AgentRecord,headers:[(id:String,sender:String,subject:String)]){}

}
''' + part(Path("EngineLab/LabServices.swift").read_text(encoding="utf8"),"final class LabMailSession","@MainActor final class LabServiceGrant") + '''
struct LabServiceAccount:Equatable {
 var mailSession:LabMailSession? = nil
 static func ==(a:Self,b:Self)->Bool { a.id==b.id && a.version==b.version }
 enum Service {case gmail}
 let service = Service.gmail
 let id=UUID()
 var version=1
}
enum LabServices {
 static var current=LabServiceAccount()
 static var cancelOn=0
 static var mutateOn=0
 static var urls=[URL]()
 static func get(_ url:URL,row:LabServiceAccount) async throws -> [String:Any] {
    urls.append(url)
    if cancelOn==urls.count { withUnsafeCurrentTask { $0?.cancel() } }
    if mutateOn==urls.count {current.version+=1}
    if url.path.hasSuffix("/messages") {return ["messages":[["id":"1","threadId":"2"]]]}
    return ["id":"1","threadId":"2","payload":["headers":[["name":"Subject","value":"Test"]]]]
 }
}
final class Access {
 let approvedMailRequest:String?
 let grant:LabServiceAccount
 init(_ text:String){approvedMailRequest=text;grant=LabServices.current}
 func live() throws ->LabServiceAccount {LabServices.current}
 func perform(_ call:AgentCall,_ record:AgentRecord) async throws ->AgentReceipt {
''' + part(access,'        if call.tool == "mail_find"','        var result: AgentReceipt') + '''
 var result:AgentReceipt
 let row=grant
 switch call.tool {
''' + part(access,'            case "mail_find":','            case "mail_read":') + '''
 default:throw DirectError.invalid
 }
 return result
 }
''' + part(access,'    private func gmail(','    private func read(') + part(access,'    private static func header(','    static func plain(') + '''
}
func run(_ text:String) async throws ->AgentRecord {
 let requiredReads:Set<String>=["mail_find"]
 let catalog=["mail_find":(replaySafe:true,changesData:false,approval:false)]
 let access=Access(text)
 var task=AgentRecord(goal:text)
 func missingReads()->[String]{task.receipts.isEmpty ? ["mail_find"]:[]}
''' + part(loop,'            let inboxQuery = requiredReads','            if directPage') + '''
 for _ in 0..<2 {
''' + part(loop,'                if let inboxQuery {','                if task.pending == nil, task.currentReceipts.last?.tool == "source_read"') + '''
 guard let call=task.pending else {throw DirectError.invalid}
 task.calls.append(call)
 let receipt=try await access.perform(call,task)
 task.receipts.append(receipt);task.pending=nil
 }
 throw DirectError.rejected
}
let query="Vis mine ulæste mails fra Liv med emnet Budget"
let done=try await run(query)
precondition(done.answer.contains("Test") && done.answer.contains("med dine filtre") && done.calls.count==1 && done.deliveryEvidence==[done.receipts[0].id])
let sent=URLComponents(url:LabServices.urls[0],resolvingAgainstBaseURL:false)!.queryItems!.first{$0.name=="q"}!.value
precondition(sent == #"in:inbox is:unread from:"liv" subject:"budget""#)
precondition(LabServices.urls.map { $0.lastPathComponent } == ["messages","1"])
precondition(LabServices.urls.allSatisfy { $0.scheme == "https" && $0.host == "gmail.googleapis.com" })
let scope = LabMailSession(owner:testOwner,thread:LabDirectory.originalThread,account:LabServices.current.id)
LabServices.current.mailSession = scope
LabServices.urls=[]
_ = try await run(query)
_ = try await run(query)
precondition(LabServices.urls.map { $0.lastPathComponent } == ["messages","1","messages"])
precondition(!scope.matches(UUID(),scope.thread,scope.account) && !scope.matches(testOwner,UUID(),scope.account))
scope.close()
precondition(scope.cached("1")==nil && !scope.matches(testOwner,scope.thread,scope.account))
LabServices.current.mailSession=nil
print("PASS Gmail reuse with refreshed list, bot/thread isolation and revocation")
for index in [0,1,2] {
 LabServices.urls=[]; LabServices.cancelOn=index
 let stopped = Task { @MainActor in
    if index == 0 { withUnsafeCurrentTask { $0?.cancel() } }
    do { _ = try await run(query); fatalError("accepted cancelled response") }
    catch is CancellationError { return true }
    catch { return false }
 }
 let cancelled = await stopped.value
 precondition(cancelled && LabServices.urls.count == index)
}
LabServices.cancelOn=0
print("PASS stop before search, after listing and after metadata; no subsequent reads")
for index in [1,2] {
 LabServices.urls=[];LabServices.mutateOn=index
 do {_ = try await run(query);fatalError("accepted stale account")} catch DirectError.changed {}
 precondition(LabServices.urls.count==index)
}
LabServices.urls=[]
let access=Access(query)
for text in ["Er du på min Gmail?", "Åbn ikke min Gmail"] {
 do {_ = try await Access(text).perform(done.calls[0],AgentRecord(goal:text));fatalError("unauthorized")} catch DirectError.invalid {}
}
do {_ = try await access.perform(AgentCall(tool:"mail_find",input:"in:inbox"),AgentRecord(goal:query));fatalError("scope widened")} catch DirectError.invalid {}
do {_ = try await access.perform(done.calls[0],AgentRecord(goal:"Vis mails fra Anne"));fatalError("changed request")} catch DirectError.invalid {}
LabServices.current=LabServiceAccount()
do {_ = try await Access(query).perform(done.calls[0],done);fatalError("account changed")} catch DirectError.changed {}
precondition(LabServices.urls.isEmpty)
print("PASS filtered Gmail route, query transport, evidence, account swaps, grant binding")
'''
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
