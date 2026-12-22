from pathlib import Path
import subprocess
pkg=Path(__file__).resolve().parents[1]/"Dependencies/PhoneAgentCore"
src=(pkg/"Sources/PhoneAgentCore/AgentToolDiscovery.swift").read_text(encoding="utf8")
tests=(pkg/"Tests/PhoneAgentCoreTests/LocalReadOrderTests.swift").read_text(encoding="utf8")
code="""import Foundation
public struct AgentToolSpec {
 let name:String,summary:String,changesData:Bool,approval:Bool,replaySafe:Bool
 let inputSources = [String]()
 var title:String {summary}
 init(_ name:String,_ summary:String,changesData:Bool=false,approval:Bool=false,replaySafe:Bool=true){
 self.name=name;self.summary=summary;self.changesData=changesData;self.approval=approval;self.replaySafe=replaySafe
 }
}
func XCTAssertTrue(_ value:Bool){precondition(value)}
func XCTAssertFalse(_ value:Bool){precondition(!value)}
func XCTAssertEqual(_ a:Int,_ b:Int){precondition(a==b)}
""" + src[:src.index("    static func suggestion")] + src[src.index("    private static func near"):src.index("    public static func names")] + "}" + chr(10)
code+=tests[tests.index("    func testLongTurnToolDiscovery"):tests.index("    func testBoundedShortlist")]+"""
testLongTurnToolDiscovery()
let options = [AgentToolSpec("notes","Noter"), AgentToolSpec("kalender","Aftaler")]
let scores:[String:Float] = ["notes":0.86, "kalender":0.86]
let gap = String(repeating:"baggrund ",count:100)
for query in [gap + " kalender " + gap + gap + gap, "kalender " + gap, gap + " kalender " + gap, gap + " kalender"] {
    precondition(AgentToolDiscovery.localReadOrder(options,scores:scores,query:query).first?.name == "kalender")
}
precondition(AgentToolDiscovery.localReadOrder(options,scores:["notes":0.77,"kalender":0.77],query:gap+" kalender").first?.name == "notes")
print("PASS 124 tools, multilingual long query, middle and trailing terms, read-only scope")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
