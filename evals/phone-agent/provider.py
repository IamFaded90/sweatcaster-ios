"""Promptfoo exec provider; never calls cloud models or substitutes fake success results."""
import json
import os
import subprocess
import sys

scenario = sys.argv[1].strip()
if scenario not in {"workflow", "approval", "malformed", "invented", "cancel", "unverified", "scope", "notification", "revision", "read-loop"}:
    raise ValueError("Unknown evaluation scenario")
binary = os.environ.get("PHONE_AGENT_EVAL_BINARY")
if not binary:
    raise RuntimeError("Set PHONE_AGENT_EVAL_BINARY to the tested PhoneAgentEval executable")
environment = dict(os.environ)
environment.pop("PHONE_AGENT_EVENT_PATH", None)  # parallel cases must not overwrite the schema trace
result = subprocess.run([binary, scenario], capture_output=True, text=True, timeout=30, check=True, env=environment)
payload = json.loads(result.stdout)
# Exec providers return stdout as the model output; unlike Python providers they
# do not unwrap an {output: ...} result object.
output = payload["output"]
json.loads(output)  # fail loudly if the runtime did not produce the expected JSON
print(output)
