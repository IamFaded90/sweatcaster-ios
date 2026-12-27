from pathlib import Path
import subprocess
root = Path(__file__).resolve().parents[1] / "Dependencies/CastBrowser/Sources/CastBrowserFeature"
motion = (root / "BlueSmokeMotion.swift").read_text(encoding="utf-8")
tests = """
func state(_ flags: [Bool]) -> BlueSmokeMotion {
    BlueSmokeMotion(enabled:flags[0], visible:flags[1], active:flags[2], reduceMotion:flags[3],
                    reduceTransparency:flags[4], lowPower:flags[5], hot:flags[6], calm:flags[7])
}
for mask in 0..<256 {
    let v = (0..<8).map { (mask & (1 << $0)) != 0 }
    let expected = v[0] && v[1] && v[2] && !v[3] && !v[4] && !v[5] && !v[6]
    precondition(state(v).isAnimating == expected)
}
var clock = BlueSmokeClock()
let t = Date(timeIntervalSince1970:0)
clock.update(.moving, at:t)
clock.update(.hidden, at:t.addingTimeInterval(4))
precondition(clock.time(at:t.addingTimeInterval(40)) == 4)
clock.update(.moving, at:t.addingTimeInterval(40))
precondition(clock.time(at:t.addingTimeInterval(41)) == 5)
print("256 motion combinations and pause/resume passed")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=(motion+tests).encode(),check=True)
