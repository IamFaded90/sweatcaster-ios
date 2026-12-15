"""Run the 50 fresh or 57 extra tasks with the isolated Swift RealModelProbe.

python -B tools/phone_agent_checks/xxs_stream_eval.py --list
python -B tools/phone_agent_checks/xxs_stream_eval.py --run --tag xxs-fresh50
python -B tools/phone_agent_checks/xxs_stream_eval.py --suite extra --run --tag xxs-extra57

Streaming is measured from loopback Ollama to this bridge. Swift receives an
assembled string per completed turn or a truncation notice at the output limit.
The time to the first nonempty content chunk is not iPhone display latency.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid

if __package__:
    from . import agent_eight_eval as bench, xxs_fresh as fresh
else:
    import agent_eight_eval as bench
    import xxs_fresh as fresh

MODEL = "qwen35-faded-iq3xxs:xxs"
OPTIONS = dict(bench.OPTIONS, num_ctx=3072, num_predict=512)
# Keep the previous frozen evaluator reproducible in the same interpreter.
XXS25_OPTIONS = dict(OPTIONS, temperature=0.2)
URL = "http://127.0.0.1:11434/api/chat"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        raise RuntimeError("Unexpected Ollama redirect")


def streamed_call(local, event, *, plain_options=None, structured_options=None):
    messages = [{"role": "system", "content": event["instructions"]}] + event.get("history", [])
    messages.append({"role": "user", "content": event["prompt"]})
    payload = dict(model=MODEL, stream=True, think=False, messages=messages,
                   options=(structured_options or OPTIONS) if plain_options is None else plain_options)
    if plain_options is None:
        payload["format"] = "json"
    request = urllib.request.Request(URL, data=json.dumps(payload).encode(),
                                     headers={"Content-Type": "application/json"})
    parts = []
    first = None
    started = time.monotonic()
    try:
        response = local.open(request, timeout=120)
    except urllib.error.HTTPError as failure:
        with failure:
            detail = failure.read(400).decode("utf-8", errors="replace")
        raise RuntimeError(f"Local model HTTP {failure.code} ({len(messages)} messages): {detail}") from failure
    with response as reply:
        for line in reply:
            if not line.strip():
                continue
            data = json.loads(line)
            if data.get("error"):
                raise RuntimeError(str(data["error"])[:300])
            # Only message.content is part of the transport, never thought fields.
            text = data.get("message", {}).get("content", "")
            if not isinstance(text, str):
                raise ValueError("Invalid content chunk")
            if text:
                if first is None:
                    first = time.monotonic()
                parts.append(text)
            if data.get("done") is True:
                turn = bench.completed_turn(event, data, "".join(parts))
                turn.update(contentChunks=len(parts),
                            firstContentMs=round((first-started)*1000, 1) if first is not None else None,
                            durationMs=round((time.monotonic()-started)*1000, 1))
                return turn
    raise RuntimeError("Truncated Ollama stream without done")


def invoke(case, binary, trace):
    # Same restricted transport and Swift probe as agent_eight_eval.invoke.
    local = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    name = "fadedai-fresh-" + uuid.uuid4().hex[:12]
    command = ["docker", "run", "--pull=never", "--rm", "--name", name, "--network", "none",
               "-i", "--mount", f"type=bind,source={binary},target=/out,readonly", "-e", "LD_LIBRARY_PATH=/out",
               "swift:6.2.1-bookworm", "/out/PhoneAgentEval", "real-model"]
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, text=True, encoding="utf-8", bufsize=1) as process:
        try:
            process.stdin.write(json.dumps(case.fixture) + "\n")
            process.stdin.flush()
            for line in process.stdout:
                event = json.loads(line)
                if event["event"] == "result":
                    if process.wait(timeout=15):
                        raise RuntimeError("Probe returned nonzero status")
                    return event
                if event["event"] != "model" or len(trace) >= 48:
                    raise RuntimeError("Unexpected message or too many model turns")
                turn = streamed_call(local, event)
                trace.append(turn)
                process.stdin.write(json.dumps(bench.probe_reply(turn)) + "\n")
                process.stdin.flush()
            raise RuntimeError(process.stderr.read()[:900] or "No result")
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
                subprocess.run(["docker", "rm", "-f", name], capture_output=True, timeout=15)


def summary(rows):
    counts = bench.summary(rows)
    counts.update(answerChecksPassed=sum(bool(r.get("answerPassed")) for r in rows),
                  multiPassed=sum(r["passed"] and r["multi"] for r in rows),
                  noToolPassed=sum(r["passed"] and not r["requiresTools"] for r in rows),
                  streamTurns=sum(r.get("streamTurns", 0) for r in rows),
                  multiChunkTurns=sum(r.get("multiChunkTurns", 0) for r in rows),
                  resumedPassed=sum(r["passed"] and bool(r.get("resumed")) for r in rows))
    return counts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary-dir", default=".build/xxs-eval")
    parser.add_argument("--tag", default=time.strftime("xxs-fresh-%Y%m%d-%H%M%S"))
    parser.add_argument("--case", action="append")
    parser.add_argument("--suite", choices=["fresh", "extra", "language", "twenty"], default="fresh")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--run", action="store_true")
    mode.add_argument("--list", action="store_true")
    args = parser.parse_args()
    suite = fresh
    if args.suite == "extra":
        if __package__:
            from . import xxs_extra as suite
        else:
            import xxs_extra as suite
    elif args.suite == "language":
        if __package__:
            from . import xxs_language as suite
        else:
            import xxs_language as suite
    elif args.suite == "twenty":
        if __package__:
            from . import xxs_twenty as suite
        else:
            import xxs_twenty as suite
    cases = suite.cases()
    if args.case and set(args.case).difference(c.key for c in cases):
        parser.error("Unknown case")
    selected = [c for c in cases if not args.case or c.key in args.case]
    if args.list:
        for c in selected:
            print(c.key, c.fixture["goal"])
        return 0
    base = (bench.ROOT / ".build").resolve()
    binary = (bench.ROOT / args.binary_dir).resolve()
    exe = (binary / "PhoneAgentEval").resolve()
    if not binary.is_relative_to(base) or exe.parent != binary or not exe.is_file():
        parser.error("Expected the existing portable probe under .build/")
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,80}", args.tag):
        parser.error("Invalid tag")
    out = base / "eight-reports" / args.tag
    out.mkdir(parents=True, exist_ok=False)
    with exe.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    rows = []
    for case in selected:
        started = time.monotonic()
        result, trace = {}, []
        try:
            result = invoke(case, binary, trace)
            row = suite.assess(case, result, trace)
        except Exception as exc:
            row = dict(id=case.key, multi=case.multiple, passed=False, error=str(exc)[:900],
                       truncatedTurns=sum(t.get("doneReason") == "length" for t in trace))
        row.update(requiresTools=bool(case.required), seconds=round(time.monotonic() - started, 1),
                   streamTurns=len(trace), multiChunkTurns=sum(t["contentChunks"] > 1 for t in trace))
        rows.append(row)
        (out / (case.key + ".json")).write_text(json.dumps(
            dict(fixture=case.fixture, row=row, result=result, trace=trace),
            indent=2, ensure_ascii=False), encoding="utf-8")
        report = dict(model=MODEL, suite=args.suite, stream=True, think=False, options=OPTIONS, binarySHA256=digest,
                      selected=len(selected), summary=summary(rows), results=rows, semanticReviewRequired=True)
        (out / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
        print(case.key, row["passed"], row["seconds"], row.get("failedChecks"), row.get("error", ""), flush=True)
        if "error" in row and not trace:
            break
    print(out / "report.json", json.dumps(summary(rows)), flush=True)
    return int(len(rows) != len(selected) or not all(row["passed"] for row in rows))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    raise SystemExit(main())
