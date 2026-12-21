from pathlib import Path
import subprocess
root = Path(__file__).resolve().parents[1]
src = (root / "EngineLab/LabComputerScreen.swift").read_text(encoding="utf-8")
code = "import Foundation\nstruct BrowserControl" + src.split("private struct BrowserControl")[1].split("private struct BrowserObservation")[0] + """
let id = UUID()
var result: [String:Any] = ["browserProtocol":"handoff-v1", "browserSession":UUID().uuidString,
"controller":"manual", "actionID":id.uuidString]
let current = BrowserControl(result)!
precondition(current.receipt(result, action:id) == nil)
for status in ["accepted", "rejected"] {
    result["serverReceipt"] = ["status":status, "id":UUID().uuidString]
    precondition(current.receipt(result, action:id) != nil)
    precondition(current.receipt(result, action:UUID()) == nil)
}
result["controller"] = "agent"
precondition(BrowserControl(result)?.manual == false)
precondition(current.receipt(result, action:id) == nil)
result["controller"] = "manual"
result["browserSession"] = UUID().uuidString
precondition(current.receipt(result, action:id) == nil)
print("PASS browser reply matching, no live server")
"""
for file in ["LabComputerView", "LabComputerScreen", "LabComputerPairing"]:
    subprocess.run(["docker","run","--rm","--pull","never","--network","none","-i","swift:6.2.1","swiftc","-frontend","-parse","-"],input=(root / f"EngineLab/{file}.swift").read_bytes(),check=True)
subprocess.run(["docker","run","--rm","--pull","never","--network","none","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
