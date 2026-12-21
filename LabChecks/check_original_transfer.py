"""Rehearse only in a temporary directory. Never writes to either app."""
import difflib,hashlib,subprocess,tempfile,sys
from pathlib import Path
root=Path(__file__).resolve().parents[1]
original=root.parent/'fadedai-codex-implementation'
pkg=Path('Dependencies/PhoneAgentCore')
files=[pkg/'Sources/PhoneAgentCore'/(n+'.swift') for n in
       "AgentToolDiscovery AgentContinuation AgentLanguage AgentMailEvidence AgentMessageDraft AgentRecord AgentResultReview AgentWorkPlan PhoneAgentLoop".split()]
files += [pkg/'Tests/PhoneAgentCoreTests'/(n+'.swift') for n in
          'LocalReadOrderTests CheckedCountTests EightStageTests LanguageQualityTests MailEvidenceTests'.split()]
def read(p):return p.read_text(encoding='utf8')
assert read(root/pkg/'Package.swift')==read(original/pkg/'Package.swift')
with tempfile.TemporaryDirectory() as tmp:
 stage=Path(tmp)
 patch=[]
 for f in files:
    old=original/f
    a=read(old) if old.exists() else ''
    b=read(root/f)
    if a==b:continue
    dest=stage/f
    dest.parent.mkdir(parents=True,exist_ok=True)
    if old.exists():dest.write_bytes(a.encode())
    assert b.endswith(chr(10)) and (not a or a.endswith(chr(10)))
    patch.extend(difflib.unified_diff(a.splitlines(True),b.splitlines(True),
                 'a/'+f.as_posix() if old.exists() else '/dev/null','b/'+f.as_posix()))
 raw=''.join(patch).encode()
 if raw:
    for args in [['--check'],[]]:
        subprocess.run(['git','-c','core.autocrlf=false','apply',*args,'-'],input=raw,cwd=stage,check=True)
 for f in files:
    actual=stage/f if (stage/f).exists() else original/f
    assert read(actual)==read(root/f), f
 print('PASS isolated transfer',len(files),'files, patch',hashlib.sha256(raw).hexdigest()[:16],flush=True)
 for f in ['App/PhoneAgentCoordinator.swift','App/PhoneServiceAccess.swift','App/PhoneAgentMCP.swift','App/PhoneAgentTools.swift']:
    data=read(original/f)
    if 'Coordinator' in f:
        assert 'requiredReads: requiredReads' in data and 'PhoneAgentMCP.call' in data
    if 'ServiceAccess' in f:assert 'AgentMailEvidence.requestsLookup(task.goal)' in data
    (stage/Path(f).name).write_bytes(data.encode())
 swift=b'\n'.join(f.read_bytes() for f in stage.rglob('*.swift'))
 subprocess.run(['docker','run','--rm','--network','none','--pull','never','-i','swift:6.2.1','swift','-frontend','-parse','-'],input=swift,check=True)
 subprocess.run([sys.executable,str(root/'LabChecks/check_mail_scope.py')],cwd=stage,check=True)
 print('PASS original callers syntax and transferred Gmail query cases, no iOS runtime')
