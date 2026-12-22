"""Run identical Swift inputs against the pinned build 13 source and the working tree."""
from pathlib import Path
import subprocess as sp
import json
base="7a90368629ca670244d23dd22f577bb41a7efb86"
core="Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/"
def source(path,old):
    return sp.check_output(["git","show",base+":"+path]).decode() if old else Path(path).read_text(encoding="utf8")
def probe(old):
    evidence=source("EngineLab/LabDeliveryView.swift",old)
    intent=source(core+"AgentIntent.swift",old)
    src=source(core+"AgentToolDiscovery.swift",old)
    fixture=Path("LabChecks/check_tool_windows.py").read_text(encoding="utf8")
    stub=fixture.split('code="""')[1].split('""" + src')[0]
    swift=stub+src[:src.index("    static func suggestion")]+src[src.index("    private static func near"):src.index("    public static func names")]+"}\n"
    swift+=intent[intent.index("public enum AgentPublicPrice"):]+"\n"+evidence[evidence.index("enum FadedEvidence {"):]
    swift+=r'''
func hit(_ host:String,_ text:String,_ read:Bool=true) -> FadedEvidence.Input {
    .init(url:URL(string:"https://"+host+"/")!,text:text,read:read)
}
let text="Den nye maskine kommer med en let og hurtig processor der gør det muligt at arbejde hjemmefra med mange opgaver på samme tid."
let goal = "* »Planlæg en weekendtur til København for 3.000 kr.«\n* »Gør den billigere.«\n* »Lav en pakkeliste til turen.«\n* »Saml det hele i et dokument.«"
let recent = Array(repeating:hit("skip.example","Title",false),count:20)
let pair=[hit("a.example","Mac Mini koster 5.499 kr."),hit("b.example","Mac Mini koster 5999 DKK.")]
let gap = String(repeating:"baggrund ",count:100)
let options = [AgentToolSpec("notes","Noter"), AgentToolSpec("kalender","Aftaler")]
let scores:[String:Float] = ["notes":0.86, "kalender":0.86]
let price = AgentPublicPrice.query("Kan du finde en med 16 gb ram",previous:"Hvad koster en Mac mini")
let values:[String]=[
 String(FadedEvidence.assess([hit("a.example",text),hit("b.example","Nyhed: "+text)]).unique),
 FadedEvidence.assess(recent+pair).differentPrices ? "Ja":"Nej",
 AgentToolDiscovery.localReadOrder(options,scores:scores,query:gap+" kalender "+gap+gap+gap).first?.name ?? "—",
 String(FadedEvidence.assess([hit("a.example",text+" 16 GB"),hit("b.example",text+" 32 GB")]).unique),
 String(AgentTaskList.steps(goal).count),
 String(AgentTaskList.budgetLimit(goal) ?? -1),
 price ?? "Intet opslag"]
print(String(decoding:try JSONEncoder().encode(values),as:UTF8.self))
'''
    r=sp.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=swift.encode(),capture_output=True)
    if r.returncode:raise RuntimeError(r.stderr.decode()[:600])
    return json.loads(r.stdout)
if __name__=="__main__":
    before, after = probe(True), probe(False)
    print(json.dumps([before,after],ensure_ascii=False))
    if after != ["1","Ja","kalender","2","4","3000","Hvad koster en Mac mini med 16 gb ram"]:
        raise SystemExit("Unexpected result from current engine")
