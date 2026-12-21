"""Offline Swift interpreter only. Never resolves packages or builds the app."""
from pathlib import Path
import subprocess
root = Path(__file__).resolve().parents[1]
def read(name): return (root/name).read_text(encoding="utf-8-sig")
cases = [('Rooms','RoomStorage','try await '),('Recipe','Recipe',''),('EventCursor','EventCursor','try '),('TestProgress','TestProgress',''),('TextWorkflow','TextWorkflow','try ')]
sources = []
calls = []
for file, case, prefix in cases:
    sources.append(read('EngineLab/Lab'+file+'.swift'))
    name = 'Lab'+case+'Checks'
    test = read('LabChecks/'+name+'.swift')
    assert test.count('@main ')==1
    sources.append(test.replace('@main ','',1))
    calls.append(prefix+name+'.main()')
subprocess.run(['docker','run','--rm','--network','none','--pull','never','-i','swift:6.2.1','swift','-swift-version','5','-D','LAB_ROOM_STORAGE_CHECK','-'],input='\n'.join(sources+calls).encode(),timeout=100,check=True)
