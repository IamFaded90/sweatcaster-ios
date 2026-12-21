from pathlib import Path
import subprocess
src=(Path(__file__).resolve().parents[1]/"EngineLab/LabView.swift").read_text()
handler=src.split(".onChange(of:chatInFront) { _,front in",1)[1].split("\n        }",1)[0]
code="""
struct AgentRecord { enum State { case queued, running, paused, awaitingApproval, completed, needsHelp } }
""" + src[src.index("enum LabTaskAnnouncement"):src.index("@main struct EngineLabApp")] + """
for state in [AgentRecord.State.paused,.awaitingApproval,.needsHelp] {
    precondition(LabTaskAnnouncement.message(state) != nil)
}
for state in [AgentRecord.State.queued,.running,.completed] {
    precondition(LabTaskAnnouncement.message(state) == nil)
}
final class Speech {
 var active: Int?
 var consent: Int?
 var stops = 0
 func stop() { active = nil; consent = nil; stops += 1 }
}
let speech = Speech()
var talking = true
func change(_ front: Bool) {
""" + handler + """
}
speech.active = 1
change(true)
precondition(talking && speech.stops == 0)
change(false)
change(true)
precondition(!talking && speech.stops == 1 && speech.active == nil)
speech.consent = 2
change(false)
precondition(speech.stops == 1 && speech.consent == 2)
print("PASS voice interruption and consent, simulated handler")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
