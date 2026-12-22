from pathlib import Path
import subprocess
src=(Path(__file__).resolve().parents[1]/'EngineLab/LabChat.swift').read_text(encoding='utf8')
gate=src[src.index('private struct LabStreamGate'):src.index('private enum LabBotModelChoice')]
assert src.count('self?.streamPreview(partial, run: streamID)')==2
assert 'guard !structured, !probe' in src and 'work?.isCancelled != true' in src
code='import Foundation\n'+gate+'''
private var gate = LabStreamGate()
let owner = UUID(), thread = UUID()
let old = gate.begin(owner:owner,thread:thread)
precondition(gate.accept(old,owner:owner,thread:thread,count:2))
precondition(!gate.accept(old,owner:owner,thread:thread,count:1))
precondition(!gate.accept(old,owner:owner,thread:thread,count:2))
precondition(!gate.accept(old,owner:UUID(),thread:thread,count:10))
precondition(!gate.accept(old,owner:owner,thread:UUID(),count:10))
let next = gate.begin(owner:owner,thread:thread)
gate.end(old)
precondition(!gate.accept(old,owner:owner,thread:thread,count:20))
precondition(gate.accept(next,owner:owner,thread:thread,count:1))
gate.end(next)
precondition(!gate.accept(next,owner:owner,thread:thread,count:40))
print("PASS stream generation, duplicate, reordered, wrong owner/thread, late termination, cancellation")
'''
view=(Path(__file__).resolve().parents[1]/'EngineLab/LabView.swift').read_text(encoding='utf8')
assert view.count('deferChatScroll(reader)')==2
start=view.index('private struct LabScrollTarget')
code+=view[start:view.index('\n}',start)+2]+"""
private let target = LabScrollTarget(bot:owner,thread:thread,request:"A")
precondition(target.allows(bot:owner,thread:thread,request:"A",manual:false,following:true))
precondition(!target.allows(bot:UUID(),thread:thread,request:"A",manual:false,following:true))
precondition(!target.allows(bot:owner,thread:UUID(),request:"A",manual:false,following:true))
precondition(!target.allows(bot:owner,thread:thread,request:nil,manual:false,following:true))
precondition(!target.allows(bot:owner,thread:thread,request:"A",manual:true,following:true))
precondition(!target.allows(bot:owner,thread:thread,request:"A",manual:false,following:false))
print("PASS deferred scroll stays with current bot, thread, request and reader intent")
"""
src+="\n"+view
for args,data in [([],code.encode()),(['-frontend','-parse'],src.encode())]:
 subprocess.run(['docker','run','--rm','--network','none','--pull','never','-i','swift:6.2.1','swift',*args,'-'],input=data,check=True)
