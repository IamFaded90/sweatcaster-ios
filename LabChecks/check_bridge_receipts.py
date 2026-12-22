"""Exercise the actual bridge dispatch in isolation without importing the PC server."""
import ast, sqlite3, uuid, re
from pathlib import Path
src=(Path(__file__).resolve().parents[1]/"LabBridge/bridge.py").read_text(encoding="utf-8-sig")
tree=ast.parse(src)
tree.body=[node for node in tree.body if isinstance(node,ast.FunctionDef) and node.name=="run"]
class Registry:
    db=sqlite3.connect(":memory:")
    def transaction(self): return self.db
reg=Registry()
calls=[]
class Result:
    def __init__(self,data): self.data=data
    def json(self): return self.data
def call(path,cloud,**kwargs):
    calls.append(path)
    if path=="/v1/sessions": return Result({"session_id":"cr_test"})
    if path.endswith("/prompts"): raise TimeoutError()
    return Result({"state":"running"})
exec(compile(tree,"bridge.py","exec"))
link={"id":"one"}
ticket=str(uuid.uuid4())
payload={"action":"cloud","text":"example","taskID":ticket}
assert "error" in run(link,{"action":"check"})
try: run(link,payload)
except TimeoutError: pass
else: raise AssertionError("timeout expected")
assert run(link,payload)=={"text":"Cloudroom · running","taskID":ticket,"state":"running"}
assert run(link,dict(payload,action="check"))["taskID"]==ticket
assert "error" in run({"id":"two"},dict(payload,action="check"))
assert calls.count("/v1/sessions")==1 and sum(p.endswith("/prompts") for p in calls)==1
print("PASS timeout, repeat, receipt lookup and link isolation")
