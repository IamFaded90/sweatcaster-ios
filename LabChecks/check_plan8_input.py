"""Exercise the actual queue methods with simulated input and channel, no server or device."""
import ast,asyncio,json,time,runpy
from pathlib import Path
from collections import deque
from types import SimpleNamespace
base=Path(__file__).resolve().parents[1]/"backend/sweatcaster"
validate=runpy.run_path(str(base/"remote_native.py"))["validate_input"]
tree=ast.parse((base/"remote_desktop.py").read_text(encoding="utf8"))
cls=next(n for n in tree.body if isinstance(n,ast.ClassDef) and n.name=="RemoteDesktop")
cls.body=[n for n in cls.body if getattr(n,"name","") in ("_receive","_input")]
exec(compile(ast.Module(body=[cls],type_ignores=[]),"remote","exec"))
async def test():
    calls=[]; replies=[]
    def perform(action):
        assert not any(x.get("inputAccepted") for x in replies)
        calls.append(action)
        if action["type"]=="key": raise OSError()
    server=RemoteDesktop()
    server.desktop=SimpleNamespace(validate_input=validate)
    server.clock=time.monotonic
    row=dict(pc=SimpleNamespace(connectionState="connected"),closing=False,input_task=None,
             events=deque(),pending=set(),input=SimpleNamespace(perform=perform,release=lambda:None))
    link=SimpleNamespace(readyState="open",send=lambda x:replies.append(json.loads(x)))
    def send(i,action):
        server._receive(row,link,json.dumps(dict(requestID=i,input=action)))
    click=dict(type="click",x=.5,y=.7)
    send(1,click);send(1,click)
    await row["input_task"]
    assert len(calls)==1 and replies[-1]==dict(requestID=1,inputAccepted=True)
    replies.clear()
    send(2,dict(type="key",key="enter"))
    await row["input_task"]
    assert len(calls)==2 and not any(x.get("inputAccepted") for x in replies)
    send(3,click);row["closing"]=True
    await row["input_task"]
    assert len(calls)==2 and not any(x.get("inputAccepted") for x in replies)
    print("PASS input success, duplicate, rejected input and closed session")
asyncio.run(test())
