"""Check original sprite positions and color lookup math, without rendering iOS."""
from pathlib import Path
import subprocess
root = Path(__file__).resolve().parents[1] / "EngineLab"
view = (root/"YNCharacter.swift").read_text(encoding="utf8")
lib = (root/"YNLibrary.swift").read_text(encoding="utf8")
motion = (root/"YNMotion.swift").read_text(encoding="utf8")
assert "colorMultiply" not in view and "colorMultiply" not in (root/"YNPackPicker.swift").read_text(encoding="utf8")
probe = "import Foundation\n" + motion[motion.index("enum YNPose"):motion.index("    static func forBot")] + "}\n"
probe += "enum Test {\n" + view[view.index("    static func bounds("):]
probe += lib[lib.index("private lazy var coatTable"):lib.index("    func museCoat")].replace("private lazy var","let")
probe += """
var count = 0
for pose in [YNPose.idle,.working,.waking,.making,.notes,.music,.milestone,.flip] {
    for index in 0..<(pose.sheets*6) {
        let (x,y,w,h) = Test.bounds(pose,index)
        precondition(x>0 && x<100 && y>0 && y<=100 && w>0 && h>0)
        count += 1
    }
}
precondition(count == 468)
let values = coatTable.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
precondition(values.count == 33*33*33*4)
let fur = (25*1089+27*33+29)*4
let blue = (28*1089+8*33+4)*4
precondition(values[fur] < 0.2 && values[blue+2] == 28.0/32)
print("PASS Muse coordinates, cream fur and blue prop samples")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=probe.encode(),check=True)
