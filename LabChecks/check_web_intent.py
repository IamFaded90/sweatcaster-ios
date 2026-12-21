from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[1]
src=(root/"EngineLab/LabSession.swift").read_text()
body=src[src.index("        let allow = web &&"):].split("        let plan = try checkpoint(item)",1)[0]
loop=(root/"Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/PhoneAgentLoop.swift").read_text()
assert "Brug en anden tilladt kilde" not in loop and "Vælg et andet tilladt opslag" not in loop
assert loop.count("Erstat ikke kilden.") >= 2
code="""
enum PhoneAgentError:Error { case invalid(String) }
struct Item { let hasSharedFile: Bool?; let context:String; let revision:Int?; let receipts:[Int]; let photoInput:Int? }
func test(_ item:Item, _ web:Bool, _ connection:Int?) throws -> Bool {
""" + body + """
return allow
}
for mask in 0..<64 {
 let item = Item(hasSharedFile: mask&1 != 0,context:mask&2 == 0 ? "" : "a",revision:mask&4 == 0 ? nil : 1,receipts:mask&8 == 0 ? [] : [1],photoInput:mask&16 == 0 ? nil : 1)
 let connection:Int? = mask&32 == 0 ? nil : 1
 precondition((try? test(item,false,connection)) == false)
 precondition((try? test(item,true,connection)) == (mask == 0 ? true : nil))
}
print("PASS 128 web/local eligibility cases; source instructions checked statically")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
