from pathlib import Path
import subprocess
source = (Path(__file__).resolve().parents[1] / 'EngineLab/LabComputerScreen.swift').read_text(encoding='utf-8')
logic = source[source.index('struct BrowserObservation {'):source.index('struct LabComputerScreen:')]
assert 'SHA256.hash(data: data)' in source
assert 'onChange(of: review.fields)' in source and 'onChange(of: review.position)' in source
assert 'observation.consume(token, digest: digest' in source
code = 'import Foundation\n' + logic + """
var gate = BrowserObservation()
let a = Data([1]), b = Data([2]), c = Data([3])
gate.frame(gate.token, digest:a, started:0, finished:1)
let old = gate.token
let action = gate.begin()
gate.accept(old, at:2)
precondition(gate.acknowledged == nil)
gate.accept(action, at:3)
gate.frame(action, digest:b, started:2, finished:4)
precondition(!gate.ready(at:4))
gate.frame(action, digest:a, started:4, finished:5)
precondition(!gate.ready(at:5))
gate.frame(action, digest:b, started:6, finished:12)
precondition(!gate.ready(at:12))
gate.frame(action, digest:b, started:13, finished:14)
precondition(gate.ready(at:14) && !gate.ready(at:20))
gate.frame(action, digest:c, started:21, finished:22)
precondition(!gate.consume(action, digest:b, at:22))
precondition(!gate.consume(old, digest:c, at:22))
precondition(gate.consume(action, digest:c, at:22))
precondition(gate.confirmedFrame == c)
precondition(!gate.consume(action, digest:c, at:22))
gate.frame(gate.token, digest:a, started:23, finished:24)
precondition(gate.confirmedFrame == nil)
let next = gate.begin()
gate.accept(next, at:25)
gate.frame(next, digest:b, started:119, finished:120)
precondition(!gate.ready(at:120))
gate.invalidate()
gate.frame(next, digest:b, started:121, finished:122)
precondition(gate.current == nil && !gate.ready(at:122))
print("PASS stale, unchanged, delayed, replaced frame, expired action, cross-session and duplicate confirmation")
"""
subprocess.run(['docker','run','--rm','--network','none','--pull','never','-i','swift:6.2.1','swift','-'],input=code.encode(),check=True)
