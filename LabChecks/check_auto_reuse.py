from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[1]
src=(root/"EngineLab/LabChat.swift").read_text()
assert "GGUFPhoneRuntime.routingMiB(for: model" in (root/"EngineLab/LabPolicy.swift").read_text()
body=src[src.index("var candidate = LabPolicy.pick"):].split("guard let choice = candidate")[0]
code="""
import Foundation
struct TestBot { let id = UUID() }
let bot = TestBot()
enum GGUFPhoneRuntime {
    static var drops = 0
    static func releaseIdleWeights() { drops += 1 }
}
enum LabPolicy {
    static var choices: [Int?] = []
    static func pick(_ q:String, source:Bool, owner:UUID, models:[Int]) -> Int? {
        precondition(owner == bot.id)
        return choices.removeFirst()
    }
}
func route(_ choices:[Int?]) -> Int? {
    LabPolicy.choices = choices
    GGUFPhoneRuntime.drops = 0
    let goal = "", source: String? = nil, models = [1,2]
""" + body + """
    return candidate
}
precondition(route([1]) == 1 && GGUFPhoneRuntime.drops == 0)
precondition(route([nil,2]) == 2 && GGUFPhoneRuntime.drops == 1)
precondition(route([nil,nil]) == nil && GGUFPhoneRuntime.drops == 1)
print("PASS simulated auto warm selection, cold retry, insufficient memory")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
