from pathlib import Path
import subprocess
policy=Path('EngineLab/LabPolicy.swift').read_text(encoding='utf8')
core=Path('Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentRecord.swift').read_text(encoding='utf8')
metrics=Path("EngineLab/LabMetrics.swift").read_text(encoding="utf8")
swift="import Foundation\n"+metrics[metrics.index("struct LabObservation:"):metrics.index("@MainActor final class LabMetrics")]+'''
struct AgentRecord {
 enum State {case paused, completed}
 struct Receipt {let id:UUID; var verified=true;var tool="document_create"}
 var state=State.completed
 var executing=false
 var pending:String?
 var hasUncertainChange=false
 var requiresEvidence=false
 var requiresArtifact:Bool?
 var deliveredDocumentID:UUID?
 var currentReceipts=[Receipt]()
 var confirmedWork:[Receipt] {currentReceipts.filter { $0.verified }}
 var deletedResults=Set<UUID>()
 var deliveryEvidence:Set<UUID>?
 var verifiedPlanProgress:(done:Int,total:Int)?
''' + core[core.index('    public var resultsChecked:'):core.index('    public init(id: UUID = UUID(), owner: UUID',core.index('    public var resultsChecked:'))]+'}\n'+policy[policy.index('enum LabAttention:'):] + '''
precondition(LabAttention.classify(uncertain:false,approval:false,blocked:false,incomplete:false,paused:false)==nil)
precondition(LabAttention.classify(uncertain:true,approval:true,blocked:true,incomplete:true,paused:true) == .uncertain)
precondition(LabAttention.classify(uncertain:false,approval:true,blocked:true,incomplete:false,paused:false) == .approval)
print("PASS no idle prompt and uncertain action priority")
precondition(LabAttention.classify(uncertain:false,approval:false,blocked:false,incomplete:false,paused:false,due:true) == .followUp)
precondition(LabAttention.classify(uncertain:false,approval:true,blocked:false,incomplete:false,paused:false,due:true) == .approval)
func sample(_ code:LabObservation.Code, _ ms:Int) -> LabObservation {
 LabObservation(engine:.xxs,code:code,milliseconds:ms,firstTokenMS:ms,beforeMiB:nil,peakMiB:nil,afterMiB:nil,lowestAvailableMiB:nil,warnings:0,samples:1)
}
let slow = sample(.ok,8000), fast = sample(.ok,1200), cancelled = sample(.cancelled,9000)
precondition(LabRuntimeCost.penalty([slow,slow,cancelled],savingPower:true)==0)
precondition(LabRuntimeCost.penalty([fast,fast,slow],savingPower:true)==0)
precondition(LabRuntimeCost.penalty([slow,fast,slow],savingPower:true)==0.08)
precondition(LabRuntimeCost.penalty(Array(repeating:sample(.memory,0),count:6),savingPower:false)==0.16)
print("PASS bounded runtime weighting")
for bits in 0..<64 {
    let allowed = LabLocalRetry.allowed(auto:bits&1 != 0,local:bits&2 != 0,fresh:bits&4 != 0,
        history:bits&8 != 0,untouched:bits&16 != 0,cancelled:bits&32 != 0)
    precondition(allowed == (bits == 23))
}
print("PASS 64 local fallback combinations")
var probe=AgentRecord()
precondition(probe.safeHistoryResult && probe.eligibleForModelFeedback)
probe.executing=true
precondition(!probe.safeHistoryResult && !probe.eligibleForModelFeedback)
probe.executing=false
probe.verifiedPlanProgress=(1,2)
precondition(!probe.safeHistoryResult && !probe.eligibleForModelFeedback)
probe.verifiedPlanProgress=(2,2)
precondition(!probe.safeHistoryResult && probe.eligibleForModelFeedback)
print("PASS history and feedback isolation")
var a=AgentRecord()
precondition(a.deliveryGap==nil)
a.requiresEvidence=true
precondition(a.deliveryGap != nil)
let id=UUID()
a.currentReceipts=[.init(id:id)]
a.deliveryEvidence=[id]
precondition(a.deliveryGap==nil)
a.verifiedPlanProgress=(1,3)
precondition(a.deliveryGap != nil)
a.verifiedPlanProgress=(3,3)
a.requiresArtifact=true
precondition(a.deliveryGap != nil)
a.deliveredDocumentID=id
precondition(a.deliveryGap==nil)
a.deletedResults=[id]
precondition(a.deliveryGap != nil)
a.deletedResults=[]
a.hasUncertainChange=true
precondition(a.deliveryGap != nil)
a.hasUncertainChange=false
a.pending="review"
precondition(a.deliveryGap != nil)
print("PASS plain chat, missing evidence, part plan, artifact, deletion, uncertain write, pending")
'''
notes=Path('EngineLab/LabDirectory.swift').read_text(encoding='utf8')
swift+='\\nstruct Notes { let personalNotes:String?\\n'.replace('\\n','\n')+notes[notes.index('func personalNoteContext'):notes.index('    private static func url',notes.index('func personalNoteContext'))]+''' }
let savedNotes=Notes(personalNotes:"Jeg har en cykel\\nJeg har en båd")
precondition(savedNotes.personalNoteContext(for:"Hvad har jeg?").isEmpty)
let context = savedNotes.personalNoteContext(for:"Hvor er min cykel?")
precondition(context.contains("cykel") && !context.contains("båd"))
precondition(Notes(personalNotes:"* Test").personalNoteContext(for:"Hej").contains("Test"))
print("PASS relevant local notes and explicit pins")
'''
loop=Path("Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/PhoneAgentLoop.swift").read_text(encoding="utf8")
assert loop.index("AgentFinishPolicy.issue(") < loop.index('task.message = task.resultsChecked ?')
assert "AgentFinishPolicy.reviewInput(input, goal: planGoal)" in loop
swift+="\n"+loop[loop.index("enum AgentFinishPolicy {"):]+r'''
let finish = AgentFinishPolicy.issue
precondition(finish(nil,false,false,false,false) == nil)
precondition(finish(nil,true,false,false,true) != nil)
precondition(finish((1,2),true,true,true,true) != nil)
precondition(finish((2,2),true,true,true,false) != nil)
precondition(finish((2,2),true,true,true,true) == nil)
precondition(finish((2,2),true,true,false,false) == nil)
let unchanged = try AgentFinishPolicy.reviewInput("test", goal:nil)
precondition(unchanged == "test")
let injected = "a\n\"b"
let scoped = try AgentFinishPolicy.reviewInput("test", goal:injected)
let decoded = try JSONDecoder().decode([String:String].self, from:Data(scoped.split(separator:"\n").last!.utf8))
precondition(decoded["planGoal"] == injected)
print("PASS ordinary chat, required evidence, incomplete steps, goal review, deterministic checks and escaped data")
'''
window=Path("Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentDecisionWindow.swift").read_text(encoding="utf8")
swift+="\nstruct Window {\n"+window[window.index("    private var seen ="):window.index("    private struct Proposal")]+"""}
var w=Window()
let one=UUID()
for i in 0..<3 { precondition(w.beforeDecision(verified:[one],now:Double(i)) == nil) }
precondition(w.beforeDecision(verified:[one],now:3) == .stalled)
for i in 4..<20 { precondition(w.beforeDecision(verified:[UUID()],now:Double(i)) == nil) }
precondition(w.beforeDecision(verified:[],now:20) == nil)
precondition(w.beforeDecision(verified:[one],now:21) == nil)
precondition(w.beforeDecision(verified:[one],now:22) == .stalled)
precondition(w.beforeDecision(verified:[UUID()],now:900) == .elapsed)
print("PASS stalls, new evidence, no credit for recycled IDs and time limit")
"""
subprocess.run(['docker' ,'run','--rm','--network','none','--pull','never','-i','swift:6.2.1','swift','-'],input=swift.encode(),check=True)
