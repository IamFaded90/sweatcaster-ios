"""Synthetic conversation probe through the existing Swift task loop and local 4B.

Uses the test executable from check_phone_agent.sh, never an iPhone app build.
No downloads, cloud, inbox or web access. Tools are fixture adapters only.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import time
import uuid
from phone_agent_checks.phone_model_probe import PhoneModelProbe

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / ".build/agent-eval-output"
OPTIONS = {"temperature": .7, "top_k": 20, "top_p": .8, "seed": 42, "num_predict": 512}


def run_case(model, goal, correction=None, binary=OUTPUT):
    name = "faded-conversation-probe-" + uuid.uuid4().hex[:8]
    command = ["docker", "run", "--rm", "--name", name, "--network", "none", "-i",
               "--mount", f"type=bind,source={binary},target=/out,readonly", "-e", "LD_LIBRARY_PATH=/out",
               "swift:6.2.1-bookworm", "/out/PhoneAgentEval", "real-model"]
    process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, text=True, encoding="utf-8", bufsize=1,
                               creationflags=subprocess.CREATE_NO_WINDOW)
    trace = []
    started = time.monotonic()
    try:
        process.stdin.write(json.dumps({"goal": goal, "context": "", "correction": correction}) + "\n")
        process.stdin.flush()
        for line in process.stdout:
            event = json.loads(line)
            if event["event"] == "result":
                result = {"goal": goal, "correction": correction, "seconds": round(time.monotonic() - started, 2),
                          "result": event, "trace": trace}
                print(json.dumps({"goal": goal, "state": event["state"], "answer": event["answer"],
                                  "relation": event["relation"], "tools": event["tools"]}, ensure_ascii=True), flush=True)
                return result
            if event["event"] != "model" or len(trace) >= 8:
                raise RuntimeError("Unexpected or excessive probe step")
            messages = [{"role": "system", "content": event["instructions"]}] + event.get("history", []) + [
                {"role": "user", "content": event["prompt"]}]
            text = model.reply(messages, OPTIONS)["message"]["content"]
            trace.append({"request": event, "reply": text})
            print(json.dumps({"goal": goal, "step": len(trace), "reply": text}, ensure_ascii=True), flush=True)
            process.stdin.write(json.dumps(text) + "\n")
            process.stdin.flush()
        raise RuntimeError("Swift probe ended without result: " + process.stderr.read()[-1000:])
    finally:
        process.stdin.close()
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            subprocess.run(["docker", "rm", "-f", name], capture_output=True, timeout=15)
            process.wait(timeout=10)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary-dir", type=Path, default=OUTPUT)
    parser.add_argument("--output", type=Path, default=ROOT / ".build/chat-reply-check/phone-conversation.json")
    parser.add_argument("--include-unavailable-search", action="store_true", help="Additional stress test; fixture tools deliberately have no web access")
    args = parser.parse_args()
    binary = args.binary_dir.resolve()
    if not binary.is_relative_to(ROOT):
        parser.error("The existing test executable must be inside this checkout")
    with (binary / "PhoneAgentEval").open("rb") as file:
        digest = hashlib.file_digest(file, "sha256").hexdigest()
    with PhoneModelProbe(ROOT) as model:
        cases = [run_case(model, "hej", binary=binary), run_case(model, "Godmorgen! Hvordan går det?", binary=binary)]
        if args.include_unavailable_search:
            cases.append(run_case(model, "Find aktuelle biler i Aalborg. Søg på nettet.", "Hej igen, hvordan går det?", binary=binary))
    report = {"model": PhoneModelProbe.label, "modelSHA256": PhoneModelProbe.digest, "binarySHA256": digest,
              "iphoneVerified": False, "liveToolsExecuted": False, "options": OPTIONS, "cases": cases}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
