from pathlib import Path
import subprocess
root = Path(__file__).resolve().parents[1]
src = (root / "App/GGUFPhoneRuntime.swift").read_text(encoding="utf8")
code = src[src.index("enum GGUFStreamText"):src.index("enum GGUFPhoneRuntime")]
code += """
let sample = "En meget lang dansk tekst med æøå, € og 🧑🏽‍💻."
let data = Array(sample.utf8)
for i in 0...data.count {
    for j in i...data.count {
        var pending: [UInt8] = []
        var result = ""
        for part in [data[..<i], data[i..<j], data[j...]] {
            pending += part
            result += GGUFStreamText.consume(&pending)
            precondition(pending.count <= 3 && sample.utf8.starts(with: result.utf8))
        }
        precondition(pending.isEmpty && result == sample)
    }
}
var invalid: [UInt8] = [255, 65, 240, 159]
precondition(GGUFStreamText.consume(&invalid) == "�A" && invalid == [240,159])
print("PASS", (data.count+1)*(data.count+2)/2, "stream splits + malformed byte recovery")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
